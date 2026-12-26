import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The word that makes the phone look switched off during an SOS, and brings
/// it back. Only she knows it, so no screen ever shows it once it is saved.
class SecretWordService {
  /// Shorter words turn up inside ordinary talk.
  static const shortest = 5;
  static const _key = 'sos_word';

  final _storage = const FlutterSecureStorage();

  Future<String?> read() async {
    try {
      return await _storage.read(key: _key).timeout(const Duration(seconds: 2));
    } catch (error) {
      debugPrint('Secret word could not be read: $error');
      return null;
    }
  }

  Future<void> set(String word) => _storage.write(key: _key, value: word.trim());

  Future<void> clear() async {
    try {
      await _storage.delete(key: _key);
    } catch (error) {
      debugPrint('Secret word could not be removed: $error');
    }
  }

  static final _notInWords = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  static List<String> _words(String text) =>
      text.toLowerCase().split(_notInWords).where((word) => word.isNotEmpty).toList();

  /// Letters only, the way [isIn] compares them.
  static int lengthOf(String word) => _words(word).join().length;

  /// Whether [word] was said. Speech recognition may split it in two ("pine
  /// apple"), or get one letter of a longer word wrong.
  static bool isIn(String heard, String word) {
    final wanted = _words(word);
    final target = wanted.join();
    if (target.isEmpty) return false;
    final words = _words(heard);
    for (var from = 0; from < words.length; from++) {
      var joined = '';
      for (var to = from; to < words.length && to <= from + wanted.length; to++) {
        joined += words[to];
        if (joined == target || (target.length >= 7 && _oneLetterApart(joined, target))) return true;
      }
    }
    return false;
  }

  static bool _oneLetterApart(String a, String b) {
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0;
    while (i < a.length && i < b.length && a[i] == b[i]) {
      i++;
    }
    final restA = a.substring(i), restB = b.substring(i);
    if (a.length == b.length) return restA.isEmpty || restA.substring(1) == restB.substring(1);
    return a.length > b.length ? restA.substring(1) == restB : restA == restB.substring(1);
  }
}

final secretWordService = SecretWordService();
