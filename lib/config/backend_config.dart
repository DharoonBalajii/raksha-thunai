import 'package:flutter/foundation.dart';

/// Base URL for the Raksha Thunai backend (auth + AI proxy). The backend
/// holds every real secret (such as the Sarvam key) — the app itself never stores or
/// sends an API key.
///
/// A release build talks to the live server. A debug build talks to one on
/// this computer: `10.0.2.2` is the Android emulator's name for the computer
/// it runs on. Either can be changed for one build:
/// `flutter run --dart-define=BACKEND_URL=http://192.168.1.5:4000`
const backendBaseUrl = String.fromEnvironment(
  'BACKEND_URL',
  defaultValue: kReleaseMode ? 'https://raksha.dharoonbalajii.space' : 'http://10.0.2.2:4000',
);
