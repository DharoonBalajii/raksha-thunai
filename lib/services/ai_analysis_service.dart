import 'dart:io';

import '../models/ambient_threat_assessment.dart';
import '../models/threat_level.dart';
import '../models/threat_type.dart';
import '../models/voice_analysis_result.dart';
import 'api_client.dart';

/// Calls this app's own backend for every voice/text/ambient analysis —
/// the backend holds the Sarvam key (admin-provisioned, never shipped in
/// the app) and proxies to Sarvam on the app's behalf. Every method stays
/// honest about failure the same way the backend does: a request that
/// didn't get a real classification returns `analyzed: false` with a
/// plain-language reason, never a guess.
///
/// The server only does this for people who are signed in, so without a
/// session nothing leaves the phone.
class AiAnalysisService {
  static const _timeout = Duration(seconds: 25);

  static bool get _signedIn => ApiSession.sessionId != null;

  Future<VoiceAnalysisResult> analyzeVoiceClip(File? audioFile) async {
    if (audioFile == null) return _notAnalyzed('No audio was captured for this update.');
    if (!_signedIn) return _notAnalyzed("You are not signed in, so it couldn't be turned into text.");
    try {
      return _voiceResult(await ApiClient.upload('/ai/voice', audioFile, timeout: _timeout));
    } on ApiException {
      return _notAnalyzed("The server couldn't turn it into text.");
    } catch (_) {
      return _notAnalyzed("Couldn't reach the server to turn it into text.");
    }
  }

  Future<VoiceAnalysisResult> analyzeTextMessage(String message) async {
    final words = message.trim();
    if (words.isEmpty) return _notAnalyzed('No message was entered.');
    if (!_signedIn) return _notAnalyzed('You are not signed in.', words: words);
    try {
      return _voiceResult(await ApiClient.post('/ai/text', {'message': words}, _timeout), words: words);
    } catch (_) {
      return _notAnalyzed("The server couldn't check it.", words: words);
    }
  }

  /// [listenFor] helps the speech recognition catch her secret word.
  Future<AmbientThreatAssessment> assessAmbientAudio(File? audioFile, {String? listenFor}) async {
    final now = DateTime.now();
    AmbientThreatAssessment notChecked(String reason) =>
        AmbientThreatAssessment(reason: reason, timestamp: now, analyzed: false);

    if (audioFile == null) return notChecked('No audio was captured this cycle.');
    if (!_signedIn) return notChecked('You are not signed in, so recordings are not checked.');
    try {
      final body = await ApiClient.upload(
        '/ai/ambient',
        audioFile,
        timeout: _timeout,
        fields: {'listenFor': ?listenFor},
      );
      return AmbientThreatAssessment(
        analyzed: body['analyzed'] as bool? ?? false,
        transcript: body['transcript'] as String? ?? '',
        level: ThreatLevelX.fromNameOrNull(body['level'] as String?),
        reason: body['reason'] as String? ?? 'Ambient audio assessed.',
        timestamp: now,
      );
    } on ApiException {
      return notChecked("The last recording couldn't be checked.");
    } catch (_) {
      return notChecked("Couldn't reach the server, so the last recording wasn't checked.");
    }
  }

  static VoiceAnalysisResult _notAnalyzed(String reason, {String words = ''}) =>
      VoiceAnalysisResult(transcript: words, summary: reason, analyzed: false);

  static VoiceAnalysisResult _voiceResult(Map<String, dynamic> body, {String words = ''}) => VoiceAnalysisResult(
        analyzed: body['analyzed'] as bool? ?? false,
        transcript: body['transcript'] as String? ?? words,
        detectedLanguage: body['detectedLanguage'] as String?,
        threatType: ThreatTypeX.fromNameOrNull(body['threatType'] as String?),
        summary: body['summary'] as String? ?? '',
      );
}

final aiAnalysisService = AiAnalysisService();
