import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';

/// «История»: поиск, фильтры (тип, месяц, категория, счёт), группировка
/// по дням, редактирование по тапу и удаление по долгому тапу.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.onEdit, this.onAdd});

  final void Function(Tx tx) onEdit;
  final VoidCallback? onAdd;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String _query = '';
  String _type = 'all'; // all | expense | income | transfer
  int? _categoryId;
  int? _accountId;
  DateTime? _month; // выбранный месяц или null — все

  /// Публичный метод обновления: setState защищён — доступен только
  /// внутри State, поэтому дочерний виджет дергает update.
  void update(VoidCallback fn) => setState(fn);

  List<Tx> _filtered(FinanceModel m) {
    final q = _query.trim().toLowerCase();
    return m.txs.where((t) {
      if (_type == 'expense' && (t.isIncome || t.isTransfer)) return false;
      if (_type == 'income' && (!t.isIncome || t.isTransfer)) return false;
      if (_type == 'transfer' && !t.isTransfer) return false;
      if (_categoryId != null && t.categoryId != _categoryId) return false;
      if (_accountId != null &&
          t.accountId != _accountId &&
          t.transferToAccountId != _accountId) return false;
      if (_month != null &&
          (t.date.year != _month!.year || t.date.month != _month!.month)) {
        return false;
      }
      if (q.isNotEmpty) {
        final catName = m.category(t.categoryId ?? 0)?.name.toLowerCase() ?? '';
        if (!t.note.toLowerCase().contains(q) && !catName.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    final items = _filtered(m);

    // Группировка по дням за один проход: пары (заголовок, строки дня).
    final groups = <String, List<Tx>>{};
    final order = <String>[];
    for (final t in items) {
      final key = yyyyMM(t.date) + '|' + t.date.day.toString();
      if (!groups.containsKey(key)) {
        groups[key] = [];
        order.add(key);
      }
      groups[key]!.add(t);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('История')),
      body: !m.ready
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Поиск: комментарий или категория',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                KeyedSubtree(
                  key: ValueKey('f|${_type}|${_categoryId}|${_accountId}|${_month}'),
                  child: _FilterBar(state: this, model: m),
                ),
                Expanded(
                  child: items.isEmpty
                      ? const Center(child: Text('Ничего не найдено'))
                      : ListView.builder(
                          itemCount: order.length * 2,
                          itemBuilder: (context, i) {
                            if (i.isOdd) {
                              final day = groups[order[i ~/ 2]]!;
                              return Column(
                                children: [
                                  for (final t in day)
                                    ListTile(
                                      leading: Icon(t.isTransfer
                                          ? Icons.swap_horiz
                                          : (m.category(t.categoryId ?? 0)?.icon ??
                                              Icons.help_outline)),
                                      title: Text(t.isTransfer
                                          ? 'Перевод: ${m.account(t.accountId)?.name ?? '?'} → ${m.account(t.transferToAccountId ?? 0)?.name ?? '?'}'
                                          : (t.note.isNotEmpty
                                              ? t.note
                                              : (m.category(t.categoryId ?? 0)?.name ?? 'Без категории'))),
                                      subtitle: Text(
                                        t.isTransfer
                                            ? DateFormat('HH:mm', 'ru').format(t.date)
                                            : '${t.note.isEmpty ? '' : '${t.note} · '}${DateFormat('HH:mm', 'ru').format(t.date)}',
                                      ),
                                      trailing: Text(
                                        t.isTransfer
                                            ? money(t.amountMinor)
                                            : (t.isIncome
                                                ? money(t.amountMinor, showSign: true)
                                                : money(-t.amountMinor)),
                                        style: TextStyle(
                                            color: t.isTransfer
                                                ? null
                                                : (t.isIncome ? Colors.green : null)),
                                      ),
                                      onTap: () => widget.onEdit(t),
                                      onLongPress: () async {
                                        final ok = await showDialog<bool>(
                                          context: context,
                                          builder: (c) => AlertDialog(
                                            title: const Text('Удалить операцию?'),
                                            actions: [
                                              TextButton(
                                                  onPressed: () => Navigator.pop(c, false),
                                                  child: const Text('Отмена')),
                                              TextButton(
                                                  onPressed: () => Navigator.pop(c, true),
                                                  child: const Text('Удалить')),
                                            ],
                                          ),
                                        );
                                        if (ok == true) await m.deleteTx(t.id);
                                      },
                                    ),
                                ],
                              );
                            }
                            final key = order[i ~/ 2];
                            final first = groups[key]!.first;
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                              child: Text(
                                dayHeaderLabel(first.date),
                                style: Theme.of(context).textTheme.titleSmall,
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

/// Строка фильтров: тип, месяц, категория, счёт.
class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.state, required this.model});

  final _HistoryScreenState state;
  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    final s = state;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: s._type,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Тип', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'all', child: Text('Все')),
                DropdownMenuItem(value: 'expense', child: Text('Расходы')),
                DropdownMenuItem(value: 'income', child: Text('Доходы')),
                DropdownMenuItem(value: 'transfer', child: Text('Переводы')),
              ],
              onChanged: (v) => s.update(() => s._type = v ?? 'all'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<int?>(
              initialValue: s._categoryId,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Категория', border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: null, child: Text('Все')),
                for (final c in model.categories)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (v) => s.update(() => s._categoryId = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<int?>(
              initialValue: s._accountId,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Счёт', border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: null, child: Text('Все')),
                for (final a in model.accounts)
                  DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => s.update(() => s._accountId = v),
            ),
          ),
          IconButton(
            tooltip: 'Месяц',
            icon: Icon(
                Icons.calendar_month,
                color: s._month == null ? null : Theme.of(context).colorScheme.primary),
            onPressed: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: s._month ?? now,
                firstDate: DateTime(now.year - 5),
                lastDate: DateTime(now.year + 5),
              );
              if (picked != null) {
                s.update(() => s._month = DateTime(picked.year, picked.month));
              }
            },
          ),
          if (s._type != 'all' || s._categoryId != null || s._accountId != null || s._month != null)
            IconButton(
              tooltip: 'Сбросить фильтры',
              icon: const Icon(Icons.filter_alt_off),
              onPressed: () => s.update(() {
                s._type = 'all';
                s._categoryId = null;
                s._accountId = null;
                s._month = null;
              }),
            ),
        ],
      ),
    );
  }
}
