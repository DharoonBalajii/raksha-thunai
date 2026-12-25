import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/safe_place.dart';
import 'opening_hours.dart';

/// What a search found, nearest first. Not [complete] if looking farther away
/// for the police or a hospital failed, so there may be one after all.
typedef NearbyPlaces = ({List<SafePlace> places, bool complete});

/// Finds nearby police stations, hospitals and shops using the free
/// OpenStreetMap Overpass API (no API key required). This feeds a live
/// emergency screen, so it must never invent a "Police Station (approx.)" at
/// a fabricated distance, or say nothing is there when it couldn't look.
class SafeZoneService {
  static const _overpassUrl = 'https://overpass-api.de/api/interpreter';

  static const _nearby = 2000;
  static const _farther = 10000;
  static const _shopsNearby = 800;

  /// About how long it takes to walk to a shop, which is no use if it closes
  /// on the way.
  static const _timeToGetThere = Duration(minutes: 15);

  static const _kinds = {
    'police': (SafePlaceType.police, 'Police station'),
    'hospital': (SafePlaceType.hospital, 'Hospital'),
    'pharmacy': (SafePlaceType.publicPlace, 'Pharmacy'),
    'supermarket': (SafePlaceType.publicPlace, 'Supermarket'),
  };

  /// Leaves out places known to be closed. Null if the search itself failed,
  /// which is not the same as finding nothing.
  Future<NearbyPlaces?> findNearbySafePlaces({
    required double latitude,
    required double longitude,
    DateTime? now,
  }) async {
    final time = now ?? DateTime.now();
    String within(int meters, String key, String value) =>
        'nwr["$key"="$value"](around:$meters,$latitude,$longitude);';

    final close = await _search([
      within(_nearby, 'amenity', 'police'),
      within(_nearby, 'amenity', 'hospital'),
      within(_shopsNearby, 'shop', 'supermarket'),
      within(_shopsNearby, 'amenity', 'pharmacy'),
    ], time);
    if (close == null) return null;

    // Outside a city the nearest station can be much farther away. Asked
    // separately, because in a city that would be hundreds of places.
    final missing = [
      if (!close.any((p) => p.type == SafePlaceType.police)) within(_farther, 'amenity', 'police'),
      if (!close.any((p) => p.type == SafePlaceType.hospital)) within(_farther, 'amenity', 'hospital'),
    ];
    final far = missing.isEmpty ? const <SafePlace>[] : await _search(missing, time);
    if (far == null && close.isEmpty) return null;
    return (places: SafePlace.seenFrom(latitude, longitude, [...close, ...?far]), complete: far != null);
  }

  /// Tries twice. The service has several servers, and when one is broken the
  /// next request usually reaches another.
  Future<List<SafePlace>?> _search(List<String> filters, DateTime time) async =>
      await _searchOnce(filters, time) ?? await _searchOnce(filters, time);

  /// Has no limit on the number of results: the server would apply it in an
  /// order of its own, and leave out the nearest ones.
  Future<List<SafePlace>?> _searchOnce(List<String> filters, DateTime time) async {
    try {
      final response = await http
          .post(
            Uri.parse(_overpassUrl),
            // Overpass answers 406 to Dart's default User-Agent.
            headers: {'User-Agent': 'nearby-help/1.0'},
            body: {'data': '[out:json][timeout:5];(${filters.join()});out center tags;'},
          )
          // A working server answers within a second.
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      // It reports running out of time like this, with a normal status.
      if ((body['remark'] as String? ?? '').contains('error')) return null;
      return [for (final element in body['elements'] as List<dynamic>) ?_place(element as Map<String, dynamic>, time)];
    } catch (error) {
      debugPrint('Nearby places search failed: $error');
      return null;
    }
  }

  static SafePlace? _place(Map<String, dynamic> element, DateTime time) {
    final tags = element['tags'] as Map<String, dynamic>? ?? const {};
    final kind = _kinds[tags['amenity']] ?? _kinds[tags['shop']];
    // A building or an area has its position under "center".
    final position = element['center'] as Map<String, dynamic>? ?? element;
    final latitude = (position['lat'] as num?)?.toDouble();
    final longitude = (position['lon'] as num?)?.toDouble();
    if (kind == null || latitude == null || longitude == null) return null;

    final open = _isOpen(tags, time);
    // The police stay on the list whatever a map says about their hours.
    if (open == false && kind.$1 != SafePlaceType.police) return null;
    return SafePlace(
      name: (tags['name'] ?? tags['name:en']) as String?,
      type: kind.$1,
      kind: kind.$2,
      open: open,
      latitude: latitude,
      longitude: longitude,
      distanceMeters: 0,
    );
  }

  static bool? _isOpen(Map<String, dynamic> tags, DateTime time) {
    if (tags['emergency'] == 'yes') return true;
    final hours = tags['opening_hours'] as String?;
    if (hours == null) return null;
    final now = isOpen(hours, time);
    return now == true ? isOpen(hours, time.add(_timeToGetThere)) : now;
  }
}
