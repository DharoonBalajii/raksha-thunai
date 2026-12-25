import 'dart:convert';
import 'dart:io';

import 'package:ai_women_safety/providers/contacts_provider.dart';
import 'package:ai_women_safety/screens/contacts_screen.dart';
import 'package:ai_women_safety/screens/guardian_home_screen.dart';
import 'package:ai_women_safety/services/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the server as one guardian sees it.
class FakeServer {
  bool online = true;
  bool invitesWork = true;
  Duration clock = Duration.zero;
  Duration alertsDelay = Duration.zero;
  int answerWith = 200;
  String inviteStatus = 'PENDING';
  final alerts = <Map<String, Object?>>[];
  final ended = <Map<String, Object?>>[];
  final invites = <Map<String, Object?>>[];
  final responses = <String>[];

  DateTime get now => DateTime.now().add(clock);
  String ago(Duration time) => now.subtract(time).toUtc().toIso8601String();

  void raise(
    String id, {
    Duration started = const Duration(minutes: 2),
    Duration lastContact = Duration.zero,
    Duration? located,
    List<Map<String, Object?>> others = const [],
  }) =>
      alerts.add({
        'incidentId': id,
        'threatType': 'threatened',
        'aiSummary': 'he is following me',
        'latitude': located == null ? null : 12.9,
        'longitude': located == null ? null : 80.2,
        'locationAt': located == null ? null : ago(located),
        'batteryPercent': 40,
        'protectedPhoneNumber': '+91$id',
        'protectedDisplayName': null,
        'createdAt': ago(started),
        'lastContactAt': ago(lastContact),
        'myResponse': null,
        'otherResponses': others,
      });

