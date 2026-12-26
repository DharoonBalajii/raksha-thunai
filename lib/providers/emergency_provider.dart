import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../models/ambient_threat_assessment.dart';
import '../models/emergency_incident.dart';
import '../models/guardian_response.dart';
import '../models/incident_update.dart';
import '../models/location_point.dart';
import '../models/safe_place.dart';
import '../models/threat_level.dart';
import '../models/threat_type.dart';
import '../models/trusted_contact.dart';
import '../models/voice_analysis_result.dart';
import '../services/ai_analysis_service.dart';
import '../services/alert_service.dart';
import '../services/contacts_store.dart';
import '../services/hidden_screen_service.dart';
import '../services/incident_store.dart';
import '../services/incident_sync_service.dart';
import '../services/location_service.dart';
import '../services/safe_zone_service.dart';
import '../services/secret_word_service.dart';
import '../services/sos_background_service.dart';
import '../services/voice_capture_service.dart';

export '../services/incident_sync_service.dart' show GuardianReportState;

/// Orchestrates a live emergency session: location capture, voice/text/
/// ambient Sarvam AI analysis, the live incident timeline, and persistence
/// of resolved/cancelled incidents to history. This app has no connection
/// to real emergency responders or a telecom SMS gateway — every action
/// here is something the app can actually do (locate, analyze, and reach
/// trusted contacts via the device's own SMS composer), nothing simulated.
class EmergencyProvider extends ChangeNotifier {
  EmergencyProvider({AiAnalysisService? ai}) : _ai = ai ?? aiAnalysisService {
    _hiddenScreen.listen(showScreen);
  }

  final AiAnalysisService _ai;
  late final _sync = IncidentSyncService(onChanged: notifyListeners);
  final _background = SosBackgroundService();
  final LocationService _locationService = LocationService();
  final VoiceCaptureService _voiceCaptureService = VoiceCaptureService();
  final SafeZoneService _safeZoneService = SafeZoneService();
  final IncidentStore _incidentStore = IncidentStore();
  final ContactsStore _contactsStore = ContactsStore();
  final AlertService alertService = AlertService();
  final _uuid = const Uuid();

  EmergencyIncident? _activeIncident;

  List<SafePlace> _safePlaces = [];
  bool _isRecordingVoice = false;
  bool _isAnalyzingVoice = false;
  List<EmergencyIncident> _history = [];

  StreamSubscription<LocationPoint>? _locationSub;

  bool _ambientMonitoringEnabled = false;
  bool _ambientLoopRunning = false;
  bool _isAssessingAmbient = false;
  AmbientThreatAssessment? _latestAmbientAssessment;

  /// How long the app waits for a manual "I'm safe" after the AI flags
  /// something concerning, before treating silence itself as a signal and
  /// escalating on its own.
  static const checkInWindow = Duration(seconds: 30);
  AmbientThreatAssessment? _pendingCheckIn;
  Timer? _checkInTimer;
  int _checkInSecondsRemaining = 0;

  bool _safePlacesLookupFailed = false;
  bool _isFindingSafePlaces = false;
  bool _isLocating = false;
  bool _disposed = false;

  EmergencyIncident? get activeIncident => _activeIncident;
  bool get hasActiveIncident => _activeIncident != null;

  /// Nearest first from where she is now, not from where she was when they
  /// were looked up.
  List<SafePlace> get safePlaces {
    final here = _activeIncident?.latestLocation;
    return here == null
        ? List.unmodifiable(_safePlaces)
        : SafePlace.seenFrom(here.latitude, here.longitude, _safePlaces);
  }

  bool get safePlacesLookupFailed => _safePlacesLookupFailed;
  bool get isFindingSafePlaces => _isFindingSafePlaces;
  bool get isLocating => _isLocating;
  GuardianReportState get guardianReport => _sync.state;

  /// Who this SOS goes to and what each has answered; null until known.
  List<GuardianAnswer>? get guardians => _sync.guardians;
  bool get isRecordingVoice => _isRecordingVoice;
  bool get isAnalyzingVoice => _isAnalyzingVoice;
  bool get isAmbientMonitoringEnabled => _ambientMonitoringEnabled;
  bool get isAssessingAmbient => _isAssessingAmbient;
  AmbientThreatAssessment? get latestAmbientAssessment => _latestAmbientAssessment;
  AmbientThreatAssessment? get pendingCheckIn => _pendingCheckIn;
  int get checkInSecondsRemaining => _checkInSecondsRemaining;
  List<EmergencyIncident> get history => List.unmodifiable(_history);

