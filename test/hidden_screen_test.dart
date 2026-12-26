import 'package:ai_women_safety/models/threat_level.dart';
import 'package:ai_women_safety/models/threat_type.dart';
import 'package:ai_women_safety/providers/emergency_provider.dart';
import 'package:ai_women_safety/screens/hidden_screen_setup_screen.dart';
import 'package:ai_women_safety/services/ai_analysis_service.dart';
import 'package:ai_women_safety/services/secret_word_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_phone.dart';

void main() {
  useFakePhone();

  const none = ThreatLevel.none;
  List<String> timeline(EmergencyProvider sos) => sos.activeIncident!.updates.map((u) => u.text).toList();
  Future<void> twoFingers() => messenger.handlePlatformMessage(
        'raksha_thunai/hidden_mode',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('revealed')),
        (_) {},
      );

  group('the secret word', () {
    test('is found however it was written down', () {
      for (final heard in ['Pineapple!', 'I want a pine apple.', 'அந்த pineapple எங்கே', 'two pineapples', 'pinapple']) {
        expect(SecretWordService.isIn(heard, 'pineapple'), isTrue, reason: heard);
      }
      expect(SecretWordService.isIn('அந்த அன்னாசி எங்கே', 'அன்னாசி'), isTrue);
      expect(SecretWordService.isIn('the blue umbrella is here', 'Blue Umbrella'), isTrue);
    });

    test('is not found in other words', () {
      for (final heard in ['', 'an apple', 'pine tree and apple', 'pencil']) {
        expect(SecretWordService.isIn(heard, 'pineapple'), isFalse, reason: heard);
      }
      expect(SecretWordService.isIn('lemon', 'melon'), isFalse);
      expect(SecretWordService.isIn('anything', ' - '), isFalse);
    });

    test('goes along with each recording', () async {
      String? sent;
      server.elsewhere = (request) {
        sent = request.body;
        return http.Response('{"analyzed":false}', 200);
      };
      clip.writeAsStringSync('sound');
      await http.runWithClient(
        () => AiAnalysisService().assessAmbientAudio(clip, listenFor: 'pineapple'),
        () => MockClient(server.handle),
      );
      expect(sent, allOf(contains('name="listenFor"'), contains('pineapple')));
    });
  });

  group('the black screen', () {
    sosTest('comes and goes with the word, while the SOS goes on', (tester, sos) async {
      secure['sos_word'] = 'pineapple';
      ai.hear(none, 'talk', said: 'where is the pineapple');
      await sos.triggerSilentSOS(ThreatType.following);
      await pass(tester, 9);
      expect(sos.screenHidden, isTrue);
      expect(screen, ['show']);
      expect(sos.hasActiveIncident, isTrue);
      expect(server.only['aiSummary'], contains('look switched off'));
      expect(timeline(sos).join(), isNot(contains('pineapple')));

      await pass(tester, 20);
      ai.hear(none, 'talk', said: 'pineapple');
      await pass(tester, 17);
      expect(sos.screenHidden, isFalse);
      expect(screen, ['show', 'hide']);
      expect(sos.hasActiveIncident, isTrue);
    });

    sosTest('stays when she says the word again just after', (tester, sos) async {
      secure['sos_word'] = 'pineapple';
      for (var i = 0; i < 3; i++) {
        ai.hear(none, 'talk', said: 'pineapple');
      }
      await sos.triggerSilentSOS(ThreatType.following);
      await pass(tester, 26);
      expect(ai.hears, isEmpty);
      expect(screen, ['show']);
    });

    sosTest('tells guardians everything it hears, and never asks or opens anything', (tester, sos) async {
      secure['sos_word'] = 'pineapple';
      await sos.triggerSilentSOS(ThreatType.following);
      await sos.hideScreen();
      ai.hear(ThreatLevel.caution, 'Someone is angry');
      ai.hear(ThreatLevel.danger, 'Told to get in a car');
      await pass(tester, 60);
      expect(sos.screenHidden, isTrue);
      expect(sos.pendingCheckIn, isNull);
      expect(opened, isEmpty);
      expect(timeline(sos).where((t) => t.startsWith('The phone heard')), hasLength(2));
      expect(server.only['aiSummary'], contains('Told to get in a car'));
    });

    sosTest('takes over from a question that is waiting for an answer', (tester, sos) async {
      secure['sos_word'] = 'pineapple';
      ai.hear(ThreatLevel.caution, 'Someone is angry');
      ai.hear(none, 'talk', said: 'pineapple');
      await sos.triggerSilentSOS(ThreatType.following);
      await pass(tester, 10);
      expect(sos.pendingCheckIn, isNotNull);
      await pass(tester, 8);
      expect(sos.screenHidden, isTrue);
      expect(sos.pendingCheckIn, isNull);
      expect(timeline(sos), contains(contains('Someone is angry')));
    });

    sosTest('can be ended by touch, and always ends with the SOS', (tester, sos) async {
      await sos.triggerSilentSOS(ThreatType.following);
      expect(await sos.hideScreen(), isTrue);
      await twoFingers();
      await tester.pump();
      expect(sos.screenHidden, isFalse);
      expect(sos.hasActiveIncident, isTrue);

      await sos.hideScreen();
      await sos.cancelIncident();
      expect(sos.screenHidden, isFalse);
      expect(screen.last, 'hide');
    });

    sosTest('is not claimed when the phone cannot do it', (tester, sos) async {
      canHide = false;
      await sos.triggerSilentSOS(ThreatType.following);
      expect(await sos.hideScreen(), isFalse);
      expect(sos.screenHidden, isFalse);
      expect(timeline(sos).join(), isNot(contains('switched off')));
    });

    sosTest('does nothing without a secret word', (tester, sos) async {
      ai.hear(none, 'talk', said: 'pineapple');
      await sos.triggerSilentSOS(ThreatType.following);
      await pass(tester, 20);
      expect(screen, isEmpty);
    });
  });

  testWidgets('she sets the word once and it is never shown again', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HiddenScreenSetupScreen()));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'cat');
    await tester.tap(find.text('Save word'));
    await tester.pump();
    expect(find.textContaining('at least 5 letters'), findsOneWidget);
    expect(secure, isEmpty);

    await tester.enterText(find.byType(TextField), ' marigold ');
    await tester.tap(find.text('Save word'));
    await tester.pump();
    await tester.pump();
    expect(secure['sos_word'], 'marigold');
    expect(find.textContaining('marigold'), findsNothing);
    expect(find.text('On'), findsOneWidget);
    expect(find.text('Allow'), findsOneWidget);
  });
}
