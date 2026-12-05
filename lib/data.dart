import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'models.dart';

class FinanceModel extends ChangeNotifier {
  Database? _db;
  String? error;

  /// Путь к файлу базы — нужен для резервного копирования.
  String dbFilePath = '';
  String themeName = 'system'; // system | light | dark

  List<Category> categories = [];
  List<Tx> txs = [];
  List<Account> accounts = [];
  List<RepeatTemplate> templates = [];
  final Map<int, int> budgets = {}; // categoryId -> лимит в рублях

  late Map<int, Category> categoryById;
  late Map<int, Account> accountById;

  bool get ready => _db != null;
  Account? account(int id) => accountById[id];
  Category? category(int id) => categoryById[id];

  Future<void> init() async {
    try {
      final dbPath = p.join(await getDatabasesPath(), 'finance_mvp.db');
      dbFilePath = dbPath;
      _db = await openDatabase(
        dbPath,
        version: 3,
        onCreate: (db, version) => _createV3(db),
        onUpgrade: (db, oldV, newV) async {
          if (oldV < 2) {
            // v1 -> v2: дата операции, старым записям — дата создания.
            await db.execute('ALTER TABLE transactions ADD COLUMN opDate TEXT');
            await db.execute('UPDATE transactions SET opDate = createdAt');
            await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_tx_opdate ON transactions(opDate)');
          }
          if (oldV < 3) await _upgradeToV3(db);
        },
      );
      await reload();
    } catch (e) {
      error = e.toString();
      notifyListeners();
    }
  }

  Future<void> _createV3(Database db) async {
    await db.execute('''
      CREATE TABLE categories(
        id INTEGER PRIMARY KEY, name TEXT, iconCode INTEGER,
        colorValue INTEGER, isIncome INTEGER)''');
    await db.execute('''
      CREATE TABLE accounts(
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, type TEXT,
        ratePct REAL, endDate TEXT, openingMinor INTEGER)''');
    await db.execute('''
      CREATE TABLE transactions(
        id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER,
        isIncome INTEGER, amount INTEGER, note TEXT,
        createdAt TEXT, opDate TEXT, accountId INTEGER,
        transferToAccountId INTEGER)''');
    await db.execute('CREATE INDEX idx_tx_opdate ON transactions(opDate)');
    await db.execute(
        'CREATE TABLE budgets(categoryId INTEGER PRIMARY KEY, limitRub INTEGER)');
    await db.execute('''
      CREATE TABLE templates(
        id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER,
        accountId INTEGER, isIncome INTEGER, amount INTEGER, note TEXT,
        dayOfMonth INTEGER, lastMonth TEXT)''');
    await db.execute(
        'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT)');
    for (final c in defaultCategories) {
      await db.insert('categories', c.toMap());
    }
    await db.insert('accounts',
        const Account(id: 0, name: 'Основная карта', type: accCard).toMap());
  }

