import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Asks Android to keep the app working while an SOS is live: with the
/// dialer in front, the screen off, or the app swiped away. Without it,
/// Android silences the microphone as soon as the app leaves the screen.
///
/// iOS needs no call; there it is declared in Info.plist.
class SosBackgroundService {
  static const _channel = MethodChannel('raksha_thunai/sos_service');

  /// Safe to call again, and needs to be after a permission is granted:
  /// Android only covers what was allowed at the time of the call. It must
  /// also be called while the app is on screen.
  Future<void> start() => _invoke('start');

  Future<void> stop() => _invoke('stop');

  Future<void> _invoke(String method) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>(method);
    } catch (e) {
      debugPrint('SOS background service $method failed: $e');
    }
  }
}
