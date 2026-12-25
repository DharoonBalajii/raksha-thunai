import 'dart:async';
import 'dart:convert';

import 'package:ai_women_safety/models/emergency_incident.dart';
import 'package:ai_women_safety/models/guardian_alert.dart';
import 'package:ai_women_safety/models/location_point.dart';
import 'package:ai_women_safety/models/safe_place.dart';
import 'package:ai_women_safety/providers/contacts_provider.dart';
import 'package:ai_women_safety/providers/emergency_provider.dart';
import 'package:ai_women_safety/screens/emergency_active_screen.dart';
import 'package:ai_women_safety/screens/nearby_help_screen.dart';
import 'package:ai_women_safety/services/alert_service.dart';
import 'package:ai_women_safety/services/location_service.dart';
import 'package:ai_women_safety/services/opening_hours.dart';
import 'package:ai_women_safety/services/safe_zone_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'support/fake_phone.dart';

const lat = 12.84, lon = 80.15;

/// A place [metres] north of her, the way the map service describes it.
Map<String, Object?> place(String kind, String? name, num metres, {String? hours, bool building = false, String? emergency}) {
  final at = {'lat': lat + metres / 111195, 'lon': lon};
  return {
    'type': building ? 'way' : 'node',
    ...building ? {'center': at} : at,
    'tags': {
      kind == 'supermarket' ? 'shop' : 'amenity': kind,
      'name': ?name,
      'opening_hours': ?hours,
      'emergency': ?emergency,
    },
  };
}

/// The map service: finds what matches the kinds and distances asked for.
class FakeMap {
  List<Map<String, Object?>> places = [];
  bool online = true;

  /// Answers searches close by, but not the wider ones.
  bool wideSearchFails = false;
  String? remark;

  /// How many of the next requests reach a broken server.
  int broken = 0;
  final queries = <String>[];