  /// An SOS this recent that was never ended means the app was closed or
  /// killed in the middle of it, not that it is over.
  static const _resumeWithin = Duration(hours: 12);

  Future<void>? _restoring;

  /// Loads past incidents and picks up an SOS that was cut off. Safe to call
  /// from several places; the work is done once.
  Future<void> restore() => _restoring ??= _restore();

  Future<void> _restore() async {
    await _voiceCaptureService.deleteLeftovers();
    _history = await _incidentStore.load();
    // Newest first, so this is the latest one.
    final cutOff = _history
        .where((i) => i.status == IncidentStatus.active && DateTime.now().difference(i.startTime) < _resumeWithin)
        .firstOrNull;
    if (cutOff != null && !hasActiveIncident && !_disposed) {
      _history.remove(cutOff);
      _goLive(cutOff, resumed: true);
    }
    notifyListeners();
  }

  /// Takes past incidents off this phone. One that is live stays.
  Future<void> forget() async {
    _history = [];
    await _incidentStore.clear(live: _activeIncident);
    await _voiceCaptureService.deleteLeftovers();
    notifyListeners();
  }

  /// See [IncidentSyncService.finishClosing].
  Future<bool> finishClosing() => _sync.finishClosing();

  /// Someone has just signed in; see [IncidentSyncService.signedIn].
  void signedIn() => _sync.signedIn();

  Future<EmergencyIncident> triggerSilentSOS(ThreatType type) async {
    final incident = _startIncident(type: type);
    incident.aiSummary = 'Silent report: ${type.label.toLowerCase()}.';
    _addUpdate(incident, incident.aiSummary, UpdateSource.silentOption);
    return incident;
  }

  Future<EmergencyIncident> triggerVoiceSOS() async {
    return _startIncident(type: ThreatType.unknown);
  }

  /// Synchronous on purpose: the incident is live, and its screen can open,
  /// before anything slow starts. Location, the guardian report and the
  /// microphone all follow in the background; none may hold up an SOS.
  EmergencyIncident _startIncident({required ThreatType type}) {
    final incident = EmergencyIncident(id: _uuid.v4(), startTime: DateTime.now(), threatType: type);
    _goLive(incident);
    return incident;
  }

  void _goLive(EmergencyIncident incident, {bool resumed = false}) {
    _activeIncident = incident;
    _clearPinWait();
    _latestAmbientAssessment = null;
    _safePlaces = [];
    _safePlacesLookupFailed = false;
    _safePlacesFrom = null;
    _safePlacesPause?.cancel();
    _persist(incident);
    unawaited(_background.start());
    _sync.begin(
      incident.id,
      {
        'startedAt': incident.startTime.toUtc().toIso8601String(),
        ..._report(incident),
        ..._position(incident.latestLocation),
      },
      resumed: resumed,
    );
    _expectLocation(incident);
    unawaited(_acquireLocation(incident));
    notifyListeners();
  }

  bool _isLive(EmergencyIncident incident) => _activeIncident?.id == incident.id && !_disposed;

  static Map<String, Object?> _report(EmergencyIncident incident) => {
        'threatType': incident.threatType.name,
        'aiSummary': incident.guardianSummary,
      };

  static Map<String, Object?> _position(LocationPoint? point) => point == null
      ? const {}
      : {
          'latitude': point.latitude,
          'longitude': point.longitude,
          'locationAt': point.timestamp.toUtc().toIso8601String(),
          if (point.accuracy case final accuracy? when accuracy >= 0) 'locationAccuracy': accuracy,
        };

  /// The one way anything gets onto the timeline, so what this phone shows,
  /// what it saves and what guardians read can't drift apart. Word [text]
  /// so that it makes sense to both.
  IncidentUpdate _addUpdate(
    EmergencyIncident incident,
    String text,
    UpdateSource source, {
    VoiceAnalysisResult? analysis,
  }) {
    final update = IncidentUpdate(
      id: _uuid.v4(),
      timestamp: DateTime.now(),
      text: text,
      source: source,
      location: incident.latestLocation,
      rawTranscript: analysis?.transcript,
      detectedLanguage: analysis?.detectedLanguage,
    );
    incident.updates.add(update);
    _shareReport(incident);
    return update;
  }

