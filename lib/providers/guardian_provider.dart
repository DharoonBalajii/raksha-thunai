import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/guardian_alert.dart';
import '../models/guardian_invite.dart';
import '../models/guardian_response.dart';
import '../services/guardian_service.dart';

/// Drives the Guardian dashboard: pending invites and live alerts, kept
/// fresh by polling on a short interval.
///
/// This polls rather than subscribing to Supabase Realtime — Realtime
/// hasn't been turned on for this project yet. Swapping this for a
/// Realtime channel subscription later is a self-contained change here;
/// nothing in the UI layer needs to know which one is feeding it.
class GuardianProvider extends ChangeNotifier {
  static const _pollInterval = Duration(seconds: 8);

  /// Long enough for one lost poll, which is normal on a phone network.
  static const _staleAfter = Duration(seconds: 20);

  List<GuardianInvite> _invites = [];
  List<GuardianAlert> _alerts = [];
  List<EndedAlert> _ended = [];
  bool _loading = true;
  bool _connected = true;
  DateTime? _checkedAt;
  Timer? _pollTimer;
  Timer? _staleTimer;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  List<GuardianInvite> get invites => List.unmodifiable(_invites);
  List<GuardianAlert> get alerts => List.unmodifiable(_alerts);
  List<EndedAlert> get ended => List.unmodifiable(_ended);

  /// No answer has come back yet, so nothing can be said either way.
  bool get loading => _loading;

  /// False means what is on screen may be out of date.
  bool get connected => _connected;
  DateTime? get checkedAt => _checkedAt;

  void start() {
    _checkAgain();
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      refresh();
      // Keeps "2 min ago" moving even while nothing is getting through.
      notifyListeners();
    });
    // While the app was in the background nothing was checked, so what it
    // last showed may be hours old.
    _lifecycle = AppLifecycleListener(onResume: _checkAgain);
  }

  void _checkAgain() {
    _loading = true;
    _connected = true;
    _restartStaleTimer();
    notifyListeners();
    unawaited(refresh());
  }

  void _restartStaleTimer() {
    _staleTimer?.cancel();
    _staleTimer = Timer(_staleAfter, () {
      _loading = false;
      _connected = false;
      notifyListeners();
    });
  }

  /// Replies can arrive in a different order than they were asked for. Only
  /// one that was asked for after the last one shown may replace it.
  int _requests = 0;
  int _oldestUsable = 1;

  Future<void> refresh() async {
    final request = ++_requests;
    unawaited(_refreshInvites());
    try {
      final feed = await guardianService.fetchAlerts();
      if (_disposed || request < _oldestUsable) return;
      _oldestUsable = request + 1;
      _alerts = feed.alerts;
      _ended = feed.ended;
      _checkedAt = DateTime.now();
      _loading = false;
      _connected = true;
      _restartStaleTimer();
    } catch (error) {
      debugPrint('Alerts not checked: $error');
      if (_loading && request >= _oldestUsable) {
        _loading = false;
        _connected = false;
      }
    }
    notifyListeners();
  }

  /// Apart from alerts, so that trouble with one can't hold back the other.
  Future<void> _refreshInvites() async {
    try {
      _invites = await guardianService.fetchPendingInvites();
      notifyListeners();
    } catch (_) {
      // Tried again at the next poll. Alerts say whether we're connected.
    }
  }

  Future<void> respondToInvite(String relationshipId, {required bool accept}) async {
    await guardianService.respondToInvite(relationshipId, accept: accept);
    _invites = [..._invites.where((i) => i.relationshipId != relationshipId)];
    notifyListeners();
    unawaited(refresh());
  }

  Future<void> respond(String incidentId, GuardianResponse response) async {
    try {
      await guardianService.respondToAlert(incidentId, response);
      // Anything already on its way was asked for before this answer.
      _oldestUsable = _requests + 1;
      _alerts = [for (final a in _alerts) a.incidentId == incidentId ? a.answered(response) : a];
      notifyListeners();
    } finally {
      unawaited(refresh());
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _staleTimer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}
