import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/guardian_response.dart';
import 'api_client.dart';
import 'battery_service.dart';

/// How far the live SOS has got on its way to linked guardians.
enum GuardianReportState {
  /// First try is under way.
  sending,

  /// Not delivered yet; still trying.
  retrying,

  /// Delivered, and guardians have the latest.
  sent,

  /// Delivered, but newer updates aren't getting through; still trying.
  delayed,

  /// Can't be delivered: not signed in, or the server refused it for good.
  failed,
}

/// Keeps the server's copy of the live SOS, which is what guardians see, in
/// step with this phone.
///
/// Built for bad signal. Whatever is newest is sent until it gets through,
/// and the phone picks the incident's id, so trying again after an unclear
/// failure can never raise a second SOS. An SOS that ends without signal is
/// written down and closed on the server later, even after a restart, so
/// guardians aren't left chasing one that is over.
class IncidentSyncService {
  IncidentSyncService({required this.onChanged});

  final VoidCallback onChanged;

  static const _pendingClosesKey = 'incidents_to_close_on_server';
  static const _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];
  static const _closeRetryDelay = Duration(seconds: 30);

  /// Rest after each delivery. In a fast car a new position arrives every
  /// second, which would soon use up the server's limit per minute.
  static const _pace = Duration(seconds: 2);

  /// Reports in at least this often, even with nothing new. It is how
  /// guardians can tell a quiet moment from a phone that is off, and how
  /// this phone hears what they have answered.
  static const _reportInEvery = Duration(seconds: 15);

  GuardianReportState _state = GuardianReportState.sending;
  GuardianReportState get state => _state;

  /// Guardians linked to this account and what each has answered. Null until
  /// the server has said.
  List<GuardianAnswer>? _guardians;
  List<GuardianAnswer>? get guardians => _guardians;

  String? _liveId;
  final Map<String, Object?> _latest = {};
  final Set<String> _unsent = {};
  bool _delivered = false;

  /// Whether the server may know about this SOS, even if no reply came back.
  bool _attempted = false;
  bool _running = false;
  Future<void>? _inFlight;

  /// Ends whichever wait the loop is in: idle, or between tries.
  Completer<void>? _wait;

  /// Everything is delivered; the next thing to say can go at once.
  bool _idle = false;
  Timer? _waitTimer;

  Timer? _closeTimer;
  Future<void>? _closing;
  bool _disposed = false;

  /// Starts reporting an SOS. [resumed] means an earlier run of the app may
  /// already have reported it.
  void begin(String id, Map<String, Object?> fields, {bool resumed = false}) {
    _liveId = id;
    _latest
      ..clear()
      ..addAll(fields);
    _unsent.clear();
    _delivered = false;
    _attempted = resumed;
    _guardians = null;
    _setState(GuardianReportState.sending);
    _endWait();
    if (!_running) unawaited(_run());
  }

  /// Sends new values, replacing any older ones still waiting.
  void update(Map<String, Object?> fields) {
    if (_liveId == null) return;
    _latest.addAll(fields);
    _unsent.addAll(fields.keys);
    // Words go out at once. A new position can wait out the pace, and
    // nothing cuts short the pause after a failed try.
    final hasWords = fields.containsKey('aiSummary');
    if (_idle || (hasWords && _state == GuardianReportState.sent)) _endWait();
  }

  /// Someone has just signed in: finish what couldn't be sent without them.
  void signedIn() {
    unawaited(_sendPendingCloses());
    if (_liveId != null && !_running && _state == GuardianReportState.failed) {
      _setState(GuardianReportState.sending);
      unawaited(_run());
    }
  }

  /// Closes the SOS for guardians, now or whenever that becomes possible.
  Future<void> end(String id, {required bool resolved, required DateTime at}) async {
    _liveId = null;
    _endWait();
    if (!_attempted) return;
    final closes = await _readPendingCloses();
    closes[id] = {'status': resolved ? 'RESOLVED' : 'CANCELLED', 'endedAt': at.toUtc().toIso8601String()};
    await _writePendingCloses(closes);
    // A report still on its way must land first, or it would open the SOS
    // again just after this closes it.
    try {
      await _inFlight;
    } catch (_) {}
    await _sendPendingCloses();
  }

  /// Tries again now to close every SOS that has ended. False if guardians
  /// still see one of them as going on.
  Future<bool> finishClosing() async {
    await _sendPendingCloses();
    return (await _readPendingCloses()).isEmpty;
  }

  void dispose() {
    _disposed = true;
    _liveId = null;
    _closeTimer?.cancel();
    _endWait();
  }

  Future<void> _run() async {
    _running = true;
    var failures = 0;
    String? id;
    while (_liveId != null) {
      if (_liveId != id) {
        id = _liveId;
        failures = 0;
      }
      if (_delivered && _unsent.isEmpty) {
        _idle = true;
        await _waitUntilWoken(atMost: _reportInEvery);
        _idle = false;
        if (_liveId != id) continue;
      }

      final sending = Set.of(_unsent);
      _unsent.clear();
      final error = await _trySend(id!, sending);
      if (_liveId != id) continue;

      if (error == null) {
        failures = 0;
        _delivered = true;
        _setState(GuardianReportState.sent);
        if (!_unsent.contains('aiSummary')) await _waitUntilWoken(atMost: _pace);
        continue;
      }

      debugPrint('Guardian report not delivered: $error');
      if (error is _NotSignedIn || (!_delivered && _isFinal(error))) {
        _unsent.addAll(sending);
        _setState(GuardianReportState.failed);
        break;
      }
      // One bad value must not block every later update.
      if (error is ApiException && error.statusCode == 400) continue;
      // The server lost it (a reset, say): report it from the start.
      if (error is ApiException && error.statusCode == 404) _delivered = false;

      _unsent.addAll(sending);
      _setState(_delivered ? GuardianReportState.delayed : GuardianReportState.retrying);
      await _waitUntilWoken(atMost: _retryDelays[failures.clamp(0, _retryDelays.length - 1)]);
      failures++;
    }
    _running = false;
  }

  static bool _isFinal(Object error) => error is ApiException && const {400, 403, 409}.contains(error.statusCode);

  /// Returns what went wrong, or null.
  Future<Object?> _trySend(String id, Set<String> keys) async {
    if (ApiSession.sessionId == null) return const _NotSignedIn();
    final battery = await batteryService.currentLevel();
    if (_liveId != id) return null;
    _attempted = true;
    try {
      final sending = _delivered
          ? ApiClient.patch('/incidents/$id', {
              for (final key in keys) key: _latest[key],
              'batteryPercent': ?battery,
            })
          : ApiClient.post('/incidents', {'id': id, ..._latest, 'batteryPercent': ?battery});
      _inFlight = sending;
      final reply = await sending;
      if (_liveId == id) _readGuardians(reply);
      return null;
    } catch (error) {
      return error;
    }
  }

  void _readGuardians(Map<String, dynamic> reply) {
    if (reply['guardians'] case final List<dynamic> guardians) {
      _guardians = [for (final g in guardians) GuardianAnswer.fromJson(g as Map<String, dynamic>)];
      if (!_disposed) onChanged();
    }
  }

  Future<void> _waitUntilWoken({required Duration atMost}) async {
    final wait = _wait = Completer<void>();
    _waitTimer = Timer(atMost, _endWait);
    await wait.future;
  }

  void _endWait() {
    _waitTimer?.cancel();
    _waitTimer = null;
    final wait = _wait;
    _wait = null;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  Future<void> _sendPendingCloses() => _closing ??= _sendCloses().whenComplete(() => _closing = null);

  Future<void> _sendCloses() async {
    if (_disposed || ApiSession.sessionId == null) return;
    _closeTimer?.cancel();
    for (final MapEntry(key: id, value: ending) in (await _readPendingCloses()).entries) {
      try {
        await ApiClient.patch('/incidents/$id/status', ending);
      } catch (error) {
        // Refused for good, so trying again can't help.
        final settled = error is ApiException && const {400, 403, 404}.contains(error.statusCode);
        if (!settled) continue;
      }
      // Read again: another SOS may have ended while this was sending.
      await _writePendingCloses(await _readPendingCloses()..remove(id));
    }
    if ((await _readPendingCloses()).isNotEmpty && !_disposed) {
      _closeTimer = Timer(_closeRetryDelay, _sendPendingCloses);
    }
  }

  /// How each SOS that still has to be closed ended, by its id.
  Future<Map<String, Map<String, dynamic>>> _readPendingCloses() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final stored = jsonDecode(prefs.getString(_pendingClosesKey) ?? '{}') as Map<String, dynamic>;
      return {for (final MapEntry(:key, :value) in stored.entries) key: value as Map<String, dynamic>};
    } catch (_) {
      return {};
    }
  }

  Future<void> _writePendingCloses(Map<String, Map<String, dynamic>> closes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingClosesKey, jsonEncode(closes));
  }

  void _setState(GuardianReportState state) {
    if (_state == state || _disposed) return;
    _state = state;
    onChanged();
  }
}

class _NotSignedIn implements Exception {
  const _NotSignedIn();

  @override
  String toString() => 'not signed in';
}
