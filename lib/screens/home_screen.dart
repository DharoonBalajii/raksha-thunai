import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../models/threat_type.dart';
import '../providers/contacts_provider.dart';
import '../providers/emergency_provider.dart';
import '../services/location_service.dart';
import '../services/voice_capture_service.dart';
import '../theme/home_theme.dart';
import '../widgets/sos_hold_button.dart';
import '../widgets/ui.dart';
import 'contacts_screen.dart';
import 'emergency_active_screen.dart';
import 'nearby_help_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sosActive = context.select<EmergencyProvider, bool>((e) => e.hasActiveIncident);

    return Scaffold(
      appBar: AppBar(title: const Text('Raksha Thunai')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                const _Readiness(),
                const SectionLabel('Report silently with one tap'),
                _SilentReports(onSelect: (type) => openEmergency(Navigator.of(context), type: type)),
                const SizedBox(height: 8),
                InfoRow(
                  icon: Icons.near_me_outlined,
                  title: 'Nearby help',
                  detail: 'Police, hospitals and shops',
                  trailing: const Chevron(),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const NearbyHelpScreen()),
                  ),
                ),
              ],
            ),
          ),
          // Outside the scroll area: always on screen, always under the thumb.
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sosActive)
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: HomeColors.sosCrimson,
                      minimumSize: const Size.fromHeight(116),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: () => openEmergency(Navigator.of(context)),
                    child: Text('SOS is active. Open it', style: HomeText.title(color: Colors.white)),
                  )
                else
                  SosHoldButton(onArmed: () => openEmergency(Navigator.of(context))),
                const SizedBox(height: 10),
                const CallEmergencyButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What an SOS will actually be able to do right now. Turning these on here
/// means no permission prompts in the middle of an emergency.
class _Readiness extends StatefulWidget {
  const _Readiness();

  @override
  State<_Readiness> createState() => _ReadinessState();
}

class _ReadinessState extends State<_Readiness> with WidgetsBindingObserver {
  final _location = LocationService();
  final _voice = VoiceCaptureService();

  // Null until checked; nothing is claimed before then.
  bool? _locationOn;
  bool? _micOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voice.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Covers coming back from the phone's settings.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final results = await Future.wait([_location.isActive(), _voice.hasPermission(request: false)]);
    if (!mounted) return;
    setState(() {
      _locationOn = results[0];
      _micOn = results[1];
    });
  }

  Future<void> _turnOnLocation() async {
    if (await _location.ensurePermission()) {
      if (!await _location.isActive()) await Geolocator.openLocationSettings();
    } else {
      _explainBlocked('Location');
    }
    await _check();
  }

  Future<void> _turnOnMic() async {
    if (!await _voice.hasPermission()) _explainBlocked('Microphone');
    await _check();
  }

  void _explainBlocked(String name) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('$name is blocked for this app.'),
        action: SnackBarAction(label: 'Settings', onPressed: Geolocator.openAppSettings),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final contactCount = context.select<ContactsProvider, int>((c) => c.contacts.length);
    final contactsLoaded = context.select<ContactsProvider, bool>((c) => c.isLoaded);

    final known = _locationOn != null && _micOn != null && contactsLoaded;
    final ready = known && _locationOn! && _micOn! && contactCount > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 8),
          child: Text(
            ready || !known ? 'Ready if you need it' : 'Finish setting up SOS',
            style: HomeText.headline(),
          ),
        ),
        _row(
          icon: Icons.location_on_outlined,
          title: 'Location',
          on: _locationOn,
          onTap: _turnOnLocation,
        ),
        _row(
          icon: Icons.mic_none,
          title: 'Microphone',
          on: _micOn,
          onTap: _turnOnMic,
        ),
        _row(
          icon: Icons.group_outlined,
          title: 'Trusted contacts',
          on: contactsLoaded ? contactCount > 0 : null,
          onLabel: '$contactCount',
          offLabel: 'Add',
          tappableWhenOn: true,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ContactsScreen())),
        ),
      ],
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required bool? on,
    required VoidCallback onTap,
    String onLabel = 'On',
    String offLabel = 'Turn on',
    bool tappableWhenOn = false,
  }) {
    return InfoRow(
      icon: icon,
      title: title,
      onTap: on == false || tappableWhenOn ? onTap : null,
      trailing: switch (on) {
        null => null,
        true => Row(
            children: [
              Text(onLabel, style: HomeText.section(color: HomeColors.statusGreen)),
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, size: 20, color: HomeColors.statusGreen),
            ],
          ),
        false => Text(offLabel, style: HomeText.button(color: HomeColors.brandIndigo)),
      },
    );
  }
}

/// Single tap, no hold, no sound: for when holding the SOS button is too
/// slow or too visible.
class _SilentReports extends StatelessWidget {
  final void Function(ThreatType type) onSelect;
  const _SilentReports({required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      child: Column(
        children: [
          Row(children: [_tile(ThreatType.following), const SizedBox(width: 8), _tile(ThreatType.threatened)]),
          const SizedBox(height: 8),
          Row(children: [_tile(ThreatType.medical), const SizedBox(width: 8), _tile(ThreatType.accident)]),
        ],
      ),
    );
  }

  Widget _tile(ThreatType type) {
    return Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: HomeColors.surface,
          foregroundColor: HomeColors.textPrimary,
          minimumSize: const Size.fromHeight(56),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.centerLeft,
        ),
        onPressed: () => onSelect(type),
        child: Row(
          children: [
            Icon(type.icon, size: 20, color: HomeColors.textSecondary),
            const SizedBox(width: 10),
            Expanded(child: Text(type.label, style: HomeText.rowTitle().copyWith(fontSize: 15, height: 1.15))),
          ],
        ),
      ),
    );
  }
}
