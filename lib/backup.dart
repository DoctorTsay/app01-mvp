import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'data.dart';

/// Сервис резервных копий: создание, обмен, восстановление,
/// контроль давности последней копии.
///
/// Копия — полный файл базы данных: при восстановлении миграция схемы
/// срабатывает по номеру версии, хранящемуся в самом файле копии.
class BackupService {
  /// Напоминание, если последняя копия старше этого числа дней.
  static const int staleAfterDays = 30;

  static const String metaName = 'backup_meta.txt';
  static const String safetyName = 'finance_safety.db';

  /// Путь к файлу базы — тот же, что строит FinanceModel.init().
  static Future<String> dbFilePath() async =>
      p.join(await getDatabasesPath(), 'finance_mvp.db');

  /// Каталог с копиями: подпапка backups внутри каталога приложения.
  static Future<Directory> backupDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'backups'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Момент последней копии; null — копий ещё не было.
  static Future<DateTime?> lastBackupTime() async {
    final docs = await getApplicationDocumentsDirectory();
    final f = File(p.join(docs.path, metaName));
    if (!await f.exists()) return null;
    final text = (await f.readAsString()).trim();
    if (text.isEmpty) return null;
    return DateTime.tryParse(text);
  }

  static Future<void> _markBackup() async {
    final docs = await getApplicationDocumentsDirectory();
    await File(p.join(docs.path, metaName))
        .writeAsString(DateTime.now().toIso8601String());
  }

  /// Пора ли напомнить: данные есть, а копии нет вовсе
  /// или последняя старше [staleAfterDays] дней.
  static Future<bool> isStale(FinanceModel m) async {
    if (m.txs.isEmpty && m.templates.isEmpty) return false;
    final last = await lastBackupTime();
    if (last == null) return true;
    return DateTime.now().difference(last).inDays >= staleAfterDays;
  }

  /// Создать копию: контрольная точка WAL, затем копирование файла базы.
  /// Возвращает путь к созданному файлу.
  static Future<String> createBackup(FinanceModel m) async {
    final dir = await backupDir();
    final name = 'finance_backup_'
        '${DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now())}.db';
    final dest = p.join(dir.path, name);
    await m.backupTo(dest);
    await _markBackup();
    return dest;
  }

  /// Отправить копию через системное окно «Поделиться».
  static Future<void> shareBackup(String path) async {
    await Share.shareXFiles([XFile(path)],
        text: 'Резервная копия личных финансов');
  }

  /// Список копий в каталоге приложения, новые сверху.
  static Future<List<File>> listBackups() async {
    final dir = await backupDir();
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File &&
          p.basename(entity.path).startsWith('finance_backup_')) {
        files.add(entity);
      }
    }
    files.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    return files;
  }

  /// Восстановить базу из копии [sourcePath].
  /// Текущее состояние перед заменой уходит в предохранительную копию;
  /// при сбое она возвращается на место автоматически.
  static Future<void> restore(FinanceModel m, String sourcePath) async {
    final dbFile = await dbFilePath();
    final dir = await backupDir();
    final safety = p.join(dir.path, safetyName);

    // 1. Предохранительная копия текущего состояния.
    if (await File(dbFile).exists()) {
      await File(dbFile).copy(safety);
    }

    try {
      // 2. Закрыть базу, заменить файл, убрать устаревшие журналы WAL.
      await m.closeDb();
      await File(sourcePath).copy(dbFile);
      for (final suffix in const ['-wal', '-shm']) {
        final f = File(dbFile + suffix);
        if (await f.exists()) await f.delete();
      }
      // 3. Открыть заново: миграция сработает по версии из копии.
      await m.init();
    } catch (e) {
      // Откат: вернуть предохранительную копию.
      if (await File(safety).exists()) {
        try {
          await m.closeDb();
          await File(safety).copy(dbFile);
          await m.init();
        } catch (_) {
          // Не смогли откатиться — пробрасываем исходную ошибку.
        }
      }
      rethrow;
    }
  }
}