  void _shareReport(EmergencyIncident incident) {
    if (_isLive(incident)) _sync.update(_report(incident));
    _persist(incident);
    notifyListeners();
  }

  Future<void> _acquireLocation(EmergencyIncident incident, {bool thenListen = true}) async {
    _isLocating = true;
    final allowed = await _locationService.ensurePermission();
    if (!_isLive(incident)) return;
    // Again, now that location may have just been allowed.
    unawaited(_background.start());

    // Only after the location prompt is answered: Android drops a second
    // permission request made while one is already showing.
    if (thenListen) startAmbientMonitoring();

    if (allowed) {
      _watchLocation();
      final recent = await _locationService.getRecentLocation();
      if (recent != null && _isLive(incident) && incident.latestLocation == null) {
        _addLocation(incident, recent);
      }
      final current = await _locationService.getCurrentLocation();
      if (!_isLive(incident)) return;
      if (current != null) _addLocation(incident, current);
    }
    _isLocating = false;
    notifyListeners();
  }

  /// For when location was off at the start and has since been turned on.
  Future<void> retryLocation() async {
    final incident = _activeIncident;
    if (incident == null || _isLocating) return;
    unawaited(_acquireLocation(incident, thenListen: false));
    notifyListeners();
  }

  DateTime _trailSavedAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _addLocation(EmergencyIncident incident, LocationPoint point) {
    _expectLocation(incident);
    final last = incident.latestLocation;
    if (last != null && !point.isBetterThan(last)) return;
    incident.locationTrail.add(point);
    _keepSafePlacesNear(point);
    _sync.update(_position(point));
    // In a moving car this runs about once a second.
    if (DateTime.now().difference(_trailSavedAt) > const Duration(seconds: 10)) {
      _trailSavedAt = DateTime.now();
      _persist(incident);
    }
    notifyListeners();
  }

  static const _locationMaxAge = Duration(seconds: 20);
  Timer? _locationTimer;

  /// Asks for a position when none has arrived for a while. Updates from
  /// [_watchLocation] can't be relied on alone: they end for good if Android
  /// destroys the app's screen (swiped away, or low on memory) or location
  /// is switched off, and don't come at all while standing still.
  void _expectLocation(EmergencyIncident incident) {
    _locationTimer?.cancel();
    if (!_isLive(incident)) return;
    _locationTimer = Timer(_locationMaxAge, () async {
      // Checked first because asking may show a permission prompt.
      final current = await _locationService.isActive() ? await _locationService.getCurrentLocation() : null;
      if (current != null && _isLive(incident)) {
        _addLocation(incident, current);
      } else {
        _expectLocation(incident);
      }
    });
  }

  void _watchLocation() {
    _locationSub?.cancel();
    _locationSub = _locationService.watchLocation().listen((point) {
      final incident = _activeIncident;
      if (incident != null) _addLocation(incident, point);
    });
  }

  /// Where she was at the last search that fully worked.
  LocationPoint? _safePlacesFrom;

  /// Rest after each search, so a bad connection isn't kept busy with them.
  /// Then a failed one is tried again, even if no new position ever arrives.
  Timer? _safePlacesPause;

  /// Looks for places once she has a position, and again once she is
  /// somewhere else.
  void _keepSafePlacesNear(LocationPoint here) {
    if (_isFindingSafePlaces || (_safePlacesPause?.isActive ?? false)) return;
    final from = _safePlacesFrom;
    if (from != null &&
        Geolocator.distanceBetween(from.latitude, from.longitude, here.latitude, here.longitude) < 500) {
      return;
    }
    unawaited(refreshSafePlaces());
  }