  http.Response answer(http.Request request) {
    if (!request.url.path.endsWith('/interpreter')) return http.Response('{}', 503);
    final query = request.bodyFields['data']!;
    queries.add(query);
    if (broken > 0) {
      broken--;
      return http.Response('bad gateway', 502);
    }
    if (!online || wideSearchFails && query.contains('around:10000')) return http.Response('busy', 504);
    final asked = RegExp(r'(node|nwr)\["(?:amenity|shop)"="(\w+)"\]\(around:([\d.]+),([\d.]+),([\d.]+)\)')
        .allMatches(query)
        .toList();
    bool matches(Map<String, Object?> place) => asked.any((a) {
          final tags = place['tags'] as Map;
          final at = (place['center'] ?? place) as Map;
          return (tags['amenity'] ?? tags['shop']) == a[2] &&
              (a[1] == 'nwr' || place['type'] == 'node') &&
              ((at['lat'] as double) - double.parse(a[4]!)).abs() * 111195 <= double.parse(a[3]!);
        });
    // Like the real one, cuts the list off in its own order, not by distance.
    final limit = int.tryParse(RegExp(r'out[^;]*?(\d+);').firstMatch(query)?[1] ?? '');
    final found = places.where(matches).toList();
    return http.Response(
      jsonEncode({'elements': limit == null ? found : found.take(limit).toList(), 'remark': ?remark}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

void main() {
  useFakePhone();
  late FakeMap map;
  setUp(() {
    map = FakeMap();
    server.elsewhere = map.answer;
  });

  Future<List<SafePlace>?> search({DateTime? now}) => http.runWithClient(
        () async => (await SafeZoneService().findNearbySafePlaces(latitude: lat, longitude: lon, now: now))?.places,
        () => MockClient(server.handle),
      );

  List<String?> names(List<SafePlace>? places) => [...?places?.map((p) => p.title)];

  group('nearby help', () {
    test('is the nearest, however many there are', () async {
      map.places = [
        for (var i = 0; i < 30; i++) place('hospital', 'Far $i', 1000 + i),
        place('police', 'Close police', 50),
        place('hospital', 'Closest', 12),
      ];
      expect(names(await search()).take(3), ['Closest', 'Close police', 'Far 0']);
    });

    test('includes places drawn as a building', () async {
      map.places = [place('police', 'Periamet', 51, building: true)];
      final found = (await search())!.single;
      expect(found.title, 'Periamet');
      expect(found.distanceMeters, closeTo(51, 1));
    });

    test('looks further for police and a hospital if there are none close by', () async {
      map.places = [place('hospital', 'Chettinad', 1100), place('police', 'Kelambakkam', 7000)];
      expect(names(await search()), ['Chettinad', 'Kelambakkam']);
      expect(map.queries, hasLength(2));
      expect(map.queries.last, isNot(contains('hospital')), reason: 'one was found');
      map.queries.clear();
      map.places.add(place('police', 'Here', 100));
      await search();
      expect(map.queries, hasLength(1), reason: 'no second wait when there is no need');
    });

    test('is not "nothing" when the search failed', () async {
      expect(await search(), isEmpty);
      map.online = false;
      expect(await search(), isNull);
      map.online = true;
      map.remark = 'runtime error: Query timed out in "query" at line 3 after 11 seconds.';
      expect(await search(), isNull);
    });

    test('tries again at once, as one broken server of several is common', () async {
      map.places = [place('police', 'Kelambakkam', 700)];
      map.broken = 1;
      expect(names(await search()), ['Kelambakkam']);
      map.queries.clear();
      map.broken = 5;
      expect(await search(), isNull);
      expect(map.queries, hasLength(2), reason: 'but not over and over');
    });

    test('says what each place is, as the name alone may not', () async {
      map.places = [place('police', 'Chintadripet', 10), place('hospital', null, 20), place('pharmacy', null, 30)];
      final found = (await search())!;
      expect([for (final p in found) (p.title, p.detail)], [
        ('Chintadripet', 'Police station'),
        ('Hospital', null),
        ('Pharmacy', 'May be closed'),
      ]);
    });

    test('leaves out what is closed, and does not call a shop open without knowing', () async {
      map.places = [
        place('pharmacy', 'Day only', 100, hours: 'Mo-Su 09:00-21:00'),
        place('pharmacy', 'All night', 400, hours: '24/7'),
        place('supermarket', 'Unknown', 200),
        place('supermarket', 'Strange', 250, hours: 'ask inside'),
        place('hospital', 'Day clinic', 50, hours: 'Mo-Sa 10:00-13:00'),
        place('hospital', 'With emergency ward', 60, hours: 'Mo-Sa 10:00-13:00', emergency: 'yes'),
        place('police', 'Booth', 70, hours: 'Mo-Fr 10:00-17:00'),
      ];
      final night = (await search(now: DateTime(2026, 12, 25, 23, 30)))!;
      expect({for (final p in night) p.title: p.detail}, {
        'With emergency ward': 'Hospital',
        'Booth': 'Police station, may be closed',
        'Unknown': 'Supermarket, may be closed',
        'Strange': 'Supermarket, may be closed',
        'All night': 'Pharmacy, open now',
      });
      expect(names(await search(now: DateTime(2026, 12, 25, 20, 50))), isNot(contains('Day only')),
          reason: 'it would close before she got there');
      expect(names(await search(now: DateTime(2026, 12, 25, 12))), containsAll(['Day only', 'Day clinic']));
    });

    test('a street full of clinics does not push the police off a short list', () async {
      map.places = [
        for (var i = 0; i < 8; i++) place('hospital', 'Clinic $i', 10 + i),
        place('police', 'Police', 900),
        place('pharmacy', 'Unsure', 100),
        place('pharmacy', 'Open', 300, hours: '24/7'),
      ];
      expect(names(SafePlace.mix((await search())!, 4)), ['Clinic 0', 'Clinic 1', 'Open', 'Police']);
    });

    test('does not send the map service the name of the person who made this app', () async {
      String? agent;
      server.elsewhere = (request) {
        agent = request.headers['User-Agent'];
        return map.answer(request);
      };
      await search();
      expect(agent, isNotNull);
      expect(agent, isNot(contains('dharoon')));
    });
  });

  test('opening hours', () {
    // 2026-12-25 is a Friday.
    DateTime at(int day, int hour, [int minute = 0]) => DateTime(2026, 12, day, hour, minute);
    for (final (hours, time, open) in [
      ('24/7', at(25, 3), true),
      ('Mo-Su 09:00-22:00', at(25, 21, 59), true),
      ('Mo-Su 09:00-22:00', at(25, 22), false),
      ('09:30-21:00', at(25, 9), false),
      ('Mo-Sa 08:00-13:00; Su 08:00-12:00', at(27, 12, 30), false),
      ('Mo-Sa 08:00-13:00; Su 08:00-12:00', at(26, 12, 30), true),
      ('Mo-Fr 09:00-13:00, 14:00-18:00', at(25, 13, 30), false),
      ('Mo-Fr 09:00-13:00,14:00-18:00', at(25, 14, 30), true),
      ('Mo - Fr 9:00 - 17:00', at(25, 10), true),
      ('Fr 18:00-02:00', at(26, 1), true),
      ('Fr 18:00-02:00', at(25, 1), false),
      ('Mo-Su 00:00-24:00', at(25, 0), true),
      ('Mo-Su 09:00-21:00; Fr off', at(25, 12), false),
      ('Sa-Mo 10:00-12:00', at(27, 11), true),
      ('Mo-Su,PH 10:00-12:00', at(25, 11), true),
      ('Mo-Su 10:00-12:00; PH off', at(25, 11), true),
      ('Mo-Su 09:30-09:30', at(25, 12), null),
      ('Mo-Fr 09:00-12:00, Sa 10:00-12:00', at(25, 10), null),
      ('Mo-Su 18:00+', at(25, 20), null),
      ('sunrise-sunset', at(25, 12), null),
      ('Mo-Su 09:00-21:00; Dec 25 off', at(25, 12), null),
      ('9am-9pm', at(25, 12), null),
      ('25:99-30:00', at(25, 12), null),
      ('', at(25, 12), null),
    ]) {
      expect(isOpen(hours, time), open, reason: '"$hours" at $time');
    }
  });

  /// Location that is on, at [latitude]; GPS says nothing if [gps] is false.
  void locationOn({bool gps = true, Duration gpsTakes = Duration.zero, double Function()? latitude, double accuracy = 8}) {
    mock('flutter.baseflow.com/geolocator', (call) => switch (call.method) {
          'checkPermission' => 2,
          'isLocationServiceEnabled' => true,
          'getCurrentPosition' => gps
              ? Future.delayed(
                  gpsTakes,
                  () => {
                    'latitude': latitude?.call() ?? lat,
                    'longitude': lon,
                    'accuracy': accuracy,
                    'timestamp': DateTime.now().millisecondsSinceEpoch,
                  },
                )
              : Completer<Object?>().future,
          _ => null,
        });
  }

  void networkLocation(double latitude, double accuracy) => mock(
        'raksha_thunai/network_location',
        (_) => {'latitude': latitude, 'longitude': lon, 'accuracy': accuracy},
      );

  test('a remembered position from the future is not a recent one', () async {
    Future<LocationPoint?> remembered(Duration age) {
      mock('flutter.baseflow.com/geolocator', (call) => {
            'latitude': lat,
            'longitude': lon,
            'timestamp': DateTime.now().subtract(age).millisecondsSinceEpoch,
          });
      return LocationService().getRecentLocation();
    }

    expect(await remembered(const Duration(seconds: 90)), isNotNull);
    expect(await remembered(const Duration(seconds: -5)), isNotNull);
    expect(await remembered(const Duration(minutes: 3)), isNull);
    expect(await remembered(const Duration(minutes: -20)), isNull, reason: "the phone's clock is behind; it may be old");
  });

  group('on her screen', () {
    void screenTest(String name, Future<void> Function(WidgetTester tester) body) =>
        testWidgets(name, (tester) => http.runWithClient(() async {
              tester.view.physicalSize = const Size(1080, 3600);
              addTearDown(tester.view.reset);
              await body(tester);
              await tester.pumpWidget(const SizedBox());
              await tester.pump(const Duration(minutes: 1));
            }, () => MockClient(server.handle)));

    Future<void> openNearby(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: NearbyHelpScreen()));
      await pass(tester, 1);
    }

    screenTest('a failed search says so, and a real nothing says how far it looked', (tester) async {
      locationOn();
      map.online = false;
      await openNearby(tester);
      expect(find.textContaining("Couldn't search the map"), findsOneWidget);
      expect(find.textContaining('found'), findsNothing);
      map.online = true;
      await tester.tap(find.text('Refresh'));
      await pass(tester, 1);
      expect(find.textContaining('within 10 km'), findsOneWidget);
    });

    Future<EmergencyProvider> openSos(WidgetTester tester) async {
      final sos = EmergencyProvider(ai: ai);
      unawaited(sos.triggerVoiceSOS());
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => sos),
          ChangeNotifierProvider(create: (_) => ContactsProvider()),
        ],
        child: const MaterialApp(home: EmergencyActiveScreen()),
      ));
      await pass(tester, 2);
      return sos;
    }