/// Раздел «Резервные копии» на экране «Профиль»:
/// создание копии, список копий с обменом и восстановлением.
class BackupSection extends StatefulWidget {
  const BackupSection({super.key, required this.model});
  final FinanceModel model;

  @override
  State<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends State<BackupSection> {
  List<File>? _files;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    BackupService.listBackups().then((v) {
      if (mounted) setState(() => _files = v);
    });
  }

  Future<void> _create() async {
    setState(() => _creating = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final path = await BackupService.createBackup(widget.model);
      messenger.showSnackBar(SnackBar(
          content: Text('Копия создана: ${p.basename(path)}')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text('Не удалось создать копию: $e')));
    } finally {
      if (mounted) {
        setState(() => _creating = false);
        _reload();
      }
    }
  }

  Future<void> _share(String path) async {
    try {
      await BackupService.shareBackup(path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось отправить копию: $e')));
      }
    }
  }

  Future<void> _restore(String path) async {
    final when = p.basename(path).replaceFirst('finance_backup_', '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Восстановить копию?'),
        content: Text('Все текущие данные будут заменены '
            'содержимым копии от $when.\n\n'
            'Перед восстановлением текущее состояние будет '
            'сохранено в предохранительную копию.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Восстановить')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) =>
          const AlertDialog(content: Text('Восстановление...')),
    );
    try {
      await BackupService.restore(widget.model, path);
      navigator.pop();
      messenger.showSnackBar(
          const SnackBar(content: Text('Восстановление завершено')));
    } catch (e) {
      navigator.pop();
      messenger.showSnackBar(SnackBar(
          content: Text('Не удалось восстановить: $e')));
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Резервные копии',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: _creating
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.backup),
              title: const Text('Создать копию'),
              subtitle: const Text(
                  'Полная копия базы: операции, счета, шаблоны, лимиты'),
              onTap: _creating ? null : _create,
            ),
            if (files != null && files.isNotEmpty)
              for (final f in files.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.description_outlined),
                  title: Text(p.basename(f.path)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: 'Поделиться',
                        onPressed: () => _share(f.path),
                        icon: const Icon(Icons.share)),
                    IconButton(
                        tooltip: 'Восстановить',
                        onPressed: () => _restore(f.path),
                        icon: const Icon(Icons.restore)),
                  ]),
                ),
            if (files != null && files.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text('Пока копий нет. Рекомендуем создавать '
                    'не реже раза в месяц.'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Карточка-напоминание на «Главной»: данные есть,
/// а копия не создавалась или старше месяца.
class BackupReminderCard extends StatefulWidget {
  const BackupReminderCard({super.key, required this.model});
  final FinanceModel model;

  @override
  State<BackupReminderCard> createState() => _BackupReminderCardState();
}

class _BackupReminderCardState extends State<BackupReminderCard> {
  bool _stale = false;
  bool _hidden = false;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final stale = await BackupService.isStale(widget.model);
    if (mounted) setState(() => _stale = stale);
  }

  @override
  void didUpdateWidget(covariant BackupReminderCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Данные изменились: если пользователь прятал напоминание,
    // показываем его снова — но только если копия по-прежнему просрочена.
    if (_hidden) {
      _hidden = false;
      _check();
    }
  }

  Future<void> _create() async {
    setState(() => _creating = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await BackupService.createBackup(widget.model);
      if (mounted) setState(() => _hidden = true);
      messenger.showSnackBar(
          const SnackBar(content: Text('Резервная копия создана')));
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Не удалось создать копию: $e')));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden || !_stale) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          const Icon(Icons.shield_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Давно не делали резервную копию',
                style: Theme.of(context).textTheme.bodyMedium),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            onPressed: _creating ? null : _create,
            child: const Text('Создать'),
          ),
        ]),
      ),
    );
  }
}
