import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite/sqflite.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ru');
  runApp(const FinanceApp());
}

// ============================ Модели ============================

/// Безопасное получение цвета из целого ARGB без deprecated-членов Color.
Color catColor(int v) => Color.fromARGB(
    (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);

/// Полупрозрачный оттенок цвета для фонов и подложек.
Color tinted(int colorValue, double alpha) =>
    catColor(colorValue).withAlpha((alpha * 255).round());

class Category {
  final int id;
  final String name;
  final IconData icon;
  final int colorValue;
  final bool isIncome;

  const Category({
    required this.id,
    required this.name,
    required this.icon,
    required this.colorValue,
    required this.isIncome,
  });

  Color get color => catColor(colorValue);

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'iconCode': icon.codePoint,
        'colorValue': colorValue,
        'isIncome': isIncome ? 1 : 0,
      };

  factory Category.fromMap(Map<String, Object?> m) => Category(
        id: m['id'] as int,
        name: m['name'] as String,
        icon: _iconByCode[m['iconCode'] as int] ?? Icons.help_outline,
        colorValue: m['colorValue'] as int,
        isIncome: (m['isIncome'] as int) == 1,
      );
}

class Tx {
  final int id;
  final int categoryId;
  final bool isIncome;
  final int amountMinor; // деньги храним в копейках (int), не во float
  final String note;
  final DateTime date;

  const Tx({
    required this.id,
    required this.categoryId,
    required this.isIncome,
    required this.amountMinor,
    required this.note,
    required this.date,
  });

  factory Tx.fromMap(Map<String, Object?> m) => Tx(
        id: m['id'] as int,
        categoryId: m['categoryId'] as int,
        isIncome: (m['isIncome'] as int) == 1,
        amountMinor: m['amount'] as int,
        note: (m['note'] as String?) ?? '',
        date: DateTime.parse(m['createdAt'] as String),
      );
}

const defaultCategories = <Category>[
  Category(id: 1, name: 'Продукты', icon: Icons.shopping_cart, colorValue: 0xFF66BB6A, isIncome: false),
  Category(id: 2, name: 'Транспорт', icon: Icons.directions_bus, colorValue: 0xFF42A5F5, isIncome: false),
  Category(id: 3, name: 'Кафе', icon: Icons.restaurant, colorValue: 0xFFFFA726, isIncome: false),
  Category(id: 4, name: 'Развлечения', icon: Icons.movie, colorValue: 0xFFAB47BC, isIncome: false),
  Category(id: 5, name: 'Дом', icon: Icons.home, colorValue: 0xFF8D6E63, isIncome: false),
  Category(id: 6, name: 'Здоровье', icon: Icons.medical_services, colorValue: 0xFFEF5350, isIncome: false),
  Category(id: 7, name: 'Прочее', icon: Icons.category, colorValue: 0xFF90A4AE, isIncome: false),
  Category(id: 8, name: 'Зарплата', icon: Icons.payments, colorValue: 0xFF43A047, isIncome: true),
  Category(id: 9, name: 'Подарки', icon: Icons.redeem, colorValue: 0xFFEC407A, isIncome: true),
  Category(id: 10, name: 'Прочий доход', icon: Icons.savings, colorValue: 0xFF26A69A, isIncome: true),
];

/// Поиск иконки по сохранённому коду: без динамического
/// конструирования IconData — анализатор требует константы.
final Map<int, IconData> _iconByCode = {
  for (final c in defaultCategories) c.icon.codePoint: c.icon,
};

// ==================== Форматирование денег =====================

String money(int minor, {bool showSign = false}) {
  final neg = minor < 0;
  final abs = minor.abs();
  final rub =
      (abs ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ' ');
  final kop = (abs % 100).toString().padLeft(2, '0');
  final sign = showSign ? (neg ? '-' : '+') : (neg ? '-' : '');
  return '$sign$rub,$kop руб.';
}

// ========================= Модель данных =======================

class FinanceModel extends ChangeNotifier {
  Database? _db;
  String? error;
  List<Category> categories = [];
  List<Tx> txs = [];
  final Map<int, int> budgets = {}; // categoryId -> лимит в рублях

