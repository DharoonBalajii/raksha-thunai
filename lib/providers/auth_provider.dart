import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_user.dart';
import '../models/user_role.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';

enum AuthStatus { checking, signedOut, signedIn }

class AuthProvider extends ChangeNotifier {
  AuthProvider({this.onForget});

  /// Takes everything private off this phone. Called when its owner signs
  /// out, or someone else signs in.
  final Future<void> Function()? onForget;

  AuthStatus _status = AuthStatus.checking;
  AppUser? _user;
  String? _jwt;

  AuthStatus get status => _status;
  AppUser? get user => _user;
  String? get jwt => _jwt;
  bool get isSignedIn => _status == AuthStatus.signedIn;

  final _ready = Completer<void>();

  /// Completes once the session saved on this phone has been read, when
  /// [status] is known. Doesn't wait for the server.
  Future<void> get ready => _ready.future;

  /// Opens the app straight from the session saved on this phone, then
  /// checks it with the server in the background. Waiting for that check
  /// first could keep someone away from the SOS button for many seconds on
  /// a weak connection.
  Future<void> restoreSession() async {
    VerifyOtpResult? stored;
    try {
      stored = await authService.readStoredSession();
    } catch (_) {
      // Unreadable secure storage must not leave a blank screen; signing in
      // again (or the Call 112 button there) still works.
    }
    if (stored == null) {
      _status = AuthStatus.signedOut;
      ApiSession.clear();
      _ready.complete();
      notifyListeners();
      return;
    }
    _applySession(stored);
    _ready.complete();

    final checked = await authService.restoreSession();
    // Signed out or switched account while the check was running.
    if (ApiSession.sessionId != stored.sessionId) return;
    if (checked == null) {
      _user = null;
      _jwt = null;
      _status = AuthStatus.signedOut;
      ApiSession.clear();
      notifyListeners();
    } else {
      _applySession(checked);
    }
  }

  void _applySession(VerifyOtpResult session) {
    _user = session.user;
    _jwt = session.jwt;
    _status = AuthStatus.signedIn;
    ApiSession.update(jwt: session.jwt, sessionId: session.sessionId);
    notifyListeners();
  }

  Future<SendOtpResult> sendOtp({required String phoneNumber, required UserRole role}) {
    return authService.sendOtp(phoneNumber: phoneNumber, role: role);
  }

  Future<void> verifyOtp({required String phoneNumber, required UserRole role, required String code}) async {
    final result = await authService.verifyOtp(phoneNumber: phoneNumber, role: role, code: code);
    final owner = await authService.dataOwner();
    if (owner != null && owner != result.user.id) await onForget?.call();
    await authService.setDataOwner(result.user.id);
    _applySession(result);
  }

  /// Demo-only bypass: enters the app as a local, backend-less session so
  /// the app can be shown without depending on the auth backend being up.
  /// No ApiSession jwt/sessionId is set, so every authenticated backend
  /// call (guardian linking, incident sync) just fails silently/best-effort
  /// exactly as it already does when the server is unreachable — nothing
  /// else in the app assumes a real session exists.
  void skipSignIn(UserRole role) {
    _user = AppUser(id: 'demo-user', phoneNumber: 'Demo mode', role: role);
    _jwt = null;
    _status = AuthStatus.signedIn;
    notifyListeners();
  }

  Future<void> signOut() async {
    await onForget?.call();
    final ended = authService.signOut();
    _user = null;
    _jwt = null;
    _status = AuthStatus.signedOut;
    ApiSession.clear();
    notifyListeners();
    await ended;
  }
}
