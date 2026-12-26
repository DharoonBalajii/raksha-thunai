import 'dart:async';
import 'dart:convert';

import 'package:ai_women_safety/main.dart';
import 'package:ai_women_safety/models/threat_level.dart';
import 'package:ai_women_safety/models/threat_type.dart';
import 'package:ai_women_safety/models/voice_analysis_result.dart';
import 'package:ai_women_safety/providers/contacts_provider.dart';
import 'package:ai_women_safety/providers/emergency_provider.dart';
import 'package:ai_women_safety/screens/emergency_active_screen.dart';
import 'package:ai_women_safety/services/api_client.dart';
import 'package:ai_women_safety/services/incident_sync_service.dart' show IncidentSyncService;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_phone.dart';

void main() {
  useFakePhone();

  group('guardian alert', () {
    sosTest('gets through once signal returns, with the real start time', (tester, sos) async {
      server.online = false;
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 20);
      expect(server.sos, isEmpty);
      expect(sos.guardianReport, GuardianReportState.retrying);

      server.online = true;
      await pass(tester, 16);
      expect(sos.guardianReport, GuardianReportState.sent);
      expect(server.only['id'], sos.activeIncident!.id);
      expect(DateTime.parse(server.only['startedAt'] as String), sos.activeIncident!.startTime.toUtc());
    });

    sosTest('waits longer between tries instead of flooding a struggling server', (tester, sos) async {
      server.refuseWith = 503;
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 60);
      expect(server.requests.length, inInclusiveRange(4, 9));
    });

    sosTest('a fast car does not use up the server limit, or hold up a message', (tester, _) async {
      final sync = IncidentSyncService(onChanged: () {})..begin('car', {'threatType': 'unknown'});
      for (var second = 1; second <= 60; second++) {
        sync.update({'latitude': second});
        await pass(tester, 1);
      }
      expect(server.requests.length, lessThan(40));
      sync.update({'aiSummary': 'help'});
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.only['aiSummary'], 'help');
      expect(server.only['latitude'], 60);
      sync.dispose();
    });

    sosTest('says so, and stops, when the server will never accept it', (tester, sos) async {
      server.refuseWith = 403;
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 60);
      expect(sos.guardianReport, GuardianReportState.failed);
      expect(server.requests.length, 1);
    });

    sosTest('is not left open when the SOS is cancelled while it is still sending', (tester, sos) async {
      server.delay = const Duration(seconds: 3);
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 1);
      unawaited(sos.cancelIncident());
      await pass(tester, 10);
      expect(server.only['status'], 'CANCELLED');
    });

    sosTest('is closed later if there is no signal when she taps "I\'m safe"', (tester, sos) async {
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 1);
      server.online = false;
      unawaited(sos.resolveIncident());
      await pass(tester, 5);
      expect(sos.hasActiveIncident, isFalse);
      expect(server.only['status'], 'ACTIVE');

      server.online = true;
      await pass(tester, 35);
      expect(server.only['status'], 'RESOLVED');
      expect(DateTime.parse(server.only['endedAt'] as String), sos.history.single.endTime!.toUtc());
    });

    sosTest('keeps reporting in when nothing changes, so silence means something', (tester, sos) async {
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 60);
      expect(server.requests.length, inInclusiveRange(4, 7));
      server.online = false;
      await pass(tester, 20);
      expect(sos.guardianReport, GuardianReportState.delayed);
    });

    sosTest('a new position does not wait for the next time it reports in', (tester, _) async {
      final sync = IncidentSyncService(onChanged: () {})..begin('walk', {'threatType': 'unknown'});
      await pass(tester, 6);
      sync.update({'latitude': 12.9});
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.only['latitude'], 12.9);
      sync.dispose();
    });
  });

  group('the SOS screen tells her', () {
    Future<EmergencyProvider> openSos(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 3600);
      addTearDown(tester.view.reset);
      final sos = EmergencyProvider(ai: ai);
      unawaited(sos.triggerVoiceSOS());
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: sos),
          ChangeNotifierProvider(create: (_) => ContactsProvider()),
        ],
        child: const MaterialApp(home: EmergencyActiveScreen()),
      ));
      await pass(tester, 2);
      return sos;
    }

    void screenTest(String name, Future<void> Function(WidgetTester tester) body) =>
        testWidgets(name, (tester) => http.runWithClient(() async {
              final sos = await openSos(tester);
              await body(tester);
              sos.dispose();
              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(minutes: 1));
            }, () => MockClient((request) => server.handle(request))));

    screenTest('what each guardian has answered, within seconds', (tester) async {
      expect(find.textContaining('No reply yet'), findsOneWidget);
      server.guardians = [
        FakeServer.guardian('Amma', 'ON_THE_WAY'),
        FakeServer.guardian(null, 'SEEN'),
        FakeServer.guardian('Priya', 'SAFE'),
      ];
      await pass(tester, 16);
      expect(find.text('Amma is on the way'), findsOneWidget);
      expect(find.text('+910000000002 has seen your SOS'), findsOneWidget);
      expect(find.text('Priya says you are safe'), findsOneWidget);
      expect(find.textContaining('No reply yet'), findsNothing);
      server.online = false;
      await pass(tester, 20);
      expect(find.text('Amma is on the way'), findsOneWidget, reason: 'a weak signal must not take it away');
    });

    screenTest('when no guardian will see it', (tester) async {
      server.guardians = [];
      await pass(tester, 16);
      expect(find.text('No guardians to alert'), findsOneWidget);
      expect(find.textContaining('Alert sent'), findsNothing);
    });
  });

  group('messages to guardians', () {
    sosTest('typed words arrive at once, even while the AI is slow or down', (tester, sos) async {
      ai.reportDelay = const Duration(seconds: 25);
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 1);
      unawaited(sos.sendTextUpdate('he has a knife'));
      await pass(tester, 2);
      expect(server.only['aiSummary'], contains('he has a knife'));
      await pass(tester, 30);
      expect(server.only['aiSummary'], contains('he has a knife'));
      expect(sos.alertService.buildMessage(sos.activeIncident!), contains('he has a knife'));
    });

    sosTest('an unsure AI does not erase a known danger', (tester, sos) async {
      ai.report = const VoiceAnalysisResult(
        transcript: 'please hurry',
        summary: 'Wants help fast.',
        threatType: ThreatType.unknown,
        analyzed: true,
      );
      unawaited(sos.triggerSilentSOS(ThreatType.threatened));
      await pass(tester, 1);
      unawaited(sos.sendTextUpdate('please hurry'));
      await pass(tester, 2);
      expect(server.only['threatType'], 'threatened');
      expect(server.only['aiSummary'], allOf(contains('please hurry'), contains('Wants help fast.')));
    });

    sosTest('danger heard by the phone reaches them before the 30 second question ends', (tester, sos) async {
      ai.hear(ThreatLevel.danger, 'Someone is telling her not to scream.');
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 12);
      expect(sos.pendingCheckIn, isNotNull);
      expect(server.only['aiSummary'], contains('not to scream'));
      await pass(tester, 30);
      expect(server.only['aiSummary'], contains('No answer'));
    });

    sosTest('one SMS screen is opened for every contact, not one after another', (tester, sos) async {
      SharedPreferences.setMockInitialValues({
        'trusted_contacts': jsonEncode([
          {'id': '1', 'name': 'A', 'phone': '00000 00001', 'relationship': 'x'},
          {'id': '2', 'name': 'B', 'phone': '+91-0000000002', 'relationship': 'x'},
        ]),
      });
      ai.hear(ThreatLevel.danger, 'Shouting.');
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 42);
      expect(opened, hasLength(1));
      expect(opened.single, startsWith('sms:0000000001,+910000000002?body=EMERGENCY%20ALERT'));
      expect(sos.activeIncident!.contactsNotified, isTrue);
    });
  });

  sosTest('a voice message is recorded until she lets go', (tester, sos) async {
    ai.report = const VoiceAnalysisResult(transcript: 'he is outside', summary: 'Someone is outside.', analyzed: true);
    unawaited(sos.triggerVoiceSOS());
    await pass(tester, 5);
    expect(recorder, ['start']);
    unawaited(sos.startVoiceRecording());
    await pass(tester, 1);
    expect(recorder, ['start', 'stop', 'start'], reason: 'background listening hands over the microphone');
    await pass(tester, 9);
    expect(recorder, ['start', 'stop', 'start'], reason: 'nothing may stop it while she is speaking');
    unawaited(sos.stopVoiceRecordingAndAnalyze());
    await pass(tester, 1);
    expect(sos.activeIncident!.updates.last.text, 'he is outside');
    expect(server.only['aiSummary'], contains('he is outside'));
    await pass(tester, 2);
    expect(recorder.last, 'start', reason: 'background listening carries on afterwards');
  });

  group('when the app is closed during an SOS', () {
    sosTest('it carries on as the same SOS', (tester, _) async {
      final beforeClosing = EmergencyProvider(ai: ai);
      unawaited(beforeClosing.triggerVoiceSOS());
      await pass(tester, 1);
      final id = beforeClosing.activeIncident!.id;
      beforeClosing.dispose();

      final reopened = EmergencyProvider(ai: ai);
      await reopened.restore();
      await pass(tester, 2);
      expect(reopened.activeIncident?.id, id);
      expect(reopened.guardianReport, GuardianReportState.sent);
      expect(server.sos, hasLength(1));
      unawaited(reopened.resolveIncident());
      await pass(tester, 2);
      expect(server.only['status'], 'RESOLVED');
      reopened.dispose();
    });

    sosTest('one that ended, or is from long ago, stays ended', (tester, sos) async {
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 1);
      unawaited(sos.cancelIncident());
      await pass(tester, 1);
      final again = EmergencyProvider(ai: ai);
      await again.restore();
      expect(again.hasActiveIncident, isFalse);

      SharedPreferences.setMockInitialValues({
        'incident_history': jsonEncode([
          {'id': 'old', 'startTime': DateTime.now().subtract(const Duration(days: 2)).toIso8601String(), 'status': 'active'},
          'damaged',
        ]),
      });
      final later = EmergencyProvider(ai: ai);
      await later.restore();
      expect(later.hasActiveIncident, isFalse);
      expect(later.history, hasLength(1), reason: 'a damaged entry is skipped, not fatal');
      again.dispose();
      later.dispose();
    });
  });

  sosTest('the phone is asked to keep the SOS running in the background, until it ends', (tester, sos) async {
    unawaited(sos.triggerVoiceSOS());
    await pass(tester, 1);
    expect(service, contains('start'));
    expect(service, isNot(contains('stop')));
    unawaited(sos.cancelIncident());
    await pass(tester, 1);
    expect(service.last, 'stop');
  });

  sosTest('swiping the app away stops neither the microphone nor the location', (tester, sos) async {
    // On Android the plugins lose the screen they were attached to: location
    // updates end for good, and asking about the microphone answers no.
    var hasScreen = true;
    mock('com.llfbandit.record/messages', (call) {
      if (call.method == 'start') recorder.add(call.method);
      return switch (call.method) { 'hasPermission' => hasScreen, 'stop' => (clip..writeAsStringSync('sound')).path, _ => null };
    });
    var latitude = 12.84;
    mock('flutter.baseflow.com/geolocator', (call) => switch (call.method) {
          'checkPermission' => 2,
          'isLocationServiceEnabled' => true,
          'getCurrentPosition' => {
              'latitude': latitude,
              'longitude': 80.15,
              'timestamp': DateTime.now().millisecondsSinceEpoch,
            },
          _ => null,
        });
    unawaited(sos.triggerVoiceSOS());
    await pass(tester, 2);
    expect(server.only['latitude'], 12.84);

    hasScreen = false;
    latitude = 12.90;
    recorder.clear();
    await pass(tester, 45);
    expect(server.only['latitude'], 12.90);
    expect(recorder, isNotEmpty);
  });

  sosTest('location that is switched on late is still picked up', (tester, sos) async {
    unawaited(sos.triggerVoiceSOS());
    await pass(tester, 5);
    expect(server.only['latitude'], isNull);
    mock('flutter.baseflow.com/geolocator', (call) => switch (call.method) {
          'checkPermission' => 2,
          'isLocationServiceEnabled' => true,
          'getCurrentPosition' => {'latitude': 12.84, 'longitude': 80.15, 'timestamp': DateTime.now().millisecondsSinceEpoch},
          _ => null,
        });
    await pass(tester, 25);
    expect(server.only['latitude'], 12.84);
  });

  testWidgets('a screen reader can reach the text field and the microphone separately', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    final sos = EmergencyProvider(ai: ai);
    unawaited(sos.triggerVoiceSOS());
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: sos),
        ChangeNotifierProvider(create: (_) => ContactsProvider()),
      ],
      child: const MaterialApp(home: EmergencyActiveScreen()),
    ));
    final field = tester.getSemantics(find.byType(EditableText));
    final microphone = tester.getSemantics(find.byIcon(Icons.mic));
    expect(field.id, isNot(microphone.id));
    expect(microphone.label, 'Hold to speak an update');
    handle.dispose();
    sos.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  group('opening the app', () {
    Future<void> openApp(WidgetTester tester, {String? shortcut, bool signedIn = true}) async {
      ApiSession.clear();
      final stored = signedIn
          ? {
              'auth_session_id': 'sess',
              'auth_jwt': 'token',
              'auth_user': jsonEncode({'id': 'u', 'phoneNumber': '+910000000001', 'role': 'PROTECTED'}),
            }
          : <String, String>{};
      // Real phones take a moment to unlock secure storage.
      mock('plugins.it_nomads.com/flutter_secure_storage', (call) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return call.method == 'read' ? stored[(call.arguments as Map)['key']] : null;
      });
      mock('plugins.flutter.io/quick_actions', (call) => call.method == 'getLaunchAction' ? shortcut : null);
      await tester.pumpWidget(const AiWomenSafetyApp());
      await pass(tester, 3);
    }

    Future<void> closeApp(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    }

    testWidgets('from the SOS shortcut starts an SOS, even from a cold start', (tester) => http.runWithClient(() async {
          await openApp(tester, shortcut: 'sos_trigger');
          expect(find.byType(EmergencyActiveScreen), findsOneWidget);
          await closeApp(tester);
        }, () => MockClient(server.handle)));

    testWidgets('normally does not start one', (tester) => http.runWithClient(() async {
          await openApp(tester);
          expect(find.byType(EmergencyActiveScreen), findsNothing);
          await closeApp(tester);
        }, () => MockClient(server.handle)));

    testWidgets('after an SOS was cut off shows that SOS again', (tester) => http.runWithClient(() async {
          SharedPreferences.setMockInitialValues({
            'incident_history': jsonEncode([
              {'id': 'cut-off', 'startTime': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String(), 'status': 'active'},
            ]),
          });
          await openApp(tester);
          expect(find.byType(EmergencyActiveScreen), findsOneWidget);
          expect(server.only['id'], 'cut-off');
          await closeApp(tester);
        }, () => MockClient(server.handle)));
  });
}