  Future<void> _upgradeToV3(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS accounts(
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, type TEXT,
        ratePct REAL, endDate TEXT, openingMinor INTEGER)''');
    // ALTER не умеет «если нет столбца» — проверяем PRAGMA.
    final cols = await db.rawQuery('PRAGMA table_info(transactions)');
    final names = cols.map((c) => c['name'] as String).toSet();
    if (!names.contains('accountId')) {
      await db.execute('ALTER TABLE transactions ADD COLUMN accountId INTEGER');
    }
    if (!names.contains('transferToAccountId')) {
      await db.execute(
          'ALTER TABLE transactions ADD COLUMN transferToAccountId INTEGER');
    }
    final existing = await db.query('accounts', limit: 1);
    int accId;
    if (existing.isEmpty) {
      accId = await db.insert('accounts',
          const Account(id: 0, name: 'Основная карта', type: accCard).toMap());
    } else {
      accId = existing.first['id'] as int;
    }
    await db.execute(
        'UPDATE transactions SET accountId = ? WHERE accountId IS NULL',
        [accId]);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS templates(
        id INTEGER PRIMARY KEY AUTOINCREMENT, categoryId INTEGER,
        accountId INTEGER, isIncome INTEGER, amount INTEGER, note TEXT,
        dayOfMonth INTEGER, lastMonth TEXT)''');
    await db.execute(
        'CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT)');
  }

  Future<void> reload() async {
    final db = _db;
    if (db == null) return;
    categories = (await db.query('categories', orderBy: 'id'))
        .map(Category.fromMap)
        .toList();
    accountById = {
      for (final a in (await db.query('accounts', orderBy: 'id'))
          .map(Account.fromMap))
        a.id: a
    };
    accounts = accountById.values.toList();
    categoryById = {for (final c in categories) c.id: c};
    txs = (await db.query('transactions', orderBy: 'opDate DESC, id DESC'))
        .map(Tx.fromMap)
        .toList();
    templates = (await db.query('templates', orderBy: 'dayOfMonth'))
        .map(RepeatTemplate.fromMap)
        .toList();
    budgets
      ..clear()
      ..addEntries((await db.query('budgets'))
          .map((r) => MapEntry(r['categoryId'] as int,
              (r['limitRub'] as int?) ?? 0)));
    final s = await db.query('settings', where: 'key = ?', whereArgs: ['theme']);
    themeName =
        s.isEmpty ? 'system' : (s.first['value'] as String?) ?? 'system';
    notifyListeners();
  }

  // ---------- Балансы ----------

  /// Баланс каждого счёта: начальный + все операции одним проходом.
  /// Перевод двигает два счёта и не считается расходом.
  Map<int, int> balances() {
    final m = {for (final a in accounts) a.id: a.openingMinor};
    for (final t in txs) {
      if (t.isTransfer) {
        m[t.accountId] = (m[t.accountId] ?? 0) - t.amountMinor;
        final to = t.transferToAccountId;
        if (to != null) m[to] = (m[to] ?? 0) + t.amountMinor;
      } else {
        m[t.accountId] = (m[t.accountId] ?? 0) +
            (t.isIncome ? t.amountMinor : -t.amountMinor);
      }
    }
    return m;
  }

  int get totalBalance => balances().values.fold(0, (s, v) => s + v);

  /// Доступно сейчас: без вкладов — их деньги «заморожены» до срока.
  int get availableBalance => balances().entries
      .where((e) => !(accountById[e.key]?.isDeposit ?? false))
      .fold(0, (s, e) => s + e.value);

  /// Оценка дохода вклада к концу срока: баланс × ставка × дни до конца / 365.
  /// Реальные проценты записываются операцией дохода — баланс не трогаем.
  int depositEstimate(Account a, int balanceMinor) {
    if (!a.isDeposit || a.ratePct <= 0) return 0;
    final end = a.endDate;
    if (end == null) return 0;
    final daysLeft = end.difference(DateTime.now()).inDays;
    if (daysLeft <= 0) return 0;
    return (balanceMinor * a.ratePct / 100 * daysLeft ~/ 365).round();
  }

  // ---------- Операции ----------

  Future<void> addOperation({
    required bool isIncome,
    required int categoryId,
    required int accountId,
    required int amountMinor,
    required String note,
    required DateTime date,
  }) async {
    final db = _db;
    if (db == null) return;
    await db.insert('transactions', {
      'categoryId': categoryId,
      'isIncome': isIncome ? 1 : 0,
      'amount': amountMinor,
      'note': note,
      'createdAt': DateTime.now().toIso8601String(),
      'opDate': date.toIso8601String(),
      'accountId': accountId,
      'transferToAccountId': null,
    });
    await reload();
  }

  Future<void> updateOperation(Tx t) async {
    final db = _db;
    if (db == null) return;
    await db.update(
        'transactions',
        {
          'categoryId': t.categoryId,
          'isIncome': t.isIncome ? 1 : 0,
          'amount': t.amountMinor,
          'note': t.note,
          'opDate': t.date.toIso8601String(),
          'accountId': t.accountId,
          'transferToAccountId': t.transferToAccountId,
        },
        where: 'id = ?',
        whereArgs: [t.id]);
    await reload();
  }

  Future<void> deleteTx(int id) async {
    final db = _db;
    if (db == null) return;
    await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
    await reload();
  }

  Future<void> addTransfer({
    required int fromId,
    required int toId,
    required int amountMinor,
    required String note,
    required DateTime date,
  }) async {
    final db = _db;
    if (db == null) return;
    await db.insert('transactions', {
      'categoryId': null,
      'isIncome': 0,
      'amount': amountMinor,
      'note': note,
      'createdAt': DateTime.now().toIso8601String(),
      'opDate': date.toIso8601String(),
      'accountId': fromId,
      'transferToAccountId': toId,
    });
    await reload();
  }

  // ---------- Счета ----------

  Future<int> addAccount(Account a) async {
    final db = _db;
    if (db == null) return -1;
    final id = await db.insert('accounts', a.toMap());
    await reload();
    return id;
  }

  Future<void> updateAccount(Account a) async {
    final db = _db;
    if (db == null) return;
    await db.update('accounts', a.toMap(),
        where: 'id = ?', whereArgs: [a.id]);
    await reload();
  }

  Future<void> deleteAccount(int id) async {
    final db = _db;
    if (db == null) return;
    // Счёт с операциями удалять нельзя — иначе балансы потеряют смысл.
    final used =
        txs.any((t) => t.accountId == id || t.transferToAccountId == id);
    if (used) return;
    await db.delete('accounts', where: 'id = ?', whereArgs: [id]);
    await reload();
  }

  // ---------- Шаблоны повторяющихся платежей ----------

  Future<void> addTemplate(RepeatTemplate t) async {
    final db = _db;
    if (db == null) return;
    final map = t.toMap()..remove('id');
    await db.insert('templates', map);
    await reload();
  }

  Future<void> updateTemplate(RepeatTemplate t) async {
    final db = _db;
    if (db == null) return;
    await db.update('templates', t.toMap(),
        where: 'id = ?', whereArgs: [t.id]);
    await reload();
  }

  Future<void> deleteTemplate(int id) async {
    final db = _db;
    if (db == null) return;
    await db.delete('templates', where: 'id = ?', whereArgs: [id]);
    await reload();
  }

  /// Подход Б: подтверждение создаёт операцию и помечает месяц записанным.
  Future<void> confirmTemplate(RepeatTemplate t) async {
    await addOperation(
      isIncome: t.isIncome,
      categoryId: t.categoryId,
      accountId: t.accountId,
      amountMinor: t.amountMinor,
      note: t.note,
      date: DateTime.now(),
    );
    await updateTemplate(RepeatTemplate(
      id: t.id,
      categoryId: t.categoryId,
      accountId: t.accountId,
      isIncome: t.isIncome,
      amountMinor: t.amountMinor,
      note: t.note,
      dayOfMonth: t.dayOfMonth,
      lastMonth: yyyyMM(DateTime.now()),
    ));
  }

  // ---------- Лимиты и тема ----------

  Future<void> setBudget(int categoryId, int limitRub) async {
    final db = _db;
    if (db == null) return;
    await db.insert('budgets', {'categoryId': categoryId, 'limitRub': limitRub},
        conflictAlgorithm: ConflictAlgorithm.replace);
    await reload();
  }

  Future<void> setTheme(String name) async {
    final db = _db;
    if (db == null) return;
    themeName = name;
    notifyListeners();
    await db.insert('settings', {'key': 'theme', 'value': name},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------- Отчёты ----------

  /// Итоги месяца одним проходом (переводы не считаются).
  Map<String, int> monthTotals(DateTime m) {
    int inc = 0, exp = 0;
    for (final t in txs) {
      if (t.isTransfer || t.date.year != m.year || t.date.month != m.month) {
        continue;
      }
      if (t.isIncome) {
        inc += t.amountMinor;
      } else {
        exp += t.amountMinor;
      }
    }
    return {'income': inc, 'expense': exp};
  }

  /// Расходы за последние n месяцев: [(месяц, сумма)] от старого к новому.
  List<MapEntry<DateTime, int>> monthsBack(int n) {
    final now = DateTime.now();
    final res = <MapEntry<DateTime, int>>[];
    for (int i = n - 1; i >= 0; i--) {
      final d = DateTime(now.year, now.month - i);
      res.add(MapEntry(d, monthTotals(d)['expense'] ?? 0));
    }
    return res;
  }

  /// Сумма расходов/доходов по категориям за месяц.
  Map<int, int> byCategory(DateTime m, {required bool income}) {
    final res = <int, int>{};
    for (final t in txs) {
      if (t.isTransfer || t.isIncome != income) continue;
      if (t.date.year != m.year || t.date.month != m.month) continue;
      res[t.categoryId ?? 0] = (res[t.categoryId ?? 0] ?? 0) + t.amountMinor;
    }
    return res;
  }

  /// Расходы по счетам за месяц.
  Map<int, int> byAccount(DateTime m) {
    final res = <int, int>{};
    for (final t in txs) {
      if (t.isTransfer || t.isIncome) continue;
      if (t.date.year != m.year || t.date.month != m.month) continue;
      res[t.accountId] = (res[t.accountId] ?? 0) + t.amountMinor;
    }
    return res;
  }

  /// Полная копия базы в [path]: контрольная точка WAL,
  /// затем копирование файла базы.
  Future<void> backupTo(String path) async {
    final db = _db;
    if (db == null) throw StateError('База не открыта');
    if (dbFilePath.isEmpty) throw StateError('Путь базы не известен');
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final f = File(dbFilePath);
    if (!await f.exists()) throw StateError('Файл базы не найден');
    await f.copy(path);
  }

  /// Закрыть базу (перед восстановлением из копии).
  Future<void> closeDb() async {
    await _db?.close();
    _db = null;
  }
}
