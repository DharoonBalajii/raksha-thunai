import 'dart:async';
import 'dart:convert';

import 'package:ai_women_safety/main.dart';
import 'package:ai_women_safety/screens/emergency_active_screen.dart';
import 'package:ai_women_safety/screens/guardian_home_screen.dart';
import 'package:ai_women_safety/screens/main_shell_screen.dart';
import 'package:ai_women_safety/providers/auth_provider.dart';
import 'package:ai_women_safety/theme/app_theme.dart';
import 'package:ai_women_safety/widgets/sos_hold_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('SOS hold button', () {
    late int armed;
    setUp(() => armed = 0);

    Future<TestGesture> press(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: SosHoldButton(onArmed: () => armed++))),
      ));
      final gesture = await tester.startGesture(tester.getCenter(find.byType(SosHoldButton)));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      return gesture;
    }

    testWidgets('fires after 1.5 seconds, once', (tester) async {
      final gesture = await press(tester);
      expect(find.text('Keep holding'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1400));
      expect(armed, 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(armed, 1);
      await tester.pump(const Duration(seconds: 3));
      expect(armed, 1);
      await gesture.up();
    });

    testWidgets('letting go early cancels', (tester) async {
      final gesture = await press(tester);
      await tester.pump(const Duration(milliseconds: 1000));
      await gesture.up();
      await tester.pump(const Duration(seconds: 3));
      expect(armed, 0);
      expect(find.text('Press and hold'), findsOneWidget);
    });

    testWidgets('a shaking finger does not cancel it', (tester) async {
      final gesture = await press(tester);
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(Offset(i.isEven ? 35 : -35, i.isEven ? 25 : -25));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(armed, 1);
      await gesture.up();
    });

    testWidgets('still needs the full hold with animations turned off', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final gesture = await press(tester);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(armed, 0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(armed, 1);
      await gesture.up();
    });
  });

  group('app', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      // A phone that never gets a GPS fix and never answers a prompt.
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (_) => Completer<Object?>().future,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/quick_actions'),
        (_) async => null,
      );
    });

    Future<void> openHome(WidgetTester tester, {Size size = const Size(411, 914)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const AiWomenSafetyApp());
      await tester.pump();
      await tester.pump();
      await tester.scrollUntilVisible(find.text('Skip for demo'), 100, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Skip for demo'));
      await tester.pump();
      await tester.tap(find.text('Skip for demo'));
      await tester.pump();
      expect(find.byType(MainShellScreen), findsOneWidget);
    }

    testWidgets('silent report opens the SOS screen on the next frame without a location', (tester) async {
      await openHome(tester);
      await tester.tap(find.text('Being followed'));
      await tester.pump();
      expect(find.byType(EmergencyActiveScreen), findsOneWidget);
      expect(find.text('SOS is active'), findsOneWidget);
      expect(find.text('Finding your location'), findsOneWidget);
      expect(find.text('Call 112'), findsOneWidget);
    });

    testWidgets('home fits a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openHome(tester, size: const Size(320, 640));
      expect(find.byType(SosHoldButton).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('guardian sees who needs help, and is told when an action fails', (tester) async {
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime.now().toIso8601String();
    final client = MockClient((request) async {
      if (request.method != 'GET') return http.Response('{"error":"down"}', 500);
      if (request.url.path.endsWith('/invites')) return http.Response('{"invites":[]}', 200);
      return http.Response(
        jsonEncode({
          'now': now,
          'ended': <Object>[],
          'alerts': [
            {
              'incidentId': 'i1',
              'threatType': 'following',
              'aiSummary': 'Being followed reported via silent SOS.',
              'latitude': 12.8406,
              'longitude': 80.1534,
              'locationAt': now,
              'batteryPercent': 14,
              'protectedPhoneNumber': '+910000000000',
              'protectedDisplayName': 'Test Person',
              'createdAt': now,
              'lastContactAt': now,
              'myResponse': null,
              'otherResponses': <Object>[],
            },
          ],
        }),
        200,
      );
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => AuthProvider(),
        child: MaterialApp(theme: buildAppTheme(), home: const GuardianHomeScreen()),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('1 person needs help'), findsOneWidget);
      expect(find.text('Test Person'), findsOneWidget);
      expect(find.text('Directions'), findsOneWidget);

      await tester.tap(find.text("I've seen it"));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining("didn't go through"), findsOneWidget);
    }, () => client);
    await tester.pumpWidget(const SizedBox());
  });
}