  Future<void> refreshSafePlaces() async {
    final incident = _activeIncident;
    final location = incident?.latestLocation;
    if (incident == null || location == null || _isFindingSafePlaces) return;
    _safePlacesPause?.cancel();
    _isFindingSafePlaces = true;
    notifyListeners();
    final found = await _safeZoneService.findNearbySafePlaces(
      latitude: location.latitude,
      longitude: location.longitude,
    );
    _isFindingSafePlaces = false;
    if (_isLive(incident)) {
      final complete = found?.complete ?? false;
      _safePlacesLookupFailed = !complete;
      // After a failure, places from before are still better than none.
      if (found != null) _safePlaces = found.places;
      if (complete) _safePlacesFrom = location;
      _safePlacesPause = Timer(const Duration(seconds: 30), () {
        if (_safePlacesLookupFailed) refreshSafePlaces();
      });
    }
    notifyListeners();
  }

  /// The microphone has one user at a time. Each waits for the last to let
  /// go, so background listening can never stop a voice message halfway, or
  /// the other way round.
  Future<void> _microphone = Future.value();

  Future<File?> _withMicrophone(Future<File?> Function() record) {
    final clip = _microphone.then((_) => record());
    _microphone = clip.then((_) {}, onError: (_) {});
    return clip;
  }

  Completer<void>? _voiceReleased;
  Future<File?>? _voiceClip;

  Future<void> startVoiceRecording() async {
    if (_isRecordingVoice) return;
    _isRecordingVoice = true;
    final released = _voiceReleased = Completer<void>();
    _voiceClip = _withMicrophone(() async {
      if (released.isCompleted) return null;
      await _voiceCaptureService.startRecording();
      await released.future;
      return _voiceCaptureService.stopRecording();
    });
    _endAmbientPause();
    notifyListeners();
  }

  Future<void> stopVoiceRecordingAndAnalyze() async {
    final clip = _voiceClip;
    if (!_isRecordingVoice || clip == null) return;
    _isRecordingVoice = false;
    _isAnalyzingVoice = true;
    _voiceReleased?.complete();
    notifyListeners();

    final incident = _activeIncident ?? _startIncident(type: ThreatType.unknown);
    final recording = await clip;
    final result = await _ai.analyzeVoiceClip(recording);
    _voiceCaptureService.delete(recording);
    final words = result.transcript.trim();
    if (words.isNotEmpty) incident.aiSummary = words;
    final update = _addUpdate(
      incident,
      words.isNotEmpty ? words : 'Voice message not understood. ${result.summary}',
      UpdateSource.voice,
      analysis: result,
    );
    _applyAnalysis(incident, update, result);
    _isAnalyzingVoice = false;
    notifyListeners();
  }

  /// Text-input counterpart to [stopVoiceRecordingAndAnalyze], used when
  /// speaking aloud isn't safe or possible. Either channel can start the
  /// incident if none is active yet.
  ///
  /// The words go out exactly as typed, at once. The AI only adds to them
  /// afterwards: it can take 25 seconds, or never answer.
  Future<void> sendTextUpdate(String text) async {
    final words = text.trim();
    if (words.isEmpty) return;
    final incident = _activeIncident ?? _startIncident(type: ThreatType.unknown);
    incident.aiSummary = words;
    final update = _addUpdate(incident, words, UpdateSource.textInput);
    _applyAnalysis(incident, update, await _ai.analyzeTextMessage(words));
  }

  /// Only a real, [VoiceAnalysisResult.analyzed] result counts, and "unknown"
  /// means the AI couldn't tell, so it never replaces a known threat.
  void _applyAnalysis(EmergencyIncident incident, IncidentUpdate update, VoiceAnalysisResult result) {
    if (!result.analyzed) return;
    final type = result.threatType;
    if (type != null && type != ThreatType.unknown) incident.threatType = type;
    // A slow answer about an older message must not replace a newer one.
    final isLatestMessage = !incident.updates
        .skip(incident.updates.indexOf(update) + 1)
        .any((u) => u.source == UpdateSource.textInput || u.source == UpdateSource.voice);
    if (isLatestMessage && result.summary.isNotEmpty) incident.aiSummary = result.summary;
    _shareReport(incident);
  }

  /// How long each ambient listening window records before it's handed to
  /// Sarvam for assessment. Short enough to catch a spoken threat quickly,
  /// long enough to give the transcript real sentences to reason about.
  static const _ambientClipDuration = Duration(seconds: 8);

  Completer<void>? _ambientPause;
  Timer? _ambientPauseTimer;

