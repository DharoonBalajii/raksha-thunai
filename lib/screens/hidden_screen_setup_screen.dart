import 'package:flutter/material.dart';

import '../services/hidden_screen_service.dart';
import '../services/secret_word_service.dart';
import '../theme/home_theme.dart';
import '../widgets/pin.dart';
import '../widgets/ui.dart';

/// The secret word, and the two things Android has to allow for it.
class HiddenScreenSetupScreen extends StatefulWidget {
  const HiddenScreenSetupScreen({super.key});

  @override
  State<HiddenScreenSetupScreen> createState() => _HiddenScreenSetupScreenState();
}

class _HiddenScreenSetupScreenState extends State<HiddenScreenSetupScreen> with WidgetsBindingObserver {
  final _service = HiddenScreenService();
  final _word = TextEditingController();
  bool _hasWord = false;
  HiddenScreenAccess? _access;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _word.dispose();
    super.dispose();
  }

  /// Back from Android's settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _read();
  }

  Future<void> _read() async {
    final hasWord = await secretWordService.read() != null;
    final access = await _service.access();
    if (!mounted) return;
    setState(() {
      _hasWord = hasWord;
      _access = access;
    });
  }

  Future<void> _save() async {
    if (SecretWordService.lengthOf(_word.text) < SecretWordService.shortest) {
      setState(() => _error = 'Use a word with at least ${SecretWordService.shortest} letters.');
      return;
    }
    try {
      await secretWordService.set(_word.text);
    } catch (_) {
      if (mounted) setState(() => _error = "This phone couldn't save the word.");
      return;
    }
    _word.clear();
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    showMessage(context, 'Secret word saved');
    await _read();
  }

  Future<void> _remove() async {
    final confirmed = await confirmWithPin(
      context,
      title: 'Remove the secret word?',
      message: 'Saying it will no longer hide or bring back the screen.',
      confirmLabel: 'Remove',
    );
    if (!confirmed) return;
    await secretWordService.clear();
    await _read();
  }

  /// Android shows this only as a switch among many, so she is told first
  /// what it is for.
  Future<void> _allowCover() async {
    final agreed = await confirmAction(
      context,
      title: 'Cover the whole phone?',
      message: 'This needs Android\'s accessibility access. The app uses it only while your screen is hidden '
          'during an SOS: to cover everything in black, ignore the volume buttons and close the power menu. '
          'It cannot read your screen.\n\n'
          'On the next page, open "Raksha black screen" and turn it on.',
      confirmLabel: 'Continue',
    );
    if (agreed) await _service.allowCover();
  }

  Future<void> _try() async {
    final go = await confirmAction(
      context,
      title: 'Try the black screen?',
      message: 'No SOS is started. If Android shows a message about full screen, tap Got it. '
          'To come back, hold two fingers on the screen for 5 seconds.',
      confirmLabel: 'Go black',
    );
    if (go && !await _service.show(practice: true) && mounted) showMessage(context, "This phone couldn't hide the screen.");
  }

  Widget _permission(String title, String detail, bool? allowed, VoidCallback allow) => InfoRow(
        icon: allowed == true ? Icons.check_circle_outline : Icons.radio_button_unchecked,
        iconColor: allowed == true ? HomeColors.statusGreen : HomeColors.textSecondary,
        title: title,
        detail: detail,
        trailing: switch (allowed) {
          null => null,
          true => Text('On', style: HomeText.caption()),
          false => TextButton(onPressed: allow, child: const Text('Allow')),
        },
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: const Text('Black screen')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const Notice(
            'During an SOS, say your secret word and the phone goes black and silent, as if it were off. '
            'It keeps listening and sharing your location. Say the word again to bring it back.',
          ),
          SectionLabel(
            'Secret word',
            trailing: _hasWord ? TextButton(onPressed: _remove, child: const Text('Remove')) : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _word,
                  maxLength: 40,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _save(),
                  style: HomeText.title(),
                  decoration: InputDecoration(
                    labelText: _hasWord ? 'Change your word' : 'For example, pineapple',
                    counterText: '',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: HomeText.body(color: HomeColors.sosCrimson)),
                ],
                const SizedBox(height: 8),
                Text('Pick one nobody around you would say by chance.', style: HomeText.caption()),
                const SizedBox(height: 12),
                FilledButton(onPressed: _save, child: const Text('Save word')),
              ],
            ),
          ),
          const SectionLabel('Allow on this phone'),
          _permission(
            'Cover the whole phone',
            'Without it, leaving the app shows the phone again',
            _access?.cover,
            _allowCover,
          ),
          _permission(
            'Silence calls and vibration',
            'Without it, the phone still vibrates',
            _access?.silence,
            _service.allowSilence,
          ),
          const SectionLabel('Good to know'),
          const InfoRow(
            icon: Icons.visibility_off_outlined,
            title: 'Try it once before you need it',
            detail: 'Android may show a message the first time. After that it stays black.',
          ),
          const InfoRow(
            icon: Icons.touch_app_outlined,
            title: 'If the word is not heard',
            detail: 'Hold two fingers on the black screen for 5 seconds. The word needs internet; this does not.',
          ),
          const InfoRow(
            icon: Icons.schedule,
            title: 'It takes a few seconds',
            detail: 'Up to about 15 after you say the word.',
          ),
          const InfoRow(
            icon: Icons.power_settings_new,
            title: 'It cannot stop a forced restart',
            detail: 'Holding the power button long enough always restarts a phone. Your guardians then see that '
                'it stopped reporting.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(pageMargin, 20, pageMargin, 0),
            child: OutlinedButton(onPressed: _try, child: const Text('Try the black screen')),
          ),
        ],
      ),
    );
  }
}
