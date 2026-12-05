import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Цвет из целого ARGB без deprecated-членов Color.
Color catColor(int v) => Color.fromARGB(
    (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);

/// Полупрозрачный оттенок цвета для подложек.
Color tinted(int colorValue, double alpha) =>
    catColor(colorValue).withAlpha((alpha * 255).round());

/// Типы счетов.
const String accCard = 'card';
const String accCash = 'cash';
const String accDeposit = 'deposit';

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
        icon: iconByCode[m['iconCode'] as int] ?? Icons.help_outline,
        colorValue: m['colorValue'] as int,
        isIncome: (m['isIncome'] as int) == 1,
      );
}

class Account {
  final int id;
  final String name;
  final String type; // accCard | accCash | accDeposit
  final double ratePct; // годовая ставка, %
  final DateTime? endDate; // конец срока вклада
  final int openingMinor; // начальный баланс в копейках

  const Account({
    required this.id,
    required this.name,
    required this.type,
    this.ratePct = 0,
    this.endDate,
    this.openingMinor = 0,
  });

  bool get isDeposit => type == accDeposit;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'type': type,
        'ratePct': ratePct,
        'endDate': endDate?.toIso8601String(),
        'openingMinor': openingMinor,
      };

  factory Account.fromMap(Map<String, Object?> m) => Account(
        id: m['id'] as int,
        name: (m['name'] as String?) ?? 'Счёт',
        type: (m['type'] as String?) ?? accCard,
        ratePct: (m['ratePct'] as num?)?.toDouble() ?? 0,
        endDate: m['endDate'] == null
            ? null
            : DateTime.tryParse(m['endDate'] as String),
        openingMinor: (m['openingMinor'] as int?) ?? 0,
      );
}

class Tx {
  final int id;
  final int? categoryId; // null у перевода
  final bool isIncome;
  final int amountMinor; // деньги в копейках (int)
  final String note;
  final DateTime date; // дата операции (opDate)
  final int accountId;
  final int? transferToAccountId; // заполнен только у перевода

  const Tx({
    required this.id,
    required this.categoryId,
    required this.isIncome,
    required this.amountMinor,
    required this.note,
    required this.date,
    required this.accountId,
    this.transferToAccountId,
  });

  bool get isTransfer => transferToAccountId != null;

  factory Tx.fromMap(Map<String, Object?> m) => Tx(
        id: m['id'] as int,
        categoryId: m['categoryId'] as int?,
        isIncome: (m['isIncome'] as int) == 1,
        amountMinor: m['amount'] as int,
        note: (m['note'] as String?) ?? '',
        date: DateTime.parse(
            (m['opDate'] as String?) ?? m['createdAt'] as String),
        accountId: (m['accountId'] as int?) ?? 0,
        transferToAccountId: m['transferToAccountId'] as int?,
      );
}

class RepeatTemplate {
  final int id;
  final int categoryId;
  final int accountId;
  final bool isIncome;
  final int amountMinor;
  final String note;
  final int dayOfMonth; // 1..28 — день месяца для платежа
  final String? lastMonth; // 'yyyy-MM' месяца, в котором уже записано

  const RepeatTemplate({
    required this.id,
    required this.categoryId,
    required this.accountId,
    required this.isIncome,
    required this.amountMinor,
    required this.note,
    required this.dayOfMonth,
    this.lastMonth,
  });

  /// Срок наступил и в этом месяце операция ещё не записана.
  bool isDueNow(DateTime now) =>
      now.day >= dayOfMonth && lastMonth != yyyyMM(now);

  /// До конца текущего месяца платёж ждёт подтверждения.
  bool isUpcoming(DateTime now) =>
      now.day < dayOfMonth && lastMonth != yyyyMM(now);

  Map<String, Object?> toMap() => {
        'id': id,
        'categoryId': categoryId,
        'accountId': accountId,
        'isIncome': isIncome ? 1 : 0,
        'amount': amountMinor,
        'note': note,
        'dayOfMonth': dayOfMonth,
        'lastMonth': lastMonth,
      };

  factory RepeatTemplate.fromMap(Map<String, Object?> m) => RepeatTemplate(
        id: m['id'] as int,
        categoryId: m['categoryId'] as int,
        accountId: (m['accountId'] as int?) ?? 0,
        isIncome: (m['isIncome'] as int) == 1,
        amountMinor: m['amount'] as int,
        note: (m['note'] as String?) ?? '',
        dayOfMonth: (m['dayOfMonth'] as int?) ?? 1,
        lastMonth: m['lastMonth'] as String?,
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

/// Поиск иконки по сохранённому коду — только из готовой карты констант.
final Map<int, IconData> iconByCode = {
  for (final c in defaultCategories) c.icon.codePoint: c.icon,
};

String money(int minor, {bool showSign = false}) {
  final neg = minor < 0;
  final abs = minor.abs();
  final rub = (abs ~/ 100)
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ' ');
  final kop = (abs % 100).toString().padLeft(2, '0');
  final sign = showSign ? (neg ? '-' : (abs == 0 ? '' : '+')) : (neg ? '-' : '');
  return '$sign$rub,$kop руб.';
}

String yyyyMM(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

String dayHeaderLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final that = DateTime(d.year, d.month, d.day);
  final diff = today.difference(that).inDays;
  if (diff == 0) return 'Сегодня';
  if (diff == 1) return 'Вчера';
  return DateFormat('d MMMM y', 'ru').format(d);
}

String monthTitle(DateTime d) => DateFormat('MMMM y', 'ru').format(d);
