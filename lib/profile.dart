import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'data.dart';
import 'models.dart';
import 'backup.dart';

/// «Профиль» (крайняя правая плитка): тема, лимиты по категориям,
/// повторяющиеся платежи.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    return Scaffold(
      appBar: AppBar(title: const Text('Профиль')),
      body: !m.ready
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _ThemeSection(model: m),
                const SizedBox(height: 12),
                _BudgetsSection(model: m),
                const SizedBox(height: 12),
                BackupSection(model: m),
                const SizedBox(height: 12),
                _TemplatesSection(model: m),
              ],
            ),
    );
  }
}

class _ThemeSection extends StatelessWidget {
  const _ThemeSection({required this.model});

  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Тема', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'system', label: Text('Системная')),
                ButtonSegment(value: 'light', label: Text('Светлая')),
                ButtonSegment(value: 'dark', label: Text('Тёмная')),
              ],
              selected: {model.themeName},
              onSelectionChanged: (s) => model.setTheme(s.first),
            ),
          ],
        ),
      ),
    );
  }
}

/// Лимиты по категориям расходов: прогресс трат, правка по тапу.
class _BudgetsSection extends StatelessWidget {
  const _BudgetsSection({required this.model});

  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    final spent = model.byCategory(DateTime.now(), income: false);
    final cats =
        model.categories.where((c) => !c.isIncome).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Лимиты по категориям',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final c in cats)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(c.icon, color: c.color),
                title: Text(c.name),
                subtitle: (model.budgets[c.id] ?? 0) > 0
                    ? LinearProgressIndicator(
                        value: ((spent[c.id] ?? 0) / (model.budgets[c.id]! * 100))
                            .clamp(0.0, 1.0))
                    : const Text('Лимит не задан'),
                trailing: (model.budgets[c.id] ?? 0) > 0
                    ? Text('${money(spent[c.id] ?? 0)} / ${money(model.budgets[c.id]! * 100)}')
                    : const Icon(Icons.chevron_right),
                onTap: () => _editBudget(context, model, c),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _editBudget(
      BuildContext context, FinanceModel m, Category c) async {
    final ctrl = TextEditingController(
        text: (m.budgets[c.id] ?? 0) == 0
            ? ''
            : m.budgets[c.id].toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text('Лимит: ${c.name}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
              labelText: 'Сумма в рублях за месяц, 0 — убрать лимит',
              border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogCtx, false), child: const Text('Отмена')),
          TextButton(onPressed: () => Navigator.pop(dialogCtx, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true) {
      await m.setBudget(c.id, int.tryParse(ctrl.text.trim()) ?? 0);
    }
    ctrl.dispose();
  }
}

/// Шаблоны повторяющихся платежей: список, добавление и редактирование.
class _TemplatesSection extends StatelessWidget {
  const _TemplatesSection({required this.model});

  final FinanceModel model;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Повторяющиеся платежи',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Наступит срок — карточка появится на «Главной».',
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            for (final t in model.templates)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(model.category(t.categoryId)?.icon ?? Icons.help_outline),
                title: Text(t.note.isEmpty
                    ? (model.category(t.categoryId)?.name ?? 'Платёж')
                    : t.note),
                subtitle: Text(
                    '${money(t.amountMinor)} · ${t.dayOfMonth}-го числа · ${model.account(t.accountId)?.name ?? '—'}'),
                trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => model.deleteTemplate(t.id)),
                onTap: () => _editTemplate(context, model, t),
              ),
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: () => _editTemplate(context, model, null),
                icon: const Icon(Icons.add),
                label: const Text('Новый шаблон'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTemplate(
      BuildContext context, FinanceModel m, RepeatTemplate? existing) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => _TemplateForm(model: m, existing: existing),
    );
  }
}

/// Форма шаблона: комментарий, категория, счёт, сумма, день месяца.
class _TemplateForm extends StatefulWidget {
  const _TemplateForm({required this.model, required this.existing});

  final FinanceModel model;
  final RepeatTemplate? existing;

  @override
  State<_TemplateForm> createState() => _TemplateFormState();
}

class _TemplateFormState extends State<_TemplateForm> {
  late final TextEditingController _note;
  late final TextEditingController _amount;
  int? _categoryId;
  int? _accountId;
  late int _day;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _note = TextEditingController(text: e?.note ?? '');
    _amount = TextEditingController(
        text: e == null ? '' : (e.amountMinor / 100).toStringAsFixed(2));
    _categoryId = e?.categoryId;
    _accountId = e?.accountId;
    _day = e?.dayOfMonth ?? 5;
  }

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final minor =
        ((double.tryParse(_amount.text.trim().replaceAll(',', '.')) ?? 0) * 100)
            .round();
    if (minor <= 0 || _categoryId == null || _accountId == null) return;
    final t = RepeatTemplate(
      id: widget.existing?.id ?? 0,
      categoryId: _categoryId!,
      accountId: _accountId!,
      isIncome: widget.existing?.isIncome ?? false,
      amountMinor: minor,
      note: _note.text.trim(),
      dayOfMonth: _day,
      lastMonth: widget.existing?.lastMonth,
    );
    if (widget.existing == null) {
      await widget.model.addTemplate(t);
    } else {
      await widget.model.updateTemplate(t);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.existing == null ? 'Новый шаблон' : 'Шаблон',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                  labelText: 'Название (Аренда, Интернет…)',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final c in m.categories)
                  ChoiceChip(
                    label: Text(c.name),
                    avatar: Icon(c.icon, size: 18, color: c.color),
                    selected: _categoryId == c.id,
                    onSelected: (_) => setState(() => _categoryId = c.id),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(
                  labelText: 'Счёт', border: OutlineInputBorder(), isDense: true),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: _accountId,
                  isDense: true,
                  isExpanded: true,
                  hint: const Text('Выбрать'),
                  items: [
                    for (final a in m.accounts)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => setState(() => _accountId = v),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              decoration: const InputDecoration(
                  labelText: 'Сумма, руб.', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Text('День месяца: $_day', style: Theme.of(context).textTheme.bodyLarge),
            Slider(
              value: _day.toDouble(),
              min: 1,
              max: 28,
              divisions: 27,
              label: _day.toString(),
              onChanged: (v) => setState(() => _day = v.round()),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: _save, child: const Text('Сохранить')),
          ],
        ),
      ),
    );
  }
}
