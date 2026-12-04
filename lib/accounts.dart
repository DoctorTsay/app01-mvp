import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';

/// «Счета»: баланс каждого счёта вычисляется из операций, вручную не вводится.
/// У вклада на плитке — ставка, срок и прогноз дохода к концу срока.
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    final bal = m.balances();

    return Scaffold(
      appBar: AppBar(title: const Text('Счета')),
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
                        Text('Всего', style: Theme.of(context).textTheme.bodySmall),
                        Text(money(m.totalBalance),
                            style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 4),
                        Text('Доступно сейчас: ${money(m.availableBalance)}',
                            style: Theme.of(context).textTheme.bodyMedium),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                for (final a in m.accounts)
                  Card(
                    child: ListTile(
                      leading: Icon(_iconFor(a.type),
                          color: a.isDeposit ? Colors.teal : null),
                      title: Text(a.name),
                      subtitle: a.isDeposit
                          ? Text(_depositSubtitle(a, bal[a.id] ?? 0, m))
                          : null,
                      trailing: Text(
                        money(bal[a.id] ?? 0),
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: (bal[a.id] ?? 0) < 0 ? Colors.red : null),
                      ),
                      onTap: () => _editAccount(context, m, a),
                      onLongPress: () => _deleteAccount(context, m, a),
                    ),
                  ),
                const SizedBox(height: 8),
                Center(
                  child: FilledButton.icon(
                    onPressed: () => _editAccount(context, m, null),
                    icon: const Icon(Icons.add),
                    label: const Text('Новый счёт'),
                  ),
                ),
              ],
            ),
    );
  }

  static IconData _iconFor(String type) {
    switch (type) {
      case accCash:
        return Icons.account_balance_wallet;
      case accDeposit:
        return Icons.savings;
      default:
        return Icons.credit_card;
    }
  }

  static String _depositSubtitle(Account a, int balance, FinanceModel m) {
    final parts = <String>[];
    if (a.ratePct > 0) parts.add('${a.ratePct.toStringAsFixed(1)}% годовых');
    if (a.endDate != null) {
      parts.add('до ${DateFormat('d.MM.y', 'ru').format(a.endDate!)}');
    }
    final est = m.depositEstimate(a, balance);
    if (est > 0) parts.add('+ ${money(est, showSign: true)} к сроку');
    return parts.join(' · ');
  }

  Future<void> _editAccount(
      BuildContext context, FinanceModel m, Account? existing) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => _AccountForm(model: m, existing: existing),
    );
  }

  Future<void> _deleteAccount(
      BuildContext context, FinanceModel m, Account a) async {
    final hasTxs = m.txs
        .any((t) => t.accountId == a.id || t.transferToAccountId == a.id);
    if (hasTxs) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Счёт с операциями удалить нельзя')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Удалить «${a.name}»?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Удалить')),
        ],
      ),
    );
    if (ok == true) await m.deleteAccount(a.id);
  }
}

/// Форма счёта: название, тип (карта/наличные/вклад), для вклада — ставка и срок.
class _AccountForm extends StatefulWidget {
  const _AccountForm({required this.model, required this.existing});

  final FinanceModel model;
  final Account? existing;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  late final TextEditingController _name;
  late final TextEditingController _rate;
  late final TextEditingController _opening;
  late String _type;
  DateTime? _endDate;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _rate = TextEditingController(
        text: e != null && e.ratePct > 0 ? e.ratePct.toStringAsFixed(1) : '');
    _opening = TextEditingController(
        text: e == null ? '' : (e.openingMinor / 100).toStringAsFixed(2));
    _type = e?.type ?? accCard;
    _endDate = e?.endDate;
  }

  @override
  void dispose() {
    _name.dispose();
    _rate.dispose();
    _opening.dispose();
    super.dispose();
  }

  int _parseRubles(String s) {
    final v = double.tryParse(s.trim().replaceAll(',', '.')) ?? 0;
    return (v * 100).round();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final a = Account(
      id: widget.existing?.id ?? 0,
      name: name,
      type: _type,
      ratePct: _type == accDeposit
          ? (double.tryParse(_rate.text.trim().replaceAll(',', '.')) ?? 0)
          : 0,
      endDate: _type == accDeposit ? _endDate : null,
      openingMinor: _parseRubles(_opening.text),
    );
    final m = widget.model;
    if (widget.existing == null) {
      await m.addAccount(a);
    } else {
      await m.updateAccount(a);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.existing == null ? 'Новый счёт' : 'Счёт',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                  labelText: 'Название', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: accCard, label: Text('Карта'), icon: Icon(Icons.credit_card)),
                ButtonSegment(value: accCash, label: Text('Наличные'), icon: Icon(Icons.payments)),
                ButtonSegment(value: accDeposit, label: Text('Вклад'), icon: Icon(Icons.savings)),
              ],
              selected: {_type},
              onSelectionChanged: (s) => setState(() => _type = s.first),
            ),
            if (_type == accDeposit) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _rate,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    decoration: const InputDecoration(
                        labelText: 'Ставка, % годовых', border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _endDate ?? DateTime.now().add(const Duration(days: 365)),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2040),
                      );
                      if (d != null) setState(() => _endDate = d);
                    },
                    child: Text(_endDate == null
                        ? 'Срок'
                        : DateFormat('d.MM.y', 'ru').format(_endDate!)),
                  ),
                ),
              ]),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _opening,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(
                  labelText: 'Начальный баланс, руб.', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _save, child: const Text('Сохранить')),
          ],
        ),
      ),
    );
  }
}
