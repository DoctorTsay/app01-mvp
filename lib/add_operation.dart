import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';

/// Ввод операции: Расход / Доход / Перевод. Работает и на редактирование:
/// экран принимает готовую операцию и заполняет все поля.
class AddOperationScreen extends StatefulWidget {
  const AddOperationScreen({super.key, this.existing});

  final Tx? existing;

  @override
  State<AddOperationScreen> createState() => _AddOperationScreenState();
}

class _AddOperationScreenState extends State<AddOperationScreen> {
  late String _mode; // expense | income | transfer
  int? _categoryId;
  int? _accountId;
  int? _toAccountId;
  late DateTime _date;
  late final TextEditingController _amount;
  late final TextEditingController _note;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _mode = e == null
        ? 'expense'
        : (e.isTransfer ? 'transfer' : (e.isIncome ? 'income' : 'expense'));
    _categoryId = e?.categoryId;
    _accountId = e?.accountId;
    _toAccountId = e?.transferToAccountId;
    _date = e?.date ?? DateTime.now();
    _amount = TextEditingController(
        text: e == null ? '' : (e.amountMinor / 100).toStringAsFixed(2));
    _note = TextEditingController(text: e?.note ?? '');
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  int _parseMinor() {
    final v = double.tryParse(_amount.text.trim().replaceAll(',', '.')) ?? 0;
    return (v * 100).round();
  }

  List<Category> _catsOf(FinanceModel m) =>
      m.categories.where((c) => c.isIncome == (_mode == 'income')).toList();

  Future<void> _save() async {
    final m = context.read<FinanceModel>();
    final minor = _parseMinor();
    if (minor <= 0) return;

    if (_mode == 'transfer') {
      final from = _accountId, to = _toAccountId;
      if (from == null || to == null || from == to) return;
      if (_isEdit) {
        await m.updateOperation(Tx(
          id: widget.existing!.id,
          categoryId: null,
          isIncome: false,
          amountMinor: minor,
          note: _note.text.trim(),
          date: _date,
          accountId: from,
          transferToAccountId: to,
        ));
      } else {
        await m.addTransfer(
            fromId: from,
            toId: to,
            amountMinor: minor,
            note: _note.text.trim(),
            date: _date);
      }
    } else {
      final cat = _categoryId ?? _catsOf(m).first.id;
      final acc = _accountId;
      if (acc == null) return;
      if (_isEdit) {
        await m.updateOperation(Tx(
          id: widget.existing!.id,
          categoryId: cat,
          isIncome: _mode == 'income',
          amountMinor: minor,
          note: _note.text.trim(),
          date: _date,
          accountId: acc,
        ));
      } else {
        await m.addOperation(
          isIncome: _mode == 'income',
          categoryId: cat,
          accountId: acc,
          amountMinor: minor,
          note: _note.text.trim(),
          date: _date,
        );
      }
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    final cats = _catsOf(m);
    final accounts = m.accounts;

    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Операция' : 'Новая операция')),
      body: !m.ready
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'expense', label: Text('Расход')),
                      ButtonSegment(value: 'income', label: Text('Доход')),
                      ButtonSegment(value: 'transfer', label: Text('Перевод')),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _isEdit
                        ? null // режим редактируемой операции не меняем
                        : (s) => setState(() {
                              _mode = s.first;
                              _categoryId = null;
                            }),
                  ),
                  const SizedBox(height: 16),
                  if (_mode == 'transfer') ...[
                    _accountPicker(m, accounts, _accountId, 'Со счёта',
                        (v) => setState(() => _accountId = v)),
                    const SizedBox(height: 12),
                    _accountPicker(m, accounts, _toAccountId, 'На счёт',
                        (v) => setState(() => _toAccountId = v)),
                  ] else ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final c in cats)
                          ChoiceChip(
                            label: Text(c.name),
                            avatar: Icon(c.icon,
                                size: 18, color: c.color),
                            selected: _categoryId == c.id,
                            onSelected: (_) =>
                                setState(() => _categoryId = c.id),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _accountPicker(m, accounts, _accountId, 'Счёт',
                        (v) => setState(() => _accountId = v)),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _amount,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    style: Theme.of(context).textTheme.headlineSmall,
                    decoration: const InputDecoration(
                        labelText: 'Сумма, руб.', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                        labelText: 'Комментарий', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.event),
                      title: Text(DateFormat('d MMMM y, HH:mm', 'ru').format(_date)),
                      subtitle: const Text('Дата операции'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _pickDateTime(context),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.check),
                    label: const Text('Сохранить'),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _accountPicker(FinanceModel m, List<Account> accounts, int? selected,
      String label, ValueChanged<int?> onChanged) {
    return InputDecorator(
      decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: selected,
          isDense: true,
          isExpanded: true,
          hint: const Text('Выбрать'),
          items: [
            for (final a in accounts)
              DropdownMenuItem(value: a.id, child: Text(a.name)),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }

  Future<void> _pickDateTime(BuildContext context) async {
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
    );
    if (d == null) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_date),
    );
    if (t == null) return;
    setState(() => _date = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }
}