  Future<void> _pauseAmbient(Duration duration) {
    final pause = _ambientPause = Completer<void>();
    _ambientPauseTimer = Timer(duration, _endAmbientPause);
    return pause.future;
  }

  void _endAmbientPause() {
    _ambientPauseTimer?.cancel();
    final pause = _ambientPause;
    _ambientPause = null;
    if (pause != null && !pause.isCompleted) pause.complete();
  }

  /// Starts (or leaves running) the background listen-and-assess loop.
  /// Runs automatically for the life of an incident so danger is caught
  /// without anyone touching the phone — call [stopAmbientMonitoring] only
  /// if it should be deliberately turned off (e.g. a false alarm).
  void startAmbientMonitoring() {
    if (_ambientMonitoringEnabled) return;
    _ambientMonitoringEnabled = true;
    notifyListeners();
    if (!_ambientLoopRunning) {
      unawaited(_runAmbientLoop());
    }
  }

  void stopAmbientMonitoring() {
    _ambientMonitoringEnabled = false;
    _endAmbientPause();
    notifyListeners();
  }

  Future<void> _runAmbientLoop() async {
    _ambientLoopRunning = true;
    // Being checked on the server right now.
    final checking = <Future<void>>{};
    try {
      while (_ambientMonitoringEnabled && _activeIncident != null) {
        final incident = _activeIncident!;
        final word = await secretWordService.read();
        // Leave the microphone to a voice message, and pause while a
        // check-in is unanswered, unless she may say her secret word.
        if (_isRecordingVoice || (_pendingCheckIn != null && word == null)) {
          await _pauseAmbient(const Duration(seconds: 1));
          continue;
        }

        final wordCounts = _wordCountsFrom(_screenChanges);
        final clip = await _withMicrophone(_recordAmbientClip);
        // Cut short by a voice message, a pause or the end of the SOS.
        if (_isRecordingVoice || !_ambientMonitoringEnabled || !_isLive(incident)) {
          _voiceCaptureService.delete(clip);
          continue;
        }

        late final Future<void> check;
        check = _checkAmbientClip(incident, clip, word, wordCounts).whenComplete(() => checking.remove(check));
        checking.add(check);
        // The next recording starts straight away if she has a secret word,
        // as nothing said while the server thinks may be missed.
        if (word == null || checking.length >= 3) await Future.any(checking);
      }
    } finally {
      _ambientLoopRunning = false;
    }
  }

  Future<void> _checkAmbientClip(
    EmergencyIncident incident,
    File? clip,
    String? word,
    bool Function() wordCounts,
  ) async {
    _isAssessingAmbient = true;
    notifyListeners();
    final assessment = await _ai.assessAmbientAudio(clip, listenFor: word);
    _voiceCaptureService.delete(clip);
    _isAssessingAmbient = false;
    if (!_isLive(incident)) return;
    _latestAmbientAssessment = assessment;

    if (word != null && SecretWordService.isIn(assessment.transcript, word) && wordCounts()) {
      await (_screenHidden ? showScreen() : hideScreen());
      if (!_isLive(incident)) return;
    }

    // Only a real, analyzed danger/caution judgment ever means
    // anything — an unanalyzed cycle (silence, a failed request) is
    // shown live but never acted on, and "none" is a real judgment,
    // not the default for "we don't know".
    if (assessment.analyzed && assessment.level != null && assessment.level != ThreatLevel.none) {
      // Guardians hear about danger now. The question that follows is
      // for reaching everyone else, and may never be answered. With the
      // screen hidden it can't even be asked, so they hear about all of it.
      if (assessment.level == ThreatLevel.danger || _screenHidden) {
        _addUpdate(incident, _heard(assessment), UpdateSource.ambient);
      }
      if (!_screenHidden && _pendingCheckIn == null) _startCheckIn(assessment);
    }
    notifyListeners();
  }

  final _hiddenScreen = HiddenScreenService();
  bool _screenHidden = false;
  int _screenChanges = 0;

  /// Running while the screen has only just gone black.
  Timer? _justHidden;

  /// The phone looks switched off, but the SOS goes on.
  bool get screenHidden => _screenHidden;

