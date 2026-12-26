import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What Android has been told to let the app do.
typedef HiddenScreenAccess = ({bool cover, bool silence});

/// Makes the phone look switched off: black, silent, and deaf to touch.
/// Android only; an iPhone lets no app do this.
class HiddenScreenService {
  static const _channel = MethodChannel('raksha_thunai/hidden_mode');

  static bool get isSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// [onRevealed] is called when two fingers held on the screen ended it.
  void listen(VoidCallback onRevealed) {
    if (!isSupported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'revealed') onRevealed();
    });
  }

  /// False if the screen could not be covered. [practice] is a try-out, not
  /// an SOS.
  Future<bool> show({bool practice = false}) async => await _invoke<bool>('show', practice) ?? false;

  Future<void> hide() => _invoke<void>('hide');

  Future<HiddenScreenAccess> access() async {
    final access = await _invoke<Map<Object?, Object?>>('access');
    return (cover: access?['cover'] == true, silence: access?['silence'] == true);
  }

  /// Open the page of Android's settings where she can allow it.
  Future<void> allowCover() => _invoke<void>('allowCover');
  Future<void> allowSilence() => _invoke<void>('allowSilence');

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (error) {
      debugPrint('Hidden screen: $method failed: $error');
      return null;
    }
  }
}