  bool get ready => _db != null;

  Future<void> init() async {
    try {
      final dbPath = p.join(await getDatabasesPath(), 'finance_mvp.db');
      _db = await openDatabase(dbPath, version: 1,
          onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE categories(
            id INTEGER PRIMARY KEY, name TEXT, iconCode INTEGER,
            colorValue INTEGER, isIncome INTEGER)''');
        await db.execute('''
          CREATE TABLE transactions(
            id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER,
            isIncome INTEGER, amount INTEGER, note TEXT, createdAt TEXT)''');
        await db.execute(
            'CREATE INDEX idx_tx_created ON transactions(createdAt)');
        await db.execute(
            'CREATE TABLE budgets(categoryId INTEGER PRIMARY KEY, limitRub INTEGER)');
        for (final c in defaultCategories) {
          await db.insert('categories', c.toMap());
        }
      });
      await _reload();
    } catch (e) {
      error = e.toString();
      notifyListeners();
    }
  }

  Future<void> _reload() async {
    final db = _db!;
    categories = (await db.query('categories')).map(Category.fromMap).toList();
    txs = (await db.query('transactions', orderBy: 'createdAt DESC'))
        .map(Tx.fromMap)
        .toList();
    budgets.clear();
    for (final r in await db.query('budgets')) {
      budgets[r['categoryId'] as int] = r['limitRub'] as int;
    }
    notifyListeners();
  }

  List<Category> cats(bool income) =>
      categories.where((c) => c.isIncome == income).toList();

  Category catById(int id) => categories.firstWhere(
        (c) => c.id == id,
        orElse: () => Category(
            id: id, name: 'Без категории', icon: Icons.help_outline, colorValue: 0xFF90A4AE, isIncome: false),
      );

  int get balance =>
      txs.fold(0, (s, t) => s + (t.isIncome ? t.amountMinor : -t.amountMinor));

  bool _sameMonth(DateTime a, DateTime b) => a.year == b.year && a.month == b.month;

  int monthIncome([DateTime? month]) {
    final m = month ?? DateTime.now();
    return txs.where((t) => t.isIncome && _sameMonth(t.date, m)).fold(0, (s, t) => s + t.amountMinor);
  }

  int monthExpense([DateTime? month]) {
    final m = month ?? DateTime.now();
    return txs.where((t) => !t.isIncome && _sameMonth(t.date, m)).fold(0, (s, t) => s + t.amountMinor);
  }

  Map<Category, int> spentByCategory(bool income, [DateTime? month]) {
    final m = month ?? DateTime.now();
    final map = <int, int>{};
    for (final t in txs.where((t) => t.isIncome == income && _sameMonth(t.date, m))) {
      map[t.categoryId] = (map[t.categoryId] ?? 0) + t.amountMinor;
    }
    return {for (final e in map.entries) catById(e.key): e.value};
  }

  Future<void> addTx({
    required int categoryId,
    required bool isIncome,
    required int amountMinor,
    String note = '',
  }) async {
    await _db!.insert('transactions', {
      'categoryId': categoryId,
      'isIncome': isIncome ? 1 : 0,
      'amount': amountMinor,
      'note': note,
      'createdAt': DateTime.now().toIso8601String(),
    });
    await _reload();
  }

  Future<void> deleteTx(int id) async {
    await _db!.delete('transactions', where: 'id = ?', whereArgs: [id]);
    await _reload();
  }

  Future<void> setBudget(int categoryId, int limitRub) async {
    await _db!.insert('budgets', {'categoryId': categoryId, 'limitRub': limitRub},
        conflictAlgorithm: ConflictAlgorithm.replace);
    budgets[categoryId] = limitRub;
    notifyListeners();
  }

  Future<void> removeBudget(int categoryId) async {
    await _db!.delete('budgets', where: 'categoryId = ?', whereArgs: [categoryId]);
    budgets.remove(categoryId);
    notifyListeners();
  }
}

// ============================ Приложение ========================

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => FinanceModel()..init(),
      child: MaterialApp(
        title: 'Финансы',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E7D32)),
        ),
        home: const RootScreen(),
      ),
    );
  }
}

class RootScreen extends StatefulWidget {
  const RootScreen({super.key});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    if (model.error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Ошибка запуска: ${model.error}',
                textAlign: TextAlign.center),
          ),
        ),
      );
    }
    if (!model.ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final pages = [const HomeScreen(), const ReportsScreen(), const BudgetsScreen()];
    return Scaffold(
      body: pages[_tab],
      floatingActionButton: _tab == 0 ? const AddButton() : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Операции'),
          NavigationDestination(icon: Icon(Icons.donut_small_outlined), selectedIcon: Icon(Icons.donut_small), label: 'Отчёты'),
          NavigationDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings), label: 'Бюджеты'),
        ],
      ),
    );
  }
}

class AddButton extends StatelessWidget {
  const AddButton({super.key});

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AddScreen()),
      ),
      icon: const Icon(Icons.add),
      label: const Text('Операция'),
    );
  }
}

// ============================ Главный экран =====================

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Доступно', style: TextStyle(fontSize: 14)),
                  Text(money(model.balance),
                      style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.arrow_downward, size: 16, color: Colors.green.shade700),
                      const SizedBox(width: 4),
                      Text(money(model.monthIncome(), showSign: true),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 16),
                      Icon(Icons.arrow_upward, size: 16, color: Colors.red.shade700),
                      const SizedBox(width: 4),
                      Text(money(-model.monthExpense(), showSign: true),
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Последние операции',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: model.txs.isEmpty
                ? const Center(
                    child: Text('Пока пусто.\nНажмите «Операция», чтобы добавить трату',
                        textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)))
                : ListView.builder(
                    itemCount: model.txs.length,
                    itemBuilder: (context, i) {
                      final t = model.txs[i];
                      final cat = model.catById(t.categoryId);
                      return Dismissible(
                        key: ValueKey(t.id),
                        direction: DismissDirection.endToStart,
                        confirmDismiss: (_) async {
                          return (await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Удалить операцию?'),
                                  content: Text('${cat.name}: ${money(t.isIncome ? t.amountMinor : -t.amountMinor, showSign: true)}'),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(ctx, false),
                                        child: const Text('Отмена')),
                                    TextButton(
                                        onPressed: () => Navigator.pop(ctx, true),
                                        child: const Text('Удалить',
                                            style: TextStyle(color: Colors.red))),
                                  ],
                                ),
                              )) ??
                              false;
                        },
                        onDismissed: (_) => model.deleteTx(t.id),
                        background: Container(
                          color: Colors.red,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: tinted(cat.colorValue, 0.2),
                            child: Icon(cat.icon, color: cat.color),
                          ),
                          title: Text(cat.name + (t.note.isEmpty ? '' : ' - ${t.note}')),
                          subtitle:
                              Text(DateFormat('d MMMM, HH:mm', 'ru').format(t.date)),
                          trailing: Text(
                            money(t.isIncome ? t.amountMinor : -t.amountMinor, showSign: true),
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: t.isIncome ? Colors.green.shade700 : Colors.black87,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ========================= Экран добавления =====================

class AddScreen extends StatefulWidget {
  const AddScreen({super.key});

  @override
  State<AddScreen> createState() => _AddScreenState();
}

class _AddScreenState extends State<AddScreen> {
  bool _isIncome = false;
  int? _categoryId;
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final model = context.read<FinanceModel>();
    final value = int.tryParse(_amountCtrl.text.replaceAll(' ', '')) ?? 0;
    if (value <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Введите сумму больше нуля')));
      return;
    }
    if (_categoryId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Выберите категорию')));
      return;
    }
    await model.addTx(
      categoryId: _categoryId!,
      isIncome: _isIncome,
      amountMinor: value * 100,
      note: _noteCtrl.text.trim(),
    );
    if (context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final cats = model.cats(_isIncome);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Новая операция'),
        actions: [TextButton(onPressed: _save, child: const Text('Сохранить'))],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Расход'), icon: Icon(Icons.arrow_upward)),
              ButtonSegment(value: true, label: Text('Доход'), icon: Icon(Icons.arrow_downward)),
            ],
            selected: {_isIncome},
            onSelectionChanged: (s) => setState(() {
              _isIncome = s.first;
              _categoryId = null;
            }),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _amountCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
            decoration: const InputDecoration(
              hintText: '0',
              suffixText: 'Р',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          const Text('Категория', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: cats
                .map((c) => ChoiceChip(
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(c.icon, size: 18, color: c.color),
                          const SizedBox(width: 6),
                          Text(c.name),
                        ],
                      ),
                      selected: _categoryId == c.id,
                      onSelected: (_) => setState(() => _categoryId = c.id),
                    ))
                .toList(),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: 'Комментарий (необязательно)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================ Экран отчётов =====================

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  void _shift(int d) {
    setState(() => _month = DateTime(_month.year, _month.month + d));
  }

  bool get _canGoForward {
    final now = DateTime.now();
    return _month.isBefore(DateTime(now.year, now.month));
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final income = model.monthIncome(_month);
    final expense = model.monthExpense(_month);
    final byCat = model.spentByCategory(false, _month).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final maxSpent = byCat.isEmpty ? 1 : byCat.first.value;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
              Text(DateFormat('MMMM yyyy', 'ru').format(_month),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(
                onPressed: _canGoForward ? () => _shift(1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _StatCard(title: 'Доходы', amount: money(income), color: Colors.green)),
              const SizedBox(width: 12),
              Expanded(child: _StatCard(title: 'Расходы', amount: money(expense), color: Colors.red)),
            ],
          ),
          const SizedBox(height: 24),
          const Text('Расходы по категориям', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          if (byCat.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                  child: Text('Нет расходов за этот месяц',
                      style: TextStyle(color: Colors.grey))),
            )
          else
            ...byCat.map((e) {
              final c = e.key;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: tinted(c.colorValue, 0.2),
                      child: Icon(c.icon, size: 16, color: c.color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(c.name),
                              Text(money(e.value),
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: e.value / maxSpent,
                              minHeight: 8,
                              backgroundColor: Colors.grey.shade200,
                              color: c.color,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final String amount;
  final Color color;

  const _StatCard({required this.title, required this.amount, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(amount, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

// ============================ Экран бюджетов ====================

class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  Future<void> _editLimit(BuildContext context, FinanceModel model, Category cat) async {
    final ctrl = TextEditingController(
      text: model.budgets.containsKey(cat.id) ? model.budgets[cat.id].toString() : '',
    );
    final hasBudget = model.budgets.containsKey(cat.id);
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Лимит: ${cat.name}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
              suffixText: 'Руб. в месяц', border: OutlineInputBorder()),
        ),
        actions: [
          if (hasBudget)
            TextButton(
              onPressed: () {
                model.removeBudget(cat.id);
                Navigator.pop(ctx);
              },
              child: const Text('Удалить', style: TextStyle(color: Colors.red)),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () {
              final v = int.tryParse(ctrl.text) ?? 0;
              if (v > 0) model.setBudget(cat.id, v);
              Navigator.pop(ctx);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final expenseCats = model.cats(false);
    final spent = model.spentByCategory(false);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Месячные лимиты',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('Нажмите на категорию, чтобы задать лимит',
              style: TextStyle(color: Colors.grey.shade600)),
          const SizedBox(height: 12),
          ...expenseCats.map((c) {
            final limit = model.budgets[c.id];
            final used = spent[c.id] ?? 0;
            return Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _editLimit(context, model, c),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: tinted(c.colorValue, 0.2),
                            child: Icon(c.icon, size: 16, color: c.color),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                              child: Text(c.name,
                                  style: const TextStyle(fontWeight: FontWeight.w600))),
                          Text(
                            limit == null
                                ? 'Задать лимит'
                                : '${money(used)} / ${money(limit * 100)}',
                            style:
                                TextStyle(color: limit == null ? Colors.grey : Colors.black87),
                          ),
                        ],
                      ),
                      if (limit != null) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(
                          value: (used / (limit * 100)).clamp(0.0, 1.0),
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(4),
                          backgroundColor: Colors.grey.shade200,
                          color: used > limit * 100 ? Colors.red : c.color,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
