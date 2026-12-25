import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Thin wrapper around the `record` plugin for capturing a short voice
/// clip to hand to [SarvamAIService]. Every call is defensive: a denied
/// mic permission or an unsupported platform (e.g. this app's own web
/// preview, where `dart:io.File` isn't available) should fall back to "no
/// clip captured" rather than crash an active emergency session.
class VoiceCaptureService {
  final AudioRecorder _recorder = AudioRecorder();

  /// Remembered because the plugin can only ask while the app has a screen:
  /// swiped away during an SOS, it would answer no. (Android ends the app if
  /// the permission is ever taken back.)
  bool _allowed = false;

  static const _prefix = 'sos_clip_';

  /// The clip being recorded right now.
  String? _path;

  /// Pass `request: false` to check without showing the system prompt.
  Future<bool> hasPermission({bool request = true}) async {
    try {
      return await _recorder.hasPermission(request: request);
    } catch (_) {
      return false;
    }
  }

  Future<void> startRecording() async {
    if (kIsWeb) return;
    try {
      _allowed = _allowed || await hasPermission();
      if (!_allowed) return;
      final dir = await getTemporaryDirectory();
      final path = _path = '${dir.path}/$_prefix${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(const RecordConfig(), path: path);
    } catch (_) {
      // No-op: the analysis step reports "no audio captured" when no clip exists.
    }
  }

  /// Stops recording and returns the recorded file, or null if nothing
  /// was captured (e.g. on web/unsupported platforms or denied mic access).
  Future<File?> stopRecording() async {
    if (kIsWeb) return null;
    try {
      final path = await _recorder.stop();
      if (path == null) return null;
      final file = File(path);
      return file.existsSync() ? file : null;
    } catch (_) {
      return null;
    }
  }

  /// For as soon as a clip has been used, or turns out not to be needed.
  void delete(File? clip) {
    try {
      clip?.deleteSync();
    } catch (error) {
      debugPrint('Recording not deleted: $error');
    }
  }

  /// Deletes clips that were left behind when the app was killed.
  Future<void> deleteLeftovers() async {
    if (kIsWeb) return;
    try {
      for (final file in (await getTemporaryDirectory()).listSync()) {
        final ours = file is File && file.uri.pathSegments.last.startsWith(_prefix);
        if (ours && file.path != _path) delete(file);
      }
    } catch (error) {
      debugPrint('Old recordings not deleted: $error');
    }
  }

  Future<void> dispose() => _recorder.dispose();
}
