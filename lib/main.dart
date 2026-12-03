import 'package:flutter/material.dart';
// import 'package:flutter_localizations/flutter_localizations.dart';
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

// const appLocale = Locale('ru');
// 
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
  final DateTime date; // дата операции (opDate), с v0.2.0 выбирается пользователем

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
        date: DateTime.parse(
            (m['opDate'] as String?) ?? m['createdAt'] as String),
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

/// Заголовок дня для группировки истории: Сегодня / Вчера / d месяц год.
String dayHeaderLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final that = DateTime(d.year, d.month, d.day);
  final diff = today.difference(that).inDays;
  if (diff == 0) return 'Сегодня';
  if (diff == 1) return 'Вчера';
  return DateFormat('d MMMM y', 'ru').format(d);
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
      _db = await openDatabase(
        dbPath,
        version: 2,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE categories(
              id INTEGER PRIMARY KEY, name TEXT, iconCode INTEGER,
              colorValue INTEGER, isIncome INTEGER)''');
          await db.execute('''
            CREATE TABLE transactions(
              id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER,
              isIncome INTEGER, amount INTEGER, note TEXT,
              createdAt TEXT, opDate TEXT)''');
          await db.execute(
              'CREATE INDEX idx_tx_opdate ON transactions(opDate)');
          await db.execute(
              'CREATE TABLE budgets(categoryId INTEGER PRIMARY KEY, limitRub INTEGER)');
          for (final c in defaultCategories) {
            await db.insert('categories', c.toMap());
          }
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          // v1 -> v2: добавляем столбец opDate. Старым записям
          // присваиваем дату создания — данные пилота сохраняются.
          if (oldVersion < 2) {
            await db.execute(
                'ALTER TABLE transactions ADD COLUMN opDate TEXT');
            await db.execute('UPDATE transactions SET opDate = createdAt');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_tx_opdate ON transactions(opDate)');
          }
        },
      );
      await _reload();
    } catch (e) {
      error = e.toString();
      notifyListeners();
    }
  }

  Future<void> _reload() async {
    final db = _db!;
    categories = (await db.query('categories'))
        .map(Category.fromMap)
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    // Сортируем по дате операции: записи «задним числом» встают на своё место.
    txs = (await db.query('transactions', orderBy: 'opDate DESC, id DESC'))
        .map(Tx.fromMap)
        .toList();
    budgets.clear();
    for (final row in await db.query('budgets')) {
      budgets[row['categoryId'] as int] = row['limitRub'] as int;
    }
    notifyListeners();
  }

  Category? categoryById(int id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> addTx({
    required int categoryId,
    required bool isIncome,
    required int amountMinor,
    String note = '',
    required DateTime date,
  }) async {
    await _db!.insert('transactions', {
      'categoryId': categoryId,
      'isIncome': isIncome ? 1 : 0,
      'amount': amountMinor,
      'note': note,
      'createdAt': DateTime.now().toIso8601String(),
      'opDate': date.toIso8601String(),
    });
    await _reload();
  }

  Future<void> deleteTx(int id) async {
    await _db!.delete('transactions', where: 'id = ?', whereArgs: [id]);
    await _reload();
  }

  Future<void> setBudget(int categoryId, int? limitRub) async {
    if (limitRub == null) {
      await _db!.delete('budgets', where: 'categoryId = ?',
          whereArgs: [categoryId]);
    } else {
      await _db!.insert('budgets',
          {'categoryId': categoryId, 'limitRub': limitRub},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await _reload();
  }

  int get balance =>
      txs.fold(0, (s, t) => s + (t.isIncome ? t.amountMinor : -t.amountMinor));

  List<Tx> monthTxs(DateTime month) => txs
      .where((t) => t.date.year == month.year && t.date.month == month.month)
      .toList();

  Map<int, int> categoryTotals(List<Tx> list) {
    final totals = <int, int>{};
    for (final t in list) {
      totals[t.categoryId] = (totals[t.categoryId] ?? 0) + t.amountMinor;
    }
    return totals;
  }
}

// ========================= Каркас приложения ===================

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
          colorSchemeSeed: const Color(0xFF2E7D32),
          useMaterial3: true,
        ),
        // locale: appLocale,
        // supportedLocales: const [appLocale],
        // localizationsDelegates: const [
        // GlobalMaterialLocalizations.delegate,
        // GlobalWidgetsLocalizations.delegate,
        //  GlobalCupertinoLocalizations.delegate,
        // ],
        home: const RootShell(),
      ),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    if (model.error != null) {
      return ErrorScreen(message: model.error!);
    }
    if (!model.ready) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          HomeScreen(),
          HistoryScreen(),
          BudgetsScreen(),
          ReportsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Главная'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'История'),
          NavigationDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings), label: 'Бюджеты'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), selectedIcon: Icon(Icons.bar_chart), label: 'Отчёты'),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const AddOperationScreen())),
        child: const Icon(Icons.add),
      ),
    );
  }
}

class ErrorScreen extends StatelessWidget {
  final String message;
  const ErrorScreen({super.key, required this.message});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Ошибка')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Не удалось открыть базу данных:\n$message',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
}

// ============================ Главная ===========================

class _MonthSummary extends StatelessWidget {
  final String label;
  final int amount;
  final bool isIncome;

  const _MonthSummary({
    required this.label,
    required this.amount,
    required this.isIncome,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.black54, fontSize: 12)),
          Text(
            money(isIncome ? amount : -amount, showSign: true),
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: isIncome ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
            ),
          ),
        ],
      );
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final now = DateTime.now();
    final month = model.monthTxs(DateTime(now.year, now.month));
    final income =
        month.where((t) => t.isIncome).fold<int>(0, (s, t) => s + t.amountMinor);
    final expense =
        month.where((t) => !t.isIncome).fold<int>(0, (s, t) => s + t.amountMinor);
    final recent = model.txs.take(5).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Финансы')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Баланс', style: TextStyle(color: Colors.black54)),
                  Text(
                    money(model.balance),
                    style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _MonthSummary(label: 'Доходы за месяц', amount: income, isIncome: true),
                      _MonthSummary(label: 'Расходы за месяц', amount: expense, isIncome: false),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Последние операции', style: Theme.of(context).textTheme.titleMedium),
          if (recent.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('Пока пусто. Нажмите + чтобы добавить операцию')),
            )
          else
            ...recent.map(
                (t) => TxTile(tx: t, category: model.categoryById(t.categoryId))),
        ],
      ),
    );
  }
}

// ======================= Новая операция =========================

class AddOperationScreen extends StatefulWidget {
  const AddOperationScreen({super.key});

  @override
  State<AddOperationScreen> createState() => _AddOperationScreenState();
}

class _AddOperationScreenState extends State<AddOperationScreen> {
  bool _isIncome = false;
  int? _categoryId;
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  DateTime _date = DateTime.now();

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  // Выбор даты операции: сначала календарь (будущее запрещено),
  // затем время. По умолчанию — «сейчас».
  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(now) ? now : _date,
      firstDate: DateTime(2000),
      lastDate: now,
      locale: appLocale,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_date),
    );
    if (t == null || !mounted) return;
    setState(() => _date = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final text =
        _amountCtrl.text.replaceAll(' ', '').replaceAll(',', '.');
    final value = double.tryParse(text);
    if (value == null || value <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Введите корректную сумму')));
      return;
    }
    if (_categoryId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Выберите категорию')));
      return;
    }
    final model = context.read<FinanceModel>();
    await model.addTx(
      categoryId: _categoryId!,
      isIncome: _isIncome,
      amountMinor: (value * 100).round(),
      note: _noteCtrl.text.trim(),
      date: _date,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final cats =
        model.categories.where((c) => c.isIncome == _isIncome).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Новая операция')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                  value: false, label: Text('Расход'), icon: Icon(Icons.arrow_upward)),
              ButtonSegment(
                  value: true, label: Text('Доход'), icon: Icon(Icons.arrow_downward)),
            ],
            selected: {_isIncome},
            onSelectionChanged: (s) => setState(() {
              _isIncome = s.first;
              _categoryId = null;
            }),
          ),
          const SizedBox(height: 16),
          Text('Категория', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in cats)
                ChoiceChip(
                  avatar: Icon(c.icon, size: 18, color: c.color),
                  label: Text(c.name),
                  selected: _categoryId == c.id,
                  onSelected: (_) => setState(() => _categoryId = c.id),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amountCtrl,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Сумма',
              suffixText: 'руб.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Комментарий',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.event),
              title: const Text('Дата операции'),
              subtitle:
                  Text(DateFormat('d MMMM y, HH:mm', 'ru').format(_date)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickDate,
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }
}

// ============================ История ===========================

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final txs = model.txs;
    if (txs.isEmpty) {
      return const Scaffold(
        appBar: AppBar(title: Text('История')),
        body: Center(child: Text('Операций пока нет')),
      );
    }

    // Плоский список строк: String — заголовок дня, Tx — операция.
    // Группировка за один проход по уже отсортированному списку.
    final rows = <Object>[];
    String? lastKey;
    for (final t in txs) {
      final key = DateFormat('yyyy-MM-dd').format(t.date);
      if (key != lastKey) {
        rows.add(dayHeaderLabel(t.date));
        lastKey = key;
      }
      rows.add(t);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('История')),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final row = rows[i];
          if (row is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                row,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            );
          }
          final t = row as Tx;
          return TxTile(
              tx: t, category: model.categoryById(t.categoryId), dismissible: true);
        },
      ),
    );
  }
}

/// Строка операции. Категория, под ней «комментарий · время».
class TxTile extends StatelessWidget {
  final Tx tx;
  final Category? category;
  final bool dismissible;

  const TxTile({
    super.key,
    required this.tx,
    required this.category,
    this.dismissible = false,
  });

  Future<bool?> _confirmDelete(BuildContext context) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Удалить операцию?'),
          content: Text('${category?.name ?? 'Операция'} на ${money(tx.amountMinor)}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Удалить')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = category;
    final time = DateFormat('HH:mm').format(tx.date);
    final subtitle = tx.note.isEmpty ? time : '${tx.note} · $time';
    final tile = ListTile(
      leading: CircleAvatar(
        backgroundColor: c == null ? Colors.grey : tinted(c.colorValue, 0.15),
        child: Icon(c?.icon ?? Icons.help_outline, color: c?.color),
      ),
      title: Text(c?.name ?? 'Без категории'),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Text(
        money(tx.isIncome ? tx.amountMinor : -tx.amountMinor, showSign: true),
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: tx.isIncome ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
        ),
      ),
    );
    if (!dismissible) return tile;
    return Dismissible(
      key: ValueKey('tx-${tx.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        color: const Color(0xFFC62828),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      confirmDismiss: (_) => _confirmDelete(context),
      onDismissed: (_) => context.read<FinanceModel>().deleteTx(tx.id),
      child: tile,
    );
  }
}

// ============================ Бюджеты ===========================

class BudgetsScreen extends StatelessWidget {
  const BudgetsScreen({super.key});

  Future<void> _editBudget(BuildContext context, Category c) async {
    final model = context.read<FinanceModel>();
    final current = model.budgets[c.id];
    final ctrl = TextEditingController(text: current?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Лимит: ${c.name}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Лимит на месяц, руб.',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сохранить')),
        ],
      ),
    );
    // Читаем значение ДО dispose контроллера.
    final text = ctrl.text.trim().replaceAll(' ', '').replaceAll(',', '.');
    ctrl.dispose();
    if (ok != true || !context.mounted) return;
    final limit = text.isEmpty ? null : int.tryParse(text);
    if (text.isNotEmpty && limit == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Введите целое число рублей')));
      return;
    }
    await model.setBudget(c.id, limit);
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final now = DateTime.now();
    final month = model.monthTxs(DateTime(now.year, now.month));
    final totals = model.categoryTotals(month.where((t) => !t.isIncome).toList());
    final cats = model.categories.where((c) => !c.isIncome).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Бюджеты')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final c in cats)
            Builder(builder: (context) {
              final limit = model.budgets[c.id];
              final spent = totals[c.id] ?? 0;
              final over = limit != null && spent > limit * 100;
              return Card(
                child: ListTile(
                  onTap: () => _editBudget(context, c),
                  leading: CircleAvatar(
                    backgroundColor: tinted(c.colorValue, 0.15),
                    child: Icon(c.icon, color: c.color),
                  ),
                  title: Text(c.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 6),
                      if (limit == null)
                        const Text(
                          'Лимит не задан — нажмите, чтобы установить',
                          style: TextStyle(color: Colors.black54),
                        )
                      else
                        LinearProgressIndicator(
                          value:
                              (spent / (limit * 100)).clamp(0.0, 1.0),
                          color: over ? const Color(0xFFC62828) : c.color,
                          backgroundColor: Colors.black12,
                        ),
                      const SizedBox(height: 4),
                      Text(
                        limit == null
                            ? 'Потрачено ${money(spent)}'
                            : over
                                ? 'Потрачено ${money(spent)} — превышение на ${money(spent - limit * 100)}'
                                : 'Потрачено ${money(spent)} из ${money(limit * 100)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: over ? const Color(0xFFC62828) : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  trailing: const Icon(Icons.edit_outlined),
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ============================ Отчёты ============================

/// Карточка сводки. Тапабельная: переключает разбивку по категориям
/// между доходами и расходами.
class _SummaryCard extends StatelessWidget {
  final String label;
  final int amount;
  final int colorValue;
  final bool selected;
  final VoidCallback onTap;

  const _SummaryCard({
    required this.label,
    required this.amount,
    required this.colorValue,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tinted(colorValue, selected ? 0.18 : 0.06),
            border: Border.all(
              color: selected ? catColor(colorValue) : Colors.transparent,
              width: 2,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(color: Colors.black54, fontSize: 12)),
              Text(
                money(amount),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: catColor(colorValue),
                ),
              ),
            ],
          ),
        ),
      );
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _showIncome = false;

  void _shift(int months) =>
      setState(() => _month = DateTime(_month.year, _month.month + months, 1));

  @override
  Widget build(BuildContext context) {
    final model = context.watch<FinanceModel>();
    final month = model.monthTxs(_month);
    final income =
        month.where((t) => t.isIncome).fold<int>(0, (s, t) => s + t.amountMinor);
    final expense =
        month.where((t) => !t.isIncome).fold<int>(0, (s, t) => s + t.amountMinor);
    final totalSel =
        _showIncome ? (income == 0 ? 1 : income) : (expense == 0 ? 1 : expense);
    final totals = model
        .categoryTotals(month.where((t) => t.isIncome == _showIncome).toList());
    final entries = [
      for (final c in model.categories)
        if (totals[c.id] != null) MapEntry(c, totals[c.id]!)
    ]..sort((a, b) => b.value.compareTo(a.value));
    final maxTotal = entries.isEmpty ? 1 : entries.first.value;

    return Scaffold(
      appBar: AppBar(title: const Text('Отчёты')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
              Text(DateFormat('MMMM y', 'ru').format(_month),
                  style: Theme.of(context).textTheme.titleMedium),
              IconButton(onPressed: () => _shift(1), icon: const Icon(Icons.chevron_right)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _SummaryCard(
                  label: 'Доходы',
                  amount: income,
                  colorValue: 0xFF2E7D32,
                  selected: _showIncome,
                  onTap: () => setState(() => _showIncome = true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryCard(
                  label: 'Расходы',
                  amount: expense,
                  colorValue: 0xFFC62828,
                  selected: !_showIncome,
                  onTap: () => setState(() => _showIncome = false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            _showIncome ? 'Доходы по категориям' : 'Расходы по категориям',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(_showIncome
                    ? 'В этом месяце доходов нет'
                    : 'В этом месяце расходов нет'),
              ),
            )
          else
            for (final e in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(e.key.icon, size: 16, color: e.key.color),
                        const SizedBox(width: 6),
                        Expanded(child: Text(e.key.name)),
                        Text(
                          '${money(e.value)} · ${(e.value / totalSel * 100).round()}%',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: e.value / maxTotal,
                        minHeight: 6,
                        color: e.key.color,
                        backgroundColor: Colors.black12,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}