    screenTest('an SOS keeps trying after a failed search', (tester) async {
      locationOn();
      map.online = false;
      map.places = [place('police', 'Kelambakkam', 700)];
      await openSos(tester);
      expect(find.textContaining("Couldn't search the map"), findsOneWidget);
      map.online = true;
      await pass(tester, 45);
      expect(find.text('Kelambakkam'), findsOneWidget);
      final searches = map.queries.length;
      await pass(tester, 60);
      expect(map.queries.length, searches, reason: 'it has not moved, so there is nothing to ask');
    });

    screenTest('an SOS keeps trying even if no new position arrives', (tester) async {
      locationOn();
      map.online = false;
      map.places = [place('police', 'Kelambakkam', 700)];
      await openSos(tester);
      mock('flutter.baseflow.com/geolocator', (call) => call.method == 'checkPermission' ? 2 : null);
      await pass(tester, 40);
      map.online = true;
      await pass(tester, 40);
      expect(find.text('Kelambakkam'), findsOneWidget);
    });

    screenTest('an SOS keeps looking for the police if only the wider search failed', (tester) async {
      locationOn();
      map.wideSearchFails = true;
      map.places = [place('hospital', 'Chettinad', 1100), place('police', 'Kelambakkam', 7000)];
      await openSos(tester);
      expect(find.text('Chettinad'), findsOneWidget);
      expect(find.textContaining('No police station found nearby yet'), findsOneWidget);
      map.wideSearchFails = false;
      await pass(tester, 45);
      expect(find.text('Kelambakkam'), findsOneWidget);
      expect(find.textContaining('No police station'), findsNothing);
    });