  Future<http.Response> handle(http.Request request) async {
    if (!online) throw const SocketException('no signal');
    final path = request.url.path;
    http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status);
    if (path == '/incidents/alerts') {
      final reply = json({'now': ago(Duration.zero), 'alerts': alerts, 'ended': ended});
      await Future<void>.delayed(alertsDelay);
      return reply;
    }
    if (path == '/guardian/invites') return invitesWork ? json({'invites': invites}) : json({'error': 'busy'}, 429);
    if (path == '/guardian/relationships') return json({'relationships': <Object>[]});
    if (path == '/guardian/invite') return json({'relationshipId': 'r', 'status': inviteStatus}, 201);
    if (path.endsWith('/response')) {
      if (answerWith != 200) return json({'error': 'This SOS has already ended.'}, answerWith);
      final response = (jsonDecode(request.body) as Map)['response'] as String;
      responses.add(response);
      alerts.singleWhere((a) => a['incidentId'] == path.split('/')[2])['myResponse'] = response;
      return json({'response': response});
    }
    return json({'error': 'not found'}, 404);
  }
}

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    SharedPreferences.setMockInitialValues({});
    ApiSession.update(jwt: 'token', sessionId: 'sess');
  });
  tearDown(ApiSession.clear);

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds * 4; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  void screenTest(String name, Future<void> Function(WidgetTester tester) body, {Widget home = const GuardianHomeScreen()}) {
    testWidgets(name, (tester) => http.runWithClient(() async {
          tester.view.physicalSize = const Size(1080, 3600);
          addTearDown(tester.view.reset);
          await tester.pumpWidget(ChangeNotifierProvider(
            create: (_) => ContactsProvider(),
            child: MaterialApp(home: home),
          ));
          await pass(tester, 1);
          await body(tester);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(minutes: 1));
        }, () => MockClient((request) => server.handle(request))));
  }

  group('when the guardian loses their own connection', () {
    screenTest('an alert on screen is marked as possibly out of date, until it is back', (tester) async {
      server.raise('1');
      await pass(tester, 9);
      expect(find.text('1 person needs help'), findsOneWidget);
      expect(find.textContaining('out of date'), findsNothing);

      server.online = false;
      await pass(tester, 25);
      expect(find.text('1 person needs help'), findsOneWidget);
      expect(find.textContaining('out of date'), findsOneWidget);
      expect(find.textContaining('No contact with their phone'), findsNothing, reason: 'it is this phone that is offline');

      server.online = true;
      await pass(tester, 9);
      expect(find.textContaining('out of date'), findsNothing);
    });

    screenTest('it never says that no one needs help', (tester) async {
      server.invites.add({'relationshipId': 'r', 'label': null, 'protectedPhoneNumber': '+911', 'createdAt': server.ago(Duration.zero)});
      await pass(tester, 9);
      expect(find.text('No one needs help'), findsOneWidget);
      server.online = false;
      await pass(tester, 25);
      expect(find.text('No one needs help'), findsNothing);
      expect(find.text('Not connected'), findsOneWidget);
    });
  });

  screenTest('a problem with invitations does not hold back alerts', (tester) async {
    server.invitesWork = false;
    server.raise('1');
    await pass(tester, 9);
    expect(find.text('1 person needs help'), findsOneWidget);
  });

  screenTest('a slow, old reply does not bring back an SOS that is over', (tester) async {
    server.raise('1');
    server.alertsDelay = const Duration(seconds: 12);
    await pass(tester, 8);
    server.alerts.clear();
    server.alertsDelay = Duration.zero;
    await pass(tester, 9);
    expect(find.text('No one needs help'), findsOneWidget);
    await pass(tester, 5);
    expect(find.text('No one needs help'), findsOneWidget);
  });

  screenTest('says when her phone has gone quiet', (tester) async {
    server.raise('1', lastContact: const Duration(minutes: 10), located: const Duration(minutes: 11));
    await pass(tester, 9);
    expect(find.text('1 person needs help'), findsOneWidget);
    expect(find.textContaining('No contact with their phone since'), findsOneWidget);
  });

  screenTest('an SOS nobody ended, silent for half a day, is not shown as a new emergency', (tester) async {
    server.raise('1', started: const Duration(hours: 30), lastContact: const Duration(hours: 29));
    await pass(tester, 9);
    expect(find.textContaining('needs help'), findsNothing);
    expect(find.text('No one needs help'), findsNothing);
    expect(find.text('Lost contact with 1 person'), findsOneWidget);
    expect(find.text('+911'), findsOneWidget);
  });

  screenTest('times are right even if the clock on this phone is wrong', (tester) async {
    server.clock = const Duration(hours: 1);
    server.raise('1', located: const Duration(minutes: 5), started: const Duration(minutes: 7));
    await pass(tester, 9);
    expect(find.textContaining('5 min ago'), findsOneWidget);
    expect(find.textContaining('7 min ago'), findsOneWidget);
  });

  group('answering', () {
    screenTest('"I\'m on my way" can be said straight away, and taken back', (tester) async {
      server.raise('1');
      await pass(tester, 9);
      await tester.tap(find.text("I'm on my way"));
      await pass(tester, 1);
      expect(find.text('On the way'), findsOneWidget);
      await tester.tap(find.text("I can't come"));
      await pass(tester, 1);
      expect(server.responses, ['ON_THE_WAY', 'SEEN']);
      expect(find.text("I'm on my way"), findsOneWidget);
    });

    screenTest('"They are safe" sets it aside for this guardian only, and can be undone', (tester) async {
      server.raise('1');
      await pass(tester, 9);
      await tester.tap(find.text('They are safe'));
      await pass(tester, 1);
      expect(find.textContaining('stays on'), findsOneWidget);
      await tester.tap(find.text('Yes, they are safe'));
      await pass(tester, 1);
      expect(server.responses, ['SAFE']);
      expect(find.textContaining('needs help'), findsNothing);
      expect(find.textContaining('You said they are safe'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await pass(tester, 1);
      expect(find.text('1 person needs help'), findsOneWidget);
    });

    screenTest('shows what the other guardians have said', (tester) async {
      server.raise('1', others: [
        {'name': 'Amma', 'response': 'ON_THE_WAY', 'respondedAt': server.ago(const Duration(minutes: 1))},
        {'name': null, 'response': 'SAFE', 'respondedAt': server.ago(const Duration(minutes: 1))},
      ]);
      await pass(tester, 9);
      expect(find.text('Amma is on the way'), findsOneWidget);
      expect(find.text('Another guardian says they are safe'), findsOneWidget);
    });

    screenTest('says so if the SOS has just ended, instead of blaming the connection', (tester) async {
      server.raise('1');
      await pass(tester, 9);
      server.answerWith = 409;
      await tester.tap(find.text("I'm on my way"));
      await pass(tester, 1);
      expect(find.text('This SOS has already ended.'), findsOneWidget);
    });
  });

  screenTest('an SOS that ends does not just vanish: it says how it ended', (tester) async {
    server.ended.addAll([
      {'incidentId': 'a', 'status': 'RESOLVED', 'endedAt': server.ago(const Duration(minutes: 3)), 'protectedPhoneNumber': '+911', 'protectedDisplayName': null},
      {'incidentId': 'b', 'status': 'CANCELLED', 'endedAt': server.ago(const Duration(minutes: 3)), 'protectedPhoneNumber': '+912', 'protectedDisplayName': null},
    ]);
    await pass(tester, 9);
    expect(find.text('No one needs help'), findsOneWidget);
    expect(find.textContaining('Said they are safe at'), findsOneWidget);
    expect(find.textContaining('Cancelled the SOS at'), findsOneWidget);
  });

  screenTest('an invitation shows who it is from', (tester) async {
    server.invites.add({'relationshipId': 'r', 'label': 'Mother', 'protectedPhoneNumber': '+911', 'createdAt': server.ago(Duration.zero)});
    await pass(tester, 9);
    expect(find.text('+911'), findsOneWidget);
    expect(find.textContaining('Mother'), findsOneWidget);
  });

  screenTest('inviting someone who is already connected says so', (tester) async {
    server.inviteStatus = 'ACTIVE';
    await tester.tap(find.text('Invite'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '+910000000002');
    await tester.tap(find.text('Send invite'));
    await tester.pumpAndSettle();
    expect(find.textContaining('already your guardian'), findsOneWidget);
  }, home: const ContactsScreen());
}
