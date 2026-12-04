import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';


import 'add_operation.dart';
import 'accounts.dart';
import 'data.dart';
import 'history.dart';
import 'home.dart';
import 'models.dart';
import 'profile.dart';
import 'reports.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initializeDateFormatting('ru').then((_) => runApp(const FinanceApp()));
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => FinanceModel()..init(),
      child: const _AppShell(),
    );
  }
}

/// Тонкая точка входа: каркас навигации и тема. Логика — в модулях.
class _AppShell extends StatelessWidget {
  const _AppShell();

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();

    if (m.error != null) {
      return MaterialApp(
        home: Scaffold(body: Center(child: Text('Ошибка базы: ${m.error}'))),
      );
    }

    final themeMode = switch (m.themeName) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

    return MaterialApp(
      title: 'Финансы',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: m.ready ? const RootNav() : const _Loading(),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// Каркас из 5 вкладок на IndexedStack: состояния экранов
/// не теряются при переключении. Профиль — крайняя правая плитка.
class RootNav extends StatefulWidget {
  const RootNav({super.key});

  @override
  State<RootNav> createState() => _RootNavState();
}

class _RootNavState extends State<RootNav> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final m = context.watch<FinanceModel>();
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          HomeScreen(
            onAdd: _openAdd,
            onOpenHistory: () => setState(() => _index = 1),
          ),
          HistoryScreen(onEdit: _editTx, onAdd: _openAdd),
          const AccountsScreen(),
          const ReportsScreen(),
          const ProfileScreen(),
        ],
      ),
      floatingActionButton: _index == 4
          ? null
          : FloatingActionButton(
              onPressed: _openAdd,
              child: const Icon(Icons.add),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Главная'),
          const NavigationDestination(icon: Icon(Icons.history), label: 'История'),
          NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: const Icon(Icons.account_balance_wallet),
              label: m.accounts.isEmpty ? 'Счета' : 'Счета (${m.accounts.length})'),
          const NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights),
              label: 'Отчёты'),
          const NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Профиль'),
        ],
      ),
    );
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const AddOperationScreen()));
  }

  Future<void> _editTx(Tx tx) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AddOperationScreen(existing: tx)));
  }
}
