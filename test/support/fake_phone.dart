import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_women_safety/models/ambient_threat_assessment.dart';
import 'package:ai_women_safety/models/threat_level.dart';
import 'package:ai_women_safety/models/voice_analysis_result.dart';
import 'package:ai_women_safety/providers/emergency_provider.dart';
import 'package:ai_women_safety/services/ai_analysis_service.dart';
import 'package:ai_women_safety/services/api_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the server: remembers each SOS the way the real one does.
class FakeServer {
  bool online = true;
  Duration delay = Duration.zero;
  int? refuseWith;
  List<Map<String, Object?>> guardians = [guardian('Amma')];

  /// Everything that isn't about an SOS.
  http.Response Function(http.Request request) elsewhere = (_) => http.Response('{}', 503);
  final sos = <String, Map<String, dynamic>>{};
  final requests = <String>[];

  static Map<String, Object?> guardian(String? name, [String? response]) => {
        'name': name,
        'phoneNumber': '+910000000002',
        'response': response,
        'respondedAt': response == null ? null : DateTime.now().toUtc().toIso8601String(),
      };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (!path.startsWith('/incidents')) return elsewhere(request);
    requests.add('${request.method} $path');
    if (!online) throw const SocketException('no signal');
    await Future<void>.delayed(delay);
    if (refuseWith != null) return http.Response('{"error":"no"}', refuseWith!);
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method == 'POST') {
      final id = body['id'] as String;
      (sos[id] ??= {'status': 'ACTIVE'}).addAll(body);
      return http.Response(jsonEncode({'incidentId': id, 'status': 'ACTIVE', 'guardians': guardians}), 201);
    }
    final id = path.split('/')[2];
    if (!sos.containsKey(id)) return http.Response('{"error":"Incident not found"}', 404);
    sos[id]!.addAll(body);
    return http.Response(jsonEncode({'incidentId': id, if (!path.endsWith('/status')) 'guardians': guardians}), 200);
  }

  Map<String, dynamic> get only => sos.values.single;
}

class FakeAi extends AiAnalysisService {
  VoiceAnalysisResult report = const VoiceAnalysisResult(transcript: '', summary: 'down', analyzed: false);
  Duration reportDelay = Duration.zero;
  final hears = <AmbientThreatAssessment>[];

  @override
  Future<VoiceAnalysisResult> analyzeTextMessage(String message) =>
      Future.delayed(reportDelay, () => report);

  @override
  Future<VoiceAnalysisResult> analyzeVoiceClip(File? audioFile) => Future.delayed(
        reportDelay,
        () => audioFile == null
            ? const VoiceAnalysisResult(transcript: '', summary: 'No audio was captured.', analyzed: false)
            : report,
      );

  @override
  Future<AmbientThreatAssessment> assessAmbientAudio(File? audioFile, {String? listenFor}) async => hears.isEmpty
      ? AmbientThreatAssessment(reason: '', timestamp: DateTime.now(), analyzed: false)
      : hears.removeAt(0);

  void hear(ThreatLevel level, String reason, {String said = ''}) => hears.add(
        AmbientThreatAssessment(
          reason: reason,
          level: level,
          transcript: said,
          timestamp: DateTime.now(),
          analyzed: true,
        ),
      );
}

final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
late FakeServer server;
late FakeAi ai;
late List<String> recorder;
late List<String> opened;
late List<String> service;

/// What was asked of the black screen, and whether this phone can do it.
late List<String> screen;
late bool canHide;

/// The phone's encrypted storage.
late Map<String, String> secure;
final clip = File('${Directory.systemTemp.path}/raksha_test_clip.m4a');

void mock(String channel, FutureOr<Object?> Function(MethodCall) handler) =>
    messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async => handler(call));

/// A phone with every permission given and no GPS signal. Call first in main().
void useFakePhone() {
  setUp(() {
    server = FakeServer();
    ai = FakeAi();
    recorder = [];
    opened = [];
    service = [];
    screen = [];
    canHide = true;
    secure = {};
    SharedPreferences.setMockInitialValues({});
    ApiSession.update(jwt: 'token', sessionId: 'sess');
    mock('flutter.baseflow.com/geolocator', (call) => switch (call.method) {
          'checkPermission' => 2,
          'isLocationServiceEnabled' => false,
          _ => null,
        });
    mock('flutter.baseflow.com/geolocator_updates', (_) => null);
    mock('plugins.it_nomads.com/flutter_secure_storage', (call) {
      final arguments = call.arguments as Map;
      final key = arguments['key'] as String?;
      return switch (call.method) {
        'read' => secure[key],
        'write' => secure[key!] = arguments['value'] as String,
        'delete' => secure.remove(key),
        _ => null,
      };
    });
    mock('dev.fluttercommunity.plus/battery', (_) => 80);
    mock('plugins.flutter.io/path_provider', (_) => Directory.systemTemp.path);
    mock('com.llfbandit.record/messages', (call) {
      if (call.method == 'start' || call.method == 'stop') recorder.add(call.method);
      return switch (call.method) { 'hasPermission' => true, 'stop' => (clip..writeAsStringSync('sound')).path, _ => null };
    });
    mock('raksha_thunai/sos_service', (call) {
      service.add(call.method);
      return true;
    });
    mock('raksha_thunai/hidden_mode', (call) {
      screen.add(call.method);
      return switch (call.method) { 'show' => canHide, 'access' => {'cover': true, 'silence': false}, _ => null };
    });
    mock('plugins.flutter.io/url_launcher', (call) {
      if (call.method == 'launch') opened.add((call.arguments as Map)['url'] as String);
      return true;
    });
  });
  tearDown(ApiSession.clear);
}

/// Runs with the fake server, then ends any SOS so no timer outlives the test.
void sosTest(String name, Future<void> Function(WidgetTester tester, EmergencyProvider sos) body) {
  testWidgets(name, (tester) => http.runWithClient(() async {
        final sos = EmergencyProvider(ai: ai);
        await body(tester, sos);
        sos.dispose();
        await tester.pump(const Duration(minutes: 1));
      }, () => MockClient(server.handle)));
}

Future<void> pass(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}
