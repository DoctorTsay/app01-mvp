import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';

/// «Отчёты»: итоги месяца, сравнение с прошлым месяцем, динамика за
/// 6 месяцев, разбивки по категориям и по счетам. Переводы не учитываются.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late DateTime _month;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
  }

  void _shift(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    final prev = DateTime(_month.year, _month.month - 1);
    final totals = m.monthTotals(_month);
    final prevTotals = m.monthTotals(prev);
    final expense = totals['expense'] ?? 0;
    final prevExpense = prevTotals['expense'] ?? 0;
    final isCurrent = yyyyMM(_month) == yyyyMM(DateTime.now());
    final canForward = !isCurrent && _month.isBefore(DateTime.now());

    return Scaffold(
      appBar: AppBar(
        title: const Text('Отчёты'),
        actions: [
          IconButton(onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
          IconButton(
              onPressed: canForward ? () => _shift(1) : null,
              icon: const Icon(Icons.chevron_right)),
        ],
      ),
      body: !m.ready
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(monthTitle(_month),
                            style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 8),
                        _row('Доходы', money(totals['income'] ?? 0, showSign: true),
                            Colors.green),
                        _row('Расходы', money(expense), Colors.red),
                        const Divider(height: 20),
                        _row('Итог',
                            money((totals['income'] ?? 0) - expense),
                            (totals['income'] ?? 0) - expense >= 0
                                ? Colors.green
                                : Colors.red),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _CompareCard(current: expense, prev: prevExpense),
                const SizedBox(height: 12),
                _DynamicsCard(model: m),
                const SizedBox(height: 12),
                _CategoryBreakdown(model: m, month: _month),
                const SizedBox(height: 12),
                _AccountBreakdown(model: m, month: _month),
              ],
            ),
    );
  }

  Widget _row(String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(value,
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w600, fontSize: 16)),
        ],
      ),
    );
  }
}

/// Сравнение с прошлым месяцем: рост расходов — красный, падение — зелёный.
class _CompareCard extends StatelessWidget {
  const _CompareCard({required this.current, required this.prev});

  final int current;
  final int prev;

  @override
  Widget build(BuildContext context) {
    if (prev == 0) {
      return Card(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Нет расходов за прошлый месяц — не с чем сравнить')));
    }
    final diffPct = ((current - prev) * 100 / prev).round();
    final grew = diffPct > 0;
    final color = grew ? Colors.red : Colors.green;
    return Card(
      child: ListTile(
        leading: Icon(grew ? Icons.trending_up : Icons.trending_down, color: color),
        title: Text(grew
            ? '+${diffPct.abs()}% к прошлому месяцу'
            : '-${diffPct.abs()}% к прошлому месяцу'),
        subtitle: Text('Было: ${money(prev)} · Стало: ${money(current)}'),
        iconColor: color,
      ),
    );
  }
}

/// Динамика расходов за 6 месяцев: полосы, высота — доля от максимума.
class _DynamicsCard extends StatelessWidget {
  const _DynamicsCard({required this.model});

  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    final data = model.monthsBack(6);
    final max = data.map((e) => e.value).fold(0, (s, v) => s > v ? s : v);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Расходы за 6 месяцев',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final e in data)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: max == 0
                                  ? 4
                                  : ((e.value / max).clamp(0.02, 1.0)) * 90,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 4),
                            Text(DateFormat('MM.yy', 'ru').format(e.key),
                                style: Theme.of(context).textTheme.labelSmall),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (max > 0)
              Align(
                alignment: Alignment.centerRight,
                child: Text('максимум: ${money(max)}',
                    style: Theme.of(context).textTheme.labelSmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// Разбивка расходов по категориям с полосами доли.
class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({required this.model, required this.month});

  final FinanceModel model;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final byCat = model.byCategory(month, income: false);
    if (byCat.isEmpty) return const SizedBox.shrink();
    final total = byCat.values.fold(0, (s, v) => s + v);
    final entries = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Расходы по категориям',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final e in entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(model.category(e.key)?.icon ?? Icons.help_outline,
                    color: model.category(e.key)?.color),
                title: Text(model.category(e.key)?.name ?? 'Прочее'),
                subtitle: LinearProgressIndicator(
                    value: (e.value / total).clamp(0.0, 1.0)),
                trailing: Text(
                    '${money(e.value)} · ${(e.value * 100 / total).round()}%'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Разбивка расходов по счетам.
class _AccountBreakdown extends StatelessWidget {
  const _AccountBreakdown({required this.model, required this.month});

  final FinanceModel model;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final byAcc = model.byAccount(month);
    if (byAcc.isEmpty) return const SizedBox.shrink();
    final total = byAcc.values.fold(0, (s, v) => s + v);
    final entries = byAcc.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Расходы по счетам',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final e in entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_balance_wallet),
                title: Text(model.account(e.key)?.name ?? 'Счёт'),
                subtitle: LinearProgressIndicator(
                    value: (e.value / total).clamp(0.0, 1.0)),
                trailing: Text(
                    '${money(e.value)} · ${(e.value * 100 / total).round()}%'),
              ),
          ],
        ),
      ),
    );
  }
}