  /// Whether the word, heard in a recording that starts now, should do
  /// anything by the time the server answers. She may say it several times
  /// until the screen goes black; the later ones must not bring it back.
  bool Function() _wordCountsFrom(int changes) {
    final tooSoon = _screenHidden && (_justHidden?.isActive ?? false);
    return () => !tooSoon && changes == _screenChanges;
  }

  /// False if this phone couldn't do it.
  Future<bool> hideScreen() async {
    final incident = _activeIncident;
    if (incident == null || _screenHidden) return _screenHidden;
    _screenHidden = true;
    _screenChanges++;
    _justHidden?.cancel();
    _justHidden = Timer(const Duration(seconds: 10), () {});
    if (!await _hiddenScreen.show() || !_isLive(incident)) {
      _screenHidden = false;
      unawaited(_hiddenScreen.hide());
      notifyListeners();
      return false;
    }
    // Nobody can answer it now.
    final unanswered = _endCheckIn();
    if (unanswered != null && unanswered.level != ThreatLevel.danger) {
      _addUpdate(incident, _heard(unanswered), UpdateSource.ambient);
    }
    _addUpdate(
      incident,
      'The phone was made to look switched off. It is silent, but still listening and sharing its location.',
      UpdateSource.system,
    );
    // Without listening, the word couldn't bring it back.
    startAmbientMonitoring();
    return true;
  }

  Future<void> showScreen() async {
    if (!_screenHidden) return;
    _screenHidden = false;
    _screenChanges++;
    _justHidden?.cancel();
    final incident = _activeIncident;
    if (incident != null) _addUpdate(incident, "The phone's screen is back on.", UpdateSource.system);
    await _hiddenScreen.hide();
    notifyListeners();
  }

  Future<File?> _recordAmbientClip() async {
    await _voiceCaptureService.startRecording();
    // Again, now that the microphone may have just been allowed.
    if (_activeIncident != null) unawaited(_background.start());
    if (!_isRecordingVoice && _ambientMonitoringEnabled) await _pauseAmbient(_ambientClipDuration);
    return _voiceCaptureService.stopRecording();
  }

  static String _heard(AmbientThreatAssessment assessment) => 'The phone heard: ${assessment.reason}';

