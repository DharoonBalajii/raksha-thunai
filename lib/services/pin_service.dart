import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum PinCheck {
  right,
  wrong,

  /// Too many wrong ones; not even the right one counts for a while.
  wait,
}

/// The optional PIN that keeps whoever is holding her phone from ending an
/// SOS or removing the people who would come. Never needed to start one.
///
/// If the phone can't read it, it counts as not set: an SOS that can't be
/// ended by anyone would be worse.
class PinService {
  static const length = 4;
  static const waitTime = Duration(seconds: 30);
  static const _triesBeforeWait = 5;
  static const _key = 'sos_pin';

  final _storage = const FlutterSecureStorage();
  int _wrong = 0;

  /// A timer rather than a time of day, which could be got round by changing
  /// the phone's clock.
  Timer? _wait;

  Future<bool> isSet() async => await _read() != null;

  Future<void> set(String pin) => _storage.write(key: _key, value: pin);

  Future<void> clear() async {
    _wrong = 0;
    _wait?.cancel();
    _wait = null;
    try {
      await _storage.delete(key: _key);
    } catch (error) {
      // Mustn't stop her signing out. If it can't be removed it can't be
      // read either, so it isn't in the way.
      debugPrint('PIN could not be removed: $error');
    }
  }

  Future<PinCheck> check(String pin) async {
    final saved = await _read();
    if (_wait != null) return PinCheck.wait;
    if (saved == null || pin == saved) {
      _wrong = 0;
      return PinCheck.right;
    }
    if (++_wrong < _triesBeforeWait) return PinCheck.wrong;
    _wrong = 0;
    _wait = Timer(waitTime, () => _wait = null);
    return PinCheck.wait;
  }

  Future<String?> _read() async {
    try {
      return await _storage.read(key: _key).timeout(const Duration(seconds: 2));
    } catch (error) {
      debugPrint('PIN could not be read: $error');
      return null;
    }
  }
}

final pinService = PinService();
