import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'models/user_role.dart';
import 'providers/auth_provider.dart';
import 'providers/contacts_provider.dart';
import 'providers/emergency_provider.dart';
import 'screens/auth_screen.dart';
import 'screens/emergency_active_screen.dart';
import 'screens/guardian_home_screen.dart';
import 'screens/main_shell_screen.dart';
import 'services/app_settings_service.dart';
import 'services/pin_service.dart';
import 'services/quick_action_service.dart';
import 'services/secret_word_service.dart';
import 'theme/app_theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() {
  runApp(const AiWomenSafetyApp());
}

class AiWomenSafetyApp extends StatefulWidget {
  const AiWomenSafetyApp({super.key});

  @override
  State<AiWomenSafetyApp> createState() => _AiWomenSafetyAppState();
}

class _AiWomenSafetyAppState extends State<AiWomenSafetyApp> {
  final _quickActionService = QuickActionService();
  final _contactsProvider = ContactsProvider();
  late final EmergencyProvider _emergencyProvider;
  late final AuthProvider _authProvider;

  @override
  void initState() {
    super.initState();
    _emergencyProvider = EmergencyProvider();
    _contactsProvider.load();
    _authProvider = AuthProvider(onForget: _forget)
      ..addListener(_onAuthChanged)
      ..restoreSession();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeSos();
      _initQuickActions();
    });
  }

  @override
  void dispose() {
    _authProvider.dispose();
    _contactsProvider.dispose();
    _emergencyProvider.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (_authProvider.isSignedIn) _emergencyProvider.signedIn();
  }

  Future<void> _forget() async {
    await _emergencyProvider.forget();
    await _contactsProvider.clear();
    await appSettingsService.clear();
    await pinService.clear();
    await secretWordService.clear();
  }

  /// The saved session is normally read in milliseconds. If the phone's
  /// secure storage hangs, an SOS doesn't wait for it.
  Future<void> _sessionRead() => _authProvider.ready.timeout(const Duration(seconds: 2), onTimeout: () {});

  /// Shows an SOS that was live when the app was closed, whoever is signed in.
  Future<void> _resumeSos() async {
    await _sessionRead();
    await _emergencyProvider.restore();
    if (_emergencyProvider.hasActiveIncident) _showEmergency();
  }

  Future<void> _initQuickActions() async {
    await _quickActionService.initialize(onSosShortcut: () async {
      // On a cold start this runs before the saved session has been read.
      await _sessionRead();
      if (_authProvider.status == AuthStatus.signedOut) return;
      await _emergencyProvider.restore();
      _showEmergency();
    });
  }

  void _showEmergency() {
    final navigator = navigatorKey.currentState;
    if (navigator != null) openEmergency(navigator);
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _authProvider),
        ChangeNotifierProvider.value(value: _contactsProvider),
        ChangeNotifierProvider.value(value: _emergencyProvider),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        title: 'Raksha Thunai',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const _AuthGate(),
      ),
    );
  }
}

/// Shows the sign-in flow to a signed-out or not-yet-checked person, and
/// the right home surface once a session is confirmed — returning users
/// with a valid stored session skip the auth screen entirely.
class _AuthGate extends StatelessWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    switch (auth.status) {
      case AuthStatus.checking:
        // A few milliseconds of reading local storage; blank, like the
        // launch screen, so there is no flash of something else.
        return const Scaffold();
      case AuthStatus.signedOut:
        return const AuthScreen();
      case AuthStatus.signedIn:
        return auth.user?.role == UserRole.guardian ? const GuardianHomeScreen() : const MainShellScreen();
    }
  }
}