  /// Starts the "are you okay?" window after the AI flags something
  /// concerning. Confirmed safe ([confirmSafeFromCheckIn]) logs it quietly
  /// and monitoring resumes; silence for [checkInWindow] is itself treated
  /// as a signal — [_resolveCheckInTimeout] escalates and reaches out to
  /// trusted contacts on the assumption that no response may mean no one
  /// was able to respond.
  void _startCheckIn(AmbientThreatAssessment assessment) {
    _pendingCheckIn = assessment;
    _checkInSecondsRemaining = checkInWindow.inSeconds;
    HapticFeedback.heavyImpact();
    notifyListeners();

    _checkInTimer?.cancel();
    _checkInTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _checkInSecondsRemaining--;
      if (_checkInSecondsRemaining <= 0) {
        timer.cancel();
        unawaited(_resolveCheckInTimeout());
      } else {
        notifyListeners();
      }
    });
  }

  /// Called when the person taps "I'm okay" during the check-in window. With
  /// a PIN to type, that can turn out to be just after it.
  Future<void> confirmSafeFromCheckIn() async {
    final incident = _activeIncident;
    final assessment = _endCheckIn();
    if (incident == null) return;
    _addCheckInResult(incident, assessment, "Tapped “I'm okay” when the phone asked.");
  }

  Future<void> _resolveCheckInTimeout() async {
    final incident = _activeIncident;
    final assessment = _endCheckIn();
    if (assessment == null || incident == null) return;
    _addCheckInResult(incident, assessment, 'No answer when the phone asked “Are you okay?”');

    // Best effort: this can only open the SMS app with the message filled
    // in. There is no SEND_SMS permission, so it still needs a tap on send,
    // which may be exactly what isn't possible right now. Android also
    // refuses to open another app from the background.
    if (WidgetsBinding.instance.lifecycleState case AppLifecycleState.hidden || AppLifecycleState.paused) return;
    final contacts = await _contactsStore.load();
    if (contacts.isNotEmpty && _isLive(incident)) await notifyAllContacts(contacts);
  }

  AmbientThreatAssessment? _endCheckIn() {
    final assessment = _pendingCheckIn;
    _checkInTimer?.cancel();
    _pendingCheckIn = null;
    _checkInSecondsRemaining = 0;
    notifyListeners();
    return assessment;
  }

  void _addCheckInResult(EmergencyIncident incident, AmbientThreatAssessment? assessment, String result) {
    // Danger is already on the timeline by now; anything milder isn't.
    if (assessment != null && assessment.level != ThreatLevel.danger) {
      _addUpdate(incident, _heard(assessment), UpdateSource.ambient);
    }
    _addUpdate(incident, result, UpdateSource.system);
  }

  /// How long an SOS goes on after "Forgot PIN" before it can be ended
  /// without one. Long enough for a guardian to react if it wasn't her.
  static const forgottenPinWait = Duration(minutes: 10);
  Timer? _pinWaitTimer;
  DateTime? _endsWithoutPinFrom;
  bool _pinNotNeeded = false;

  /// Set once "Forgot PIN" has been used in this SOS.
  DateTime? get endsWithoutPinFrom => _endsWithoutPinFrom;
  bool get pinNotNeeded => _pinNotNeeded;

  void forgotPin() {
    final incident = _activeIncident;
    if (incident == null || _endsWithoutPinFrom != null) return;
    final from = _endsWithoutPinFrom = DateTime.now().add(forgottenPinWait);
    // A timer, because the phone's clock can be changed.
    _pinWaitTimer = Timer(forgottenPinWait, () => _pinNotNeeded = true);
    _addUpdate(
      incident,
      'Someone tapped “Forgot PIN” on this phone. The SOS can be ended without the PIN '
      'from ${DateFormat('h:mm a').format(from)}.',
      UpdateSource.system,
    );
  }

  void _clearPinWait() {
    _pinWaitTimer?.cancel();
    _endsWithoutPinFrom = null;
    _pinNotNeeded = false;
  }

  /// Opens one message to all [contacts], ready to send. False if this phone
  /// couldn't open one.
  Future<bool> notifyAllContacts(List<TrustedContact> contacts) async {
    final incident = _activeIncident;
    if (incident == null) return false;
    final opened = await alertService.notifyContacts(contacts, incident);
    if (opened) {
      incident.contactsNotified = true;
      incident.contactsNotifiedAt = DateTime.now();
      _persist(incident);
      notifyListeners();
    }
    return opened;
  }

  Future<void> resolveIncident() async {
    final incident = _activeIncident;
    if (incident == null) return;
    _addUpdate(incident, 'Reached a safe place. Incident resolved.', UpdateSource.system);
    await _endIncident(incident, IncidentStatus.resolved);
  }

  Future<void> cancelIncident() async {
    final incident = _activeIncident;
    if (incident == null) return;
    await _endIncident(incident, IncidentStatus.cancelled);
  }

  /// Ends it on this phone straight away. Closing it for guardians carries
  /// on in the background for as long as that takes.
  Future<void> _endIncident(EmergencyIncident incident, IncidentStatus status) async {
    final endedAt = DateTime.now();
    incident.status = status;
    incident.endTime = endedAt;
    _activeIncident = null;
    unawaited(showScreen());
    _clearPinWait();
    unawaited(_sync.end(incident.id, resolved: status == IncidentStatus.resolved, at: endedAt));
    unawaited(_background.stop());
    _locationTimer?.cancel();
    unawaited(_locationSub?.cancel());
    _locationSub = null;
    _endCheckIn();
    stopAmbientMonitoring();
    await _incidentStore.upsert(incident);
    _history = await _incidentStore.load();
    notifyListeners();
  }

  void _persist(EmergencyIncident incident) => unawaited(_incidentStore.upsert(incident));

  /// Recordings, location fixes and network replies can all finish after
  /// this is disposed.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _locationTimer?.cancel();
    _locationSub?.cancel();
    _checkInTimer?.cancel();
    _pinWaitTimer?.cancel();
    _justHidden?.cancel();
    _safePlacesPause?.cancel();
    _ambientMonitoringEnabled = false;
    _endAmbientPause();
    _sync.dispose();
    _voiceCaptureService.dispose();
    super.dispose();
  }
}