    screenTest('an SOS looks again once she has been taken somewhere else', (tester) async {
      var here = lat;
      locationOn(latitude: () => here);
      map.places = [place('police', 'First', 300), place('police', 'Second', 20300)];
      await openSos(tester);
      expect(find.text('First'), findsOneWidget);
      here = lat + 20000 / 111195;
      await pass(tester, 45);
      expect(find.text('Second'), findsOneWidget);
      expect(find.text('300m'), findsOneWidget);
      expect(find.text('First'), findsNothing);
    });

    screenTest('distances follow her without asking the map again', (tester) async {
      var here = lat;
      locationOn(latitude: () => here);
      map.places = [place('police', 'Kelambakkam', 300), place('hospital', 'Chettinad', 100)];
      await openSos(tester);
      expect(find.text('300m'), findsOneWidget);
      final searches = map.queries.length;
      here = lat + 200 / 111195;
      await pass(tester, 45);
      expect(find.text('100m'), findsNWidgets(2));
      expect(map.queries.length, searches);
    });

    screenTest('an SOS shows nearby help when the location only arrives later', (tester) async {
      map.places = [place('police', 'Kelambakkam', 700)];
      await openSos(tester);
      expect(find.text('This needs your location.'), findsOneWidget);
      locationOn();
      await pass(tester, 25);
      expect(find.text('Kelambakkam'), findsOneWidget);
    });

