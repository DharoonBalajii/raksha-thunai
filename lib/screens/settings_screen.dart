import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/user_role.dart';
import '../providers/auth_provider.dart';
import '../providers/emergency_provider.dart';
import '../services/app_settings_service.dart';
import '../services/hidden_screen_service.dart';
import '../services/pin_service.dart';
import '../theme/home_theme.dart';
import '../widgets/pin.dart';
import '../widgets/ui.dart';
import 'hidden_screen_setup_screen.dart';
import 'pin_setup_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _autoTriggerOnLaunch = false;
  bool _loadedAutoTrigger = false;

  /// Null until read.
  bool? _hasPin;

  @override
  void initState() {
    super.initState();
    appSettingsService.getAutoTriggerOnLaunch().then((value) {
      if (!mounted) return;
      setState(() {
        _autoTriggerOnLaunch = value;
        _loadedAutoTrigger = true;
      });
    });
    _readPin();
  }

  Future<void> _readPin() async {
    final hasPin = await pinService.isSet();
    if (mounted) setState(() => _hasPin = hasPin);
  }

  Future<void> _turnOnPin() async {
    await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => const PinSetupScreen()));
    await _readPin();
  }

  Future<void> _turnOffPin() async {
    final hers = await askPin(
      context,
      title: 'Turn off the PIN?',
      message: 'Anyone holding this phone could then end an SOS. If you forgot it, sign out and in again.',
    );
    if (hers) await pinService.clear();
    await _readPin();
  }

  Future<void> _setAutoTrigger(bool value) async {
    setState(() => _autoTriggerOnLaunch = value);
    await appSettingsService.setAutoTriggerOnLaunch(value);
  }

  Future<void> _signOut() async {
    final auth = context.read<AuthProvider>();
    final emergency = context.read<EmergencyProvider>();
    if (_sosIsLive(emergency)) return;
    final confirmed = await confirmAction(
      context,
      title: 'Sign out?',
      message: 'This removes your contacts, SOS history and PIN, and your secret word, from this phone.',
      confirmLabel: 'Sign out',
    );
    if (!confirmed) return;

    // Only possible while signed in. Usually there is nothing left to send.
    final guardiansKnow =
        await emergency.finishClosing().timeout(const Duration(seconds: 8), onTimeout: () => false);
    if (!mounted) return;
    if (!guardiansKnow) {
      final anyway = await confirmAction(
        context,
        title: 'Sign out anyway?',
        message: "Your guardians don't know yet that your SOS ended, because there is no connection.",
        confirmLabel: 'Sign out',
      );
      if (!anyway || !mounted) return;
    }
    // Again: one may have been started while this was waiting.
    if (_sosIsLive(emergency)) return;
    await auth.signOut();
  }

  /// Signing out would stop it reaching her guardians, without a word to them.
  bool _sosIsLive(EmergencyProvider emergency) {
    if (emergency.hasActiveIncident) showMessage(context, 'End the SOS before you sign out.');
    return emergency.hasActiveIncident;
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          InfoRow(
            icon: Icons.person_outline,
            title: user?.phoneNumber ?? 'Unknown',
            detail: user?.role.label,
            trailing: TextButton(onPressed: _signOut, child: const Text('Sign out')),
          ),
          if (user?.role == UserRole.protected)
            InfoRow(
              icon: Icons.lock_outline,
              title: 'PIN to end an SOS',
              detail: _hasPin == true
                  ? 'Also needed to remove a contact or guardian'
                  : 'Without one, anyone holding your phone can end it',
              trailing: switch (_hasPin) {
                null => null,
                true => TextButton(onPressed: _turnOffPin, child: const Text('Turn off')),
                false => TextButton(onPressed: _turnOnPin, child: const Text('Turn on')),
              },
            ),
          if (user?.role == UserRole.protected && HiddenScreenService.isSupported)
            InfoRow(
              icon: Icons.mobile_off_outlined,
              title: 'Black screen and secret word',
              detail: 'Make the phone look switched off during an SOS',
              trailing: const Chevron(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const HiddenScreenSetupScreen()),
              ),
            ),
          if (user?.role == UserRole.protected)
            InfoRow(
              icon: Icons.bolt_outlined,
              title: 'Start SOS when the app opens',
              detail: 'No button press needed. Anyone who opens the app will start an SOS.',
              trailing: Switch(
                value: _autoTriggerOnLaunch,
                activeTrackColor: HomeColors.sosCrimson,
                onChanged: _loadedAutoTrigger ? _setAutoTrigger : null,
              ),
            ),
          const SectionLabel('How SOS works'),
          const InfoRow(
            icon: Icons.call_outlined,
            title: 'It does not contact the police',
            detail: 'Use the Call 112 button for police, fire or ambulance.',
          ),
          const InfoRow(
            icon: Icons.sms_outlined,
            title: 'You send the messages',
            detail: 'Your SMS app opens with your location filled in. Press send yourself.',
          ),
          const InfoRow(
            icon: Icons.mic_none,
            title: 'It listens only during an SOS',
            detail: 'Short recordings go to our server to check for danger, then are deleted from this phone. '
                'You can pause this.',
          ),
        ],
      ),
    );
  }
}
