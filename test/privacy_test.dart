import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_women_safety/main.dart';
import 'package:ai_women_safety/models/threat_level.dart';
import 'package:ai_women_safety/models/voice_analysis_result.dart';
import 'package:ai_women_safety/providers/contacts_provider.dart';
import 'package:ai_women_safety/providers/emergency_provider.dart';
import 'package:ai_women_safety/screens/contacts_screen.dart';
import 'package:ai_women_safety/screens/emergency_active_screen.dart';
import 'package:ai_women_safety/services/ai_analysis_service.dart';
import 'package:ai_women_safety/services/api_client.dart';
import 'package:ai_women_safety/services/pin_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_phone.dart';

const heard = 'Someone is telling her not to scream.';

void main() {
  useFakePhone();
  tearDown(pinService.clear);

  EmergencyProvider? running;

  void screenTest(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) => http.runWithClient(() async {
            tester.view.physicalSize = const Size(1080, 3600);
            addTearDown(tester.view.reset);
            await body(tester);
            await tester.pumpWidget(const SizedBox());
            running?.dispose();
            running = null;
            await tester.pump(const Duration(minutes: 1));
          }, () => MockClient(server.handle)));

  Future<EmergencyProvider> openSos(WidgetTester tester) async {
    final sos = running = EmergencyProvider(ai: ai);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: sos),
        ChangeNotifierProvider(create: (_) => ContactsProvider()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => openEmergency(Navigator.of(context)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await pass(tester, 2);
    return sos;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await pass(tester, 1);
  }

  Future<void> typePin(WidgetTester tester, String pin) async {
    await tester.enterText(find.widgetWithText(TextField, 'PIN'), pin);
    await pass(tester, 1);
  }

  group('ending an SOS', () {
    screenTest('needs the PIN, if she has set one', (tester) async {
      secure['sos_pin'] = '2580';
      final sos = await openSos(tester);
      await tap(tester, "I'm safe");
      expect(find.text("Yes, I'm safe"), findsNothing);
      await typePin(tester, '1111');
      expect(find.textContaining('Wrong PIN'), findsOneWidget);
      expect(sos.hasActiveIncident, isTrue);
      await typePin(tester, '2580');
      expect(sos.hasActiveIncident, isFalse);
      expect(find.byType(EmergencyActiveScreen), findsNothing);
      await pass(tester, 1);
      expect(server.only['status'], 'RESOLVED');
    });

    screenTest('needs it to cancel too, and going back changes nothing', (tester) async {
      secure['sos_pin'] = '2580';
      final sos = await openSos(tester);
      await tap(tester, 'Cancel SOS');
      await tap(tester, 'Back');
      expect(sos.hasActiveIncident, isTrue);
      await tap(tester, 'Cancel SOS');
      await typePin(tester, '2580');
      expect(sos.hasActiveIncident, isFalse);
    });

    screenTest('is as before without a PIN, or if the phone cannot read it', (tester) async {
      mock('plugins.it_nomads.com/flutter_secure_storage', (_) => throw Exception('locked'));
      final sos = await openSos(tester);
      await tap(tester, "I'm safe");
      await tap(tester, "Yes, I'm safe");
      expect(sos.hasActiveIncident, isFalse);
    });

    screenTest('cannot be done by guessing', (tester) async {
      secure['sos_pin'] = '2580';
      final sos = await openSos(tester);
      await tap(tester, "I'm safe");
      for (final guess in ['0000', '1111', '1234', '4321', '9999']) {
        await typePin(tester, guess);
      }
      await typePin(tester, '2580');
      expect(sos.hasActiveIncident, isTrue);
      expect(find.textContaining('Wait 30 seconds'), findsOneWidget);
      await pass(tester, 30);
      await typePin(tester, '2580');
      expect(sos.hasActiveIncident, isFalse);
    });

    screenTest('with a forgotten PIN takes 10 minutes, and guardians are told first', (tester) async {
      secure['sos_pin'] = '2580';
      final sos = await openSos(tester);
      await tap(tester, "I'm safe");
      await tap(tester, 'Forgot PIN');
      expect(server.only['aiSummary'], isNot(contains('Forgot PIN')), reason: 'she has not agreed yet');
      await tap(tester, 'Start the wait');
      expect(server.only['aiSummary'], contains('Forgot PIN'));

      await pass(tester, 9 * 60);
      await tap(tester, "I'm safe");
      expect(find.widgetWithText(TextField, 'PIN'), findsOneWidget);
      expect(find.text('Forgot PIN'), findsNothing);
      await tap(tester, 'Back');
      expect(sos.hasActiveIncident, isTrue);

      await pass(tester, 60);
      await tap(tester, "I'm safe");
      await tap(tester, "Yes, I'm safe");
      expect(sos.hasActiveIncident, isFalse);
    });
  });

  group('"Are you okay?"', () {
    screenTest('does not show whoever is holding the phone what it heard', (tester) async {
      ai.hear(ThreatLevel.danger, heard);
      await openSos(tester);
      await pass(tester, 10);
      expect(find.text('Are you okay?'), findsOneWidget);
      expect(server.only['aiSummary'], contains(heard), reason: 'guardians do need it');
      expect(find.textContaining('not to scream'), findsNothing);
      await tap(tester, "I'm okay");
      expect(find.text('Are you okay?'), findsNothing);
      expect(find.textContaining('not to scream'), findsNothing);
      expect(server.only['aiSummary'], contains("“I'm okay”"));
    });

    screenTest('is only answered with the PIN, if she has set one', (tester) async {
      secure['sos_pin'] = '2580';
      ai.hear(ThreatLevel.caution, heard);
      final sos = await openSos(tester);
      await pass(tester, 10);
      await tap(tester, "I'm okay");
      await tap(tester, 'Back');
      expect(sos.pendingCheckIn, isNotNull);
      await tap(tester, "I'm okay");
      await typePin(tester, '2580');
      expect(sos.pendingCheckIn, isNull);
      expect(server.only['aiSummary'], allOf(contains(heard), contains("“I'm okay”")));
    });

    screenTest('still counts when the PIN comes after the time ran out', (tester) async {
      secure['sos_pin'] = '2580';
      ai.hear(ThreatLevel.danger, heard);
      await openSos(tester);
      await pass(tester, 10);
      await tap(tester, "I'm okay");
      await pass(tester, 31);
      expect(server.only['aiSummary'], contains('No answer'));
      await typePin(tester, '2580');
      expect(server.only['aiSummary'], contains("“I'm okay”"));
    });
  });

  group('contacts', () {
    late List<String> removed;

    Future<void> openContacts(WidgetTester tester, {int removeStatus = 204}) async {
      removed = [];
      SharedPreferences.setMockInitialValues({
        'trusted_contacts': jsonEncode([
          {'id': '1', 'name': 'Meena', 'phone': '0000000001', 'relationship': 'Friend'},
        ]),
      });
      server.elsewhere = (request) {
        if (request.method == 'DELETE') {
          if (removeStatus < 400) removed.add(request.url.pathSegments.last);
          return http.Response('', removeStatus);
        }
        return http.Response(
          jsonEncode({
            'relationships': [
              for (final (id, label) in [('r1', 'Amma'), ('r2', 'Ravi')])
                if (!removed.contains(id))
                  {'relationshipId': id, 'guardianPhoneNumber': '+91000000000$id', 'status': 'ACTIVE', 'label': label, 'createdAt': '2026-01-01T10:00:00.000Z'},
            ],
          }),
          200,
        );
      };
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => ContactsProvider()..load(),
        child: const MaterialApp(home: ContactsScreen()),
      ));
      await pass(tester, 1);
    }

    screenTest('she can remove a guardian', (tester) async {
      await openContacts(tester);
      await tester.tap(find.byTooltip('Remove Ravi'));
      await pass(tester, 1);
      expect(removed, isEmpty, reason: 'asked first');
      await tap(tester, 'Remove');
      expect(removed, ['r2']);
      expect(find.text('Ravi'), findsNothing);
      expect(find.text('Amma'), findsOneWidget);
    });

    screenTest('a guardian who could not be removed is not shown as gone', (tester) async {
      await openContacts(tester, removeStatus: 503);
      await tester.tap(find.byTooltip('Remove Ravi'));
      await pass(tester, 1);
      await tap(tester, 'Remove');
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.textContaining('still your guardian'), findsOneWidget);
    });

    screenTest('nobody else can remove them, if she has a PIN', (tester) async {
      secure['sos_pin'] = '2580';
      await openContacts(tester);
      for (final name in ['Ravi', 'Meena']) {
        await tester.tap(find.byTooltip('Remove $name'));
        await pass(tester, 1);
        await typePin(tester, '0000');
        await tap(tester, 'Back');
        expect(find.text(name), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Remove Ravi'));
      await pass(tester, 1);
      await typePin(tester, '2580');
      expect(removed, ['r2']);
    });
  });

  group('the account', () {
    const her = {'id': 'her', 'phoneNumber': '+910000000001', 'role': 'PROTECTED'};

    Future<void> openApp(WidgetTester tester, {bool signedIn = true, Map<String, Object> prefs = const {}}) async {
      ApiSession.clear();
      mock('plugins.flutter.io/quick_actions', (_) => null);
      secure.addAll({
        'data_owner': 'her',
        if (signedIn) ...{'auth_session_id': 'sess', 'auth_jwt': 'token', 'auth_user': jsonEncode(her)},
      });
      SharedPreferences.setMockInitialValues({
        'trusted_contacts': jsonEncode([
          {'id': '1', 'name': 'Meena', 'phone': '0000000001', 'relationship': 'Friend'},
        ]),
        'incident_history': jsonEncode([
          {'id': 'old', 'startTime': '2026-01-01T10:00:00.000', 'status': 'resolved', 'threatType': 'following'},
        ]),
        ...prefs,
      });
      await tester.pumpWidget(const AiWomenSafetyApp());
      await pass(tester, 1);
    }

    Future<List<String>> left() async {
      final prefs = await SharedPreferences.getInstance();
      final saved = '${prefs.getString('trusted_contacts')} ${prefs.getString('incident_history')}';
      return [
        if (saved.contains('Meena')) 'contacts',
        if (saved.contains('following')) 'history',
        if (prefs.getBool('auto_trigger_sos_on_launch') ?? false) 'auto start',
        if (secure.containsKey('sos_pin')) 'pin',
        if (secure.containsKey('auth_session_id')) 'session',
      ];
    }

    Future<void> signOut(WidgetTester tester) async {
      await tap(tester, 'Account');
      await tap(tester, 'Sign out');
    }

    Future<void> signInAs(WidgetTester tester, String id) async {
      server.elsewhere = (request) => http.Response(
            jsonEncode({
              'mock': true,
              'sessionId': 'new',
              'jwt': 'new',
              'user': {...her, 'id': id},
            }),
            200,
          );
      await tester.enterText(find.byType(TextField), '+910000000001');
      await tap(tester, 'Send code');
      await tester.enterText(find.byType(TextField), '000000');
      await tap(tester, 'Continue');
    }

    screenTest('tells a tester to use their own code, not one everybody knows', (tester) async {
      await openApp(tester, signedIn: false);
      server.elsewhere = (_) => http.Response(jsonEncode({'mock': false, 'tester': true}), 200);
      await tester.enterText(find.byType(TextField), '+910000000001');
      await tap(tester, 'Send code');
      expect(find.textContaining('Use the code you were given'), findsOneWidget);
      expect(find.textContaining('000000'), findsNothing);
    });

    screenTest('takes everything private with it when she signs out, and says so first', (tester) async {
      secure['sos_pin'] = '2580';
      await openApp(tester);
      await signOut(tester);
      expect(find.textContaining('contacts, SOS history and PIN'), findsOneWidget);
      expect(await left(), ['contacts', 'history', 'pin', 'session']);
      await tap(tester, 'Sign out');
      expect(await left(), isEmpty);

      await tap(tester, 'Skip for demo');
      await tap(tester, 'Contacts');
      expect(find.text('Meena'), findsNothing);
      await tap(tester, 'Activity');
      expect(find.text('Being followed'), findsNothing);
    });

    screenTest('does not leave the next person with an SOS that starts by itself', (tester) async {
      await openApp(tester);
      await (await SharedPreferences.getInstance()).setBool('auto_trigger_sos_on_launch', true);
      await signOut(tester);
      await tap(tester, 'Sign out');
      expect(await left(), isEmpty);
    });

    screenTest('cannot be signed out to silence a live SOS', (tester) async {
      await openApp(tester);
      await tap(tester, 'Being followed');
      await pass(tester, 1);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pop();
      await pass(tester, 1);
      await signOut(tester);
      expect(find.textContaining('End the SOS'), findsOneWidget);
      expect(find.text('Sign out?'), findsNothing);
      expect(await left(), contains('session'));
      await pass(tester, 16);
      expect(server.only['status'], 'ACTIVE');
    });

    const unsent = {
      'incidents_to_close_on_server': '{"sos":{"status":"RESOLVED","endedAt":"2026-01-01T10:00:00.000Z"}}',
    };

    screenTest('first tells guardians about an SOS that has ended', (tester) async {
      server.sos['sos'] = {'status': 'ACTIVE'};
      server.online = false;
      await openApp(tester, prefs: unsent);
      server.online = true;
      await signOut(tester);
      await tap(tester, 'Sign out');
      expect(server.only['status'], 'RESOLVED');
      expect(await left(), isEmpty);
    });

    screenTest('warns her if they cannot be told yet', (tester) async {
      server.sos['sos'] = {'status': 'ACTIVE'};
      server.online = false;
      await openApp(tester, prefs: unsent);
      await signOut(tester);
      await tap(tester, 'Sign out');
      expect(find.textContaining("don't know yet that your SOS ended"), findsOneWidget);
      await tap(tester, 'Back');
      expect(await left(), ['contacts', 'history', 'session']);
    });

    screenTest('keeps her contacts if she only has to sign in again', (tester) async {
      await openApp(tester, signedIn: false);
      await signInAs(tester, 'her');
      expect(await left(), ['contacts', 'history', 'session']);
    });

    screenTest('shows nothing of hers to someone else who signs in', (tester) async {
      await openApp(tester, signedIn: false);
      await signInAs(tester, 'someone else');
      expect(await left(), ['session']);
      await tap(tester, 'Contacts');
      expect(find.text('Meena'), findsNothing);
    });

    screenTest('a PIN is set by typing it twice, and only switched off by knowing it', (tester) async {
      await openApp(tester);
      await tap(tester, 'Account');
      await tap(tester, 'Turn on');
      await tester.enterText(find.widgetWithText(TextField, '4-digit PIN'), '2580');
      await tester.enterText(find.widgetWithText(TextField, 'Repeat it'), '2581');
      await tap(tester, 'Save PIN');
      expect(await left(), isNot(contains('pin')));
      await tester.enterText(find.widgetWithText(TextField, 'Repeat it'), '2580');
      await tap(tester, 'Save PIN');
      expect(secure['sos_pin'], '2580');

      await tap(tester, 'Turn off');
      await typePin(tester, '0000');
      expect(secure['sos_pin'], '2580');
      await typePin(tester, '2580');
      expect(await left(), isNot(contains('pin')));
      expect(find.text('Turn on'), findsOneWidget);
    });
  });

  sosTest('clearing her data never loses an SOS that is live', (tester, sos) async {
    unawaited(sos.triggerVoiceSOS());
    await pass(tester, 1);
    final id = sos.activeIncident!.id;
    await sos.forget();
    expect(sos.activeIncident!.id, id);
    final reopened = EmergencyProvider(ai: ai);
    await reopened.restore();
    expect(reopened.activeIncident?.id, id);
    reopened.dispose();
  });

  group('recordings', () {
    sosTest('are deleted once checked', (tester, sos) async {
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 9);
      expect(recorder.take(2), ['start', 'stop']);
      expect(clip.existsSync(), isFalse);

      ai.report = const VoiceAnalysisResult(transcript: 'help', summary: '', analyzed: true);
      unawaited(sos.startVoiceRecording());
      await pass(tester, 2);
      unawaited(sos.stopVoiceRecordingAndAnalyze());
      await pass(tester, 1);
      expect(sos.activeIncident!.updates.last.text, 'help');
      expect(clip.existsSync(), isFalse);
    });

    sosTest('are deleted when the SOS ends in the middle of one', (tester, sos) async {
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 3);
      unawaited(sos.cancelIncident());
      await pass(tester, 1);
      expect(recorder, ['start', 'stop']);
      expect(clip.existsSync(), isFalse);
    });

    sosTest('left by a crash or an older version go when the app opens', (tester, sos) async {
      final old = File('${Directory.systemTemp.path}/sos_clip_1.m4a')..writeAsStringSync('sound');
      final notOurs = File('${Directory.systemTemp.path}/raksha_other.m4a')..writeAsStringSync('song');
      addTearDown(notOurs.deleteSync);
      await sos.restore();
      expect(old.existsSync(), isFalse);
      expect(notOurs.existsSync(), isTrue);
    });
  });

  group('the AI service', () {
    test('is called as the person who is signed in, also when the sign-in has to be renewed', () async {
      final seen = <String>[];
      server.elsewhere = (request) {
        if (request.url.path == '/auth/refresh') return http.Response('{"jwt":"fresh"}', 200);
        seen.add('${request.url.path} ${request.headers['Authorization'] ?? request.headers['authorization']}');
        if (!seen.last.endsWith('fresh')) return http.Response('{"error":"expired"}', 401);
        return http.Response('{"analyzed":true,"transcript":"help","summary":"s","level":"danger","reason":"r"}', 200);
      };
      clip.writeAsStringSync('sound');
      await http.runWithClient(() async {
        final service = AiAnalysisService();
        expect((await service.analyzeVoiceClip(clip)).transcript, 'help');
        expect((await service.analyzeTextMessage('hello')).analyzed, isTrue);
        expect((await service.assessAmbientAudio(clip)).level, ThreatLevel.danger);
      }, () => MockClient(server.handle));
      expect(seen, ['/ai/voice Bearer token', '/ai/voice Bearer fresh', '/ai/text Bearer fresh', '/ai/ambient Bearer fresh']);
    });

    test('is not sent any recording without a sign-in, and she is told', () async {
      ApiSession.clear();
      var calls = 0;
      server.elsewhere = (_) {
        calls++;
        return http.Response('{}', 401);
      };
      clip.writeAsStringSync('sound');
      await http.runWithClient(() async {
        final result = await AiAnalysisService().assessAmbientAudio(clip);
        expect(result.analyzed, isFalse);
        expect(result.reason, contains('not signed in'));
        expect((await AiAnalysisService().analyzeVoiceClip(clip)).summary, contains('not signed in'));
      }, () => MockClient(server.handle));
      expect(calls, 0);
    });
  });
}
