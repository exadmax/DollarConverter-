import 'package:flutter/material.dart';

import 'screens/appreciation_screen.dart';
import 'screens/alerts_screen.dart';
import 'screens/dividends_screen.dart';
import 'screens/b3_screen.dart';
import 'screens/converter_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/indices_screen.dart';
import 'screens/simulator_screen.dart';
import 'screens/sp500_screen.dart';

void main() {
  runApp(const InvestWatchApp());
}

class InvestWatchApp extends StatelessWidget {
  const InvestWatchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'InvestWatch',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _visited = <int>{0};

  void _select(int index) => setState(() {
    _index = index;
    _visited.add(index);
  });

  static const _titles = [
    'Monitor',
    'Conversor',
    'Simulador',
    'Ações B3',
    'Ações S&P 500',
    'Índices',
    'Valorização',
    'Meus alertas',
    'Proventos',
  ];

  static const _screens = [
    DashboardScreen(),
    ConverterScreen(),
    SimulatorScreen(),
    B3Screen(),
    SP500Screen(),
    IndicesScreen(),
    AppreciationScreen(),
    AlertsScreen(),
    DividendsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 720;

    final destinations = const [
      NavigationDestination(
        icon: Icon(Icons.dashboard_outlined),
        selectedIcon: Icon(Icons.dashboard),
        label: 'Monitor',
      ),
      NavigationDestination(
        icon: Icon(Icons.currency_exchange),
        label: 'Conversor',
      ),
      NavigationDestination(
        icon: Icon(Icons.calculate_outlined),
        selectedIcon: Icon(Icons.calculate),
        label: 'Simulador',
      ),
      NavigationDestination(icon: Icon(Icons.show_chart), label: 'Ações B3'),
      NavigationDestination(icon: Icon(Icons.flag), label: 'S&P 500'),
      NavigationDestination(icon: Icon(Icons.public), label: 'Índices'),
      NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Valorização'),
      NavigationDestination(
        icon: Icon(Icons.notifications_outlined),
        label: 'Alertas',
      ),
      NavigationDestination(
        icon: Icon(Icons.event_note_outlined),
        label: 'Proventos',
      ),
    ];

    final body = IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < _screens.length; i++)
          _visited.contains(i) ? _screens[i] : const SizedBox.shrink(),
      ],
    );

    if (wide) {
      return Scaffold(
        appBar: AppBar(title: Text(_titles[_index])),
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _select,
              labelType: NavigationRailLabelType.all,
              scrollable: true,
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: d.icon,
                    selectedIcon: d.selectedIcon,
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_titles[_index])),
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index <= 2 ? _index : (_index == 7 ? 3 : 4),
        onDestinationSelected: (i) async {
          if (i == 4) {
            final next = await showModalBottomSheet<int>(
              context: context,
              builder: (context) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final index in [3, 4, 5, 6, 8])
                      ListTile(
                        leading: destinations[index].icon,
                        title: Text(_titles[index]),
                        selected: _index == index,
                        onTap: () => Navigator.pop(context, index),
                      ),
                  ],
                ),
              ),
            );
            if (mounted && next != null) _select(next);
          } else {
            _select(i == 3 ? 7 : i);
          }
        },
        destinations: [
          ...destinations.take(3),
          destinations[7],
          const NavigationDestination(icon: Icon(Icons.menu), label: 'Mais'),
        ],
      ),
    );
  }
}
