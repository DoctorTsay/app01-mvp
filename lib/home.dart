import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';
import 'backup.dart';

/// «Главная»: балансы, предстоящие платежи, итоги месяца, последние операции.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onAdd, required this.onOpenHistory});

  final VoidCallback onAdd;
  final VoidCallback onOpenHistory;

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    final now = DateTime.now();
    final totals = m.monthTotals(now);
    final bal = m.balances();

    // Шаблоны, чей срок наступил: кандидат на подтверждение.
    final due = m.templates.where((t) => t.isDueNow(now)).toList();
    // Приближающиеся в течение 7 дней — без кнопки, просто предупреждение.
    final soon = m.templates.where((t) => t.isUpcoming(now)).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Финансы'),
            Text(monthTitle(now),
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        actions: [
          IconButton(onPressed: onAdd, icon: const Icon(Icons.add_circle)),
        ],
      ),
      body: !m.ready
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _BalanceCard(total: m.totalBalance, available: m.availableBalance),
                BackupReminderCard(model: m),
                if (due.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final t in due)
                    _DueCard(
                        template: t,
                        onConfirm: () async {
                          await m.confirmTemplate(t);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(
                                  'Записано: ${(t.note.isEmpty ? m.category(t.categoryId)?.name : t.note)}'),
                            ));
                          }
                        }),
                ],
                if (soon.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final t in soon) _SoonCard(template: t, model: m),
                ],
                const SizedBox(height: 12),
                _MonthCard(
                    income: totals['income'] ?? 0, expense: totals['expense'] ?? 0),
                const SizedBox(height: 12),
                _LimitsPreview(model: m),
                const SizedBox(height: 12),
                _RecentTxList(model: m, txs: m.txs.take(5).toList(), bal: bal),
                TextButton.icon(
                  onPressed: onOpenHistory,
                  icon: const Icon(Icons.history),
                  label: const Text('Вся история'),
                ),
              ],
            ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.total, required this.available});

  final int total;
  final int available;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Всего', style: theme.textTheme.bodySmall),
            Text(money(total), style: theme.textTheme.headlineMedium),
            const SizedBox(height: 4),
            Text('Доступно сейчас: ${money(available)}',
                style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _DueCard extends StatelessWidget {
  const _DueCard({required this.template, required this.onConfirm});

  final RepeatTemplate template;
  final Future<void> Function() onConfirm;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: tinted(0xFFFFA726, 0.12),
      child: ListTile(
        leading: const Icon(Icons.event_repeat, size: 32),
        title: Text('Наступил срок: ${template.note.isEmpty ? 'платёж' : template.note}'),
        subtitle: Text(money(template.amountMinor)),
        trailing: FilledButton(
          onPressed: onConfirm,
          child: const Text('Записать'),
        ),
      ),
    );
  }
}

class _SoonCard extends StatelessWidget {
  const _SoonCard({required this.template, required this.model});

  final RepeatTemplate template;
  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    final days = template.dayOfMonth - DateTime.now().day;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.schedule),
        title: Text(template.note.isEmpty ? 'Предстоящий платёж' : template.note),
        subtitle: Text('Через $days дн. — ${money(template.amountMinor)}'),
      ),
    );
  }
}

class _MonthCard extends StatelessWidget {
  const _MonthCard({required this.income, required this.expense});

  final int income;
  final int expense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Доходы за месяц', style: theme.textTheme.bodySmall),
              Text(money(income, showSign: true),
                  style: TextStyle(color: Colors.green.shade700, fontWeight: FontWeight.w600)),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('Расходы за месяц', style: theme.textTheme.bodySmall),
              Text(money(expense),
                  style: TextStyle(color: Colors.red.shade700, fontWeight: FontWeight.w600)),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Лимиты: показываем только категории, где потрачено 80% лимита и больше.
class _LimitsPreview extends StatelessWidget {
  const _LimitsPreview({required this.model});

  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    final spent = model.byCategory(DateTime.now(), income: false);
    final hot = <Category, List<int>>{};
    for (final e in spent.entries) {
      final limit = model.budgets[e.key];
      if (limit == null || limit <= 0) continue;
      final cat = model.category(e.key);
      if (cat == null) continue;
      if (e.value >= limit * 80 ~/ 100) {
        hot[cat] = [e.value, limit];
      }
    }
    if (hot.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Лимиты: близко к границе',
              style: TextStyle(fontWeight: FontWeight.w600)),
          for (final e in hot.entries)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(e.key.icon, color: e.key.color),
              title: Text(e.key.name),
              subtitle: LinearProgressIndicator(
                  value: (e.value[0] / e.value[1]).clamp(0.0, 1.0)),
              trailing: Text('${money(e.value[0])} из ${money(e.value[1] * 100)}'),
            ),
        ]),
      ),
    );
  }
}

class _RecentTxList extends StatelessWidget {
  const _RecentTxList({required this.model, required this.txs, required this.bal});

  final FinanceModel model;
  final List<Tx> txs;
  final Map<int, int> bal;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(children: [
        for (final t in txs)
          ListTile(
            leading: Icon(t.isTransfer
                ? Icons.swap_horiz
                : (model.category(t.categoryId ?? 0)?.icon ?? Icons.help_outline)),
            title: Text(t.isTransfer
                ? 'Перевод'
                : (model.category(t.categoryId ?? 0)?.name ?? 'Без категории')),
            subtitle: Text(DateFormat('d.MM', 'ru').format(t.date)),
            trailing: Text(
              t.isTransfer
                  ? money(t.amountMinor)
                  : (t.isIncome ? money(t.amountMinor, showSign: true) : money(-t.amountMinor)),
              style: TextStyle(color: t.isTransfer ? null : (t.isIncome ? Colors.green : null)),
            ),
          ),
      ]),
    );
  }
}