    screenTest('a rough position is not shown as an exact one, to her or to guardians', (tester) async {
      locationOn(accuracy: 1480);
      await openSos(tester);
      expect(find.textContaining('within about 1.5 km'), findsOneWidget);
      await pass(tester, 3);
      expect(server.only['locationAccuracy'], 1480);
    });
  });

  group('the message to contacts', () {
    final incident = EmergencyIncident(id: 'i', startTime: DateTime(2026, 12, 25, 18, 30, 12));
    String message() => AlertService().buildMessage(incident);

    test('says when she was there, and never calls a fixed link live', () {
      expect(message(), contains('My location is not known yet'));
      incident.locationTrail.add(LocationPoint(latitude: lat, longitude: lon, accuracy: 9, timestamp: DateTime(2026, 12, 25, 18, 35)));
      expect(message(), contains('My location at 6:35 PM: https://'));
      expect(message().toLowerCase(), isNot(contains('live')));
      expect(message(), contains('Started at 6:30 PM'));
    });

    test('says so when the position is rough', () {
      incident.locationTrail.add(LocationPoint(latitude: lat, longitude: lon, accuracy: 640, timestamp: DateTime(2026, 12, 25, 18, 36)));
      expect(message(), contains('My location at 6:36 PM, within about 600 m: https://'));
    });

    test('has no character that would split it into many small texts', () {
      expect(message().codeUnits.every((c) => c < 128), isTrue);
    });
  });

  test("a guardian's alert carries how exact the position is", () {
    final now = DateTime.now();
    GuardianAlert alert(Object? accuracy) => GuardianAlert.fromJson({
          'incidentId': 'i',
          'latitude': lat,
          'longitude': lon,
          'locationAt': now.toIso8601String(),
          'locationAccuracy': accuracy,
          'protectedPhoneNumber': '+91',
          'createdAt': now.toIso8601String(),
          'lastContactAt': now.toIso8601String(),
          'otherResponses': <Object>[],
        }, now: now);
    expect(roughly(alert(2100).locationAccuracy), 'within about 2.1 km');
    expect(roughly(alert(20).locationAccuracy), isNull);
    expect(roughly(alert(null).locationAccuracy), isNull);
  });

  group('on Android 11 and older', () {
    sosTest('an SOS indoors has a position from the network within seconds', (tester, sos) async {
      locationOn(gps: false);
      networkLocation(12.85, 700);
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 8);
      expect(server.only['latitude'], 12.85);
      expect(server.only['locationAccuracy'], 700);
    });

    sosTest('GPS is still used when it works, even if it takes a moment longer', (tester, sos) async {
      locationOn(gpsTakes: const Duration(seconds: 2));
      networkLocation(12.85, 700);
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 8);
      expect(server.only['latitude'], lat);
    });

    sosTest('a rough position does not replace a good one from moments ago', (tester, sos) async {
      locationOn();
      networkLocation(12.95, 900);
      unawaited(sos.triggerVoiceSOS());
      await pass(tester, 5);
      locationOn(gps: false);
      await pass(tester, 30);
      expect(server.only['latitude'], lat);
    });

    test('but it does once she could have gone further than it is out', () {
      LocationPoint point(double accuracy, int second) =>
          LocationPoint(latitude: 0, longitude: 0, accuracy: accuracy, timestamp: DateTime(2026, 1, 1, 0, 0, second));
      expect(point(300, 10).isBetterThan(point(10, 0)), isFalse);
      expect(point(300, 30).isBetterThan(point(10, 0)), isTrue);
      expect(point(40, 1).isBetterThan(point(5, 0)), isTrue, reason: 'both are good');
      expect(point(2000, 1).isBetterThan(point(2000, 0)), isTrue, reason: 'no better one to keep');
    });
  });
}
