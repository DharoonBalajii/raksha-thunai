import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/emergency_provider.dart';
import '../services/app_settings_service.dart';
import '../theme/home_theme.dart';
import 'contacts_screen.dart';
import 'emergency_active_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';

/// Four-tab shell. A tab is built the first time it is opened, so launch
/// only pays for Home, and is then kept alive so returning is instant.
class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  int _index = 0;
  final _opened = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoTriggerSos());
  }

  /// Runs once, right after this screen first appears — i.e. once per app
  /// launch (or sign-in), not on every tab switch, since [MainShellScreen]
  /// itself isn't recreated after that. Only fires if the toggle in
  /// Account is on and there isn't already a live incident.
  Future<void> _maybeAutoTriggerSos() async {
    final shouldAutoTrigger = await appSettingsService.getAutoTriggerOnLaunch();
    if (!shouldAutoTrigger || !mounted) return;
    final emergency = context.read<EmergencyProvider>();
    await emergency.restore();
    if (!mounted || emergency.hasActiveIncident) return;
    openEmergency(Navigator.of(context));
  }

  static const _screens = [HomeScreen(), HistoryScreen(), ContactsScreen(), SettingsScreen()];

  static const _items = [
    (icon: Icons.home_outlined, activeIcon: Icons.home, label: 'Home'),
    (icon: Icons.history, activeIcon: Icons.history, label: 'Activity'),
    (icon: Icons.group_outlined, activeIcon: Icons.group, label: 'Contacts'),
    (icon: Icons.person_outline, activeIcon: Icons.person, label: 'Account'),
  ];

  void _open(int index) => setState(() {
        _index = index;
        _opened.add(index);
      });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < _screens.length; i++)
              _opened.contains(i) ? _screens[i] : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            color: HomeColors.appBg,
            border: Border(top: BorderSide(color: HomeColors.cardBorder)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                for (var i = 0; i < _items.length; i++)
                  Expanded(
                    child: Semantics(
                      selected: i == _index,
                      button: true,
                      child: InkWell(
                        onTap: () => _open(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                i == _index ? _items[i].activeIcon : _items[i].icon,
                                size: 24,
                                color: i == _index ? HomeColors.brandIndigo : HomeColors.textSecondary,
                              ),
                              const SizedBox(height: 3),
                              Text(_items[i].label, style: HomeText.navLabel(active: i == _index), maxLines: 1),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
