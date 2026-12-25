import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../models/location_point.dart';

class LocationService {
  /// On Android this uses the system's own location provider. The default,
  /// Google Play Services, can put a "Location accuracy" dialog on top of
  /// the app, and nothing may cover a live SOS screen.
  static LocationSettings _settings({Duration? timeLimit, int distanceFilter = 0}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
        timeLimit: timeLimit,
        forceLocationManager: true,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      // Keeps going during an SOS when the app is not on screen; iOS shows
      // its own indicator for that.
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
        timeLimit: timeLimit,
        allowBackgroundLocationUpdates: true,
      );
    }
    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilter,
      timeLimit: timeLimit,
    );
  }

  Future<bool> ensurePermission() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return false;
      }
      return permission == LocationPermission.always ||
          permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Cheap status check for display purposes — checks the OS service and
  /// existing permission grant without prompting, unlike [ensurePermission].
  Future<bool> isActive() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;
      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.always || permission == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// The phone's cached position, available instantly, but only if it is
  /// fresh enough to send someone to.
  Future<LocationPoint?> getRecentLocation({Duration maxAge = const Duration(minutes: 2)}) async {
    try {
      final position = await Geolocator.getLastKnownPosition(
        forceAndroidLocationManager: defaultTargetPlatform == TargetPlatform.android,
      );
      if (position == null) return null;
      // One from the future means this phone's clock is behind, so there is
      // no telling how old it is.
      if (DateTime.now().difference(position.timestamp).abs() > maxAge) return null;
      return LocationPoint(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracy: position.accuracy,
        timestamp: position.timestamp,
      );
    } catch (_) {
      return null;
    }
  }

  Future<LocationPoint?> getCurrentLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return null;

      final hasPermission = await ensurePermission();
      if (!hasPermission) return null;

      final best = _bestPosition();
      final rough = _networkPosition();
      return await best.timeout(_headStart, onTimeout: () async => await rough ?? await best) ?? await rough;
    } catch (_) {
      return null;
    }
  }

  /// How long GPS has to itself before a rough position is good enough.
  static const _headStart = Duration(seconds: 4);

  Future<LocationPoint?> _bestPosition() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: _settings(timeLimit: const Duration(seconds: 12)),
      );
      return LocationPoint(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracy: position.accuracy,
        timestamp: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  static const _network = MethodChannel('raksha_thunai/network_location');

  /// From Wi-Fi and mobile masts. Null except on Android 11 and older, the
  /// only ones that need it; see NetworkLocation.kt.
  Future<LocationPoint?> _networkPosition() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final position = await _network.invokeMapMethod<String, double>('get');
      if (position == null) return null;
      return LocationPoint(
        latitude: position['latitude']!,
        longitude: position['longitude']!,
        accuracy: position['accuracy'],
        timestamp: DateTime.now(),
      );
    } catch (error) {
      debugPrint('No position from the network: $error');
      return null;
    }
  }

  /// Never throws: permission/service errors are swallowed so a denied or
  /// unsupported location API (e.g. a sandboxed browser) can't crash an
  /// active emergency session — it just means no live trail is recorded.
  Stream<LocationPoint> watchLocation() {
    return Geolocator.getPositionStream(locationSettings: _settings(distanceFilter: 15))
        .map(
          (position) => LocationPoint(
            latitude: position.latitude,
            longitude: position.longitude,
            accuracy: position.accuracy,
            timestamp: DateTime.now(),
          ),
        )
        .handleError((_) {});
  }
}
