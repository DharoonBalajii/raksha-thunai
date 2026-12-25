import 'package:geolocator/geolocator.dart';

enum SafePlaceType { police, hospital, publicPlace }

class SafePlace {
  final String? name;
  final SafePlaceType type;

  /// What it is, in words, such as "Pharmacy".
  final String kind;

  /// Whether it is open now; null if that isn't known.
  final bool? open;
  final double latitude;
  final double longitude;
  final double distanceMeters;

  const SafePlace({
    required this.name,
    required this.type,
    required this.kind,
    required this.open,
    required this.latitude,
    required this.longitude,
    required this.distanceMeters,
  });

  String get title => name ?? kind;

  /// A shop is only called open if its hours are known. The police and
  /// hospitals nearly always are, so for them only an exception is worth
  /// saying.
  String? get detail {
    final state = switch (open) {
      true when type == SafePlaceType.publicPlace => 'open now',
      null when type == SafePlaceType.publicPlace => 'may be closed',
      false => 'may be closed',
      _ => null,
    };
    final text = [if (name != null) kind, ?state].join(', ');
    return text.isEmpty ? null : text[0].toUpperCase() + text.substring(1);
  }

  String get distanceLabel {
    if (distanceMeters < 1000) {
      return '${distanceMeters.round()}m';
    }
    return '${(distanceMeters / 1000).toStringAsFixed(1)}km';
  }

  SafePlace _seenFrom(double fromLatitude, double fromLongitude) => SafePlace(
        name: name,
        type: type,
        kind: kind,
        open: open,
        latitude: latitude,
        longitude: longitude,
        distanceMeters: Geolocator.distanceBetween(fromLatitude, fromLongitude, latitude, longitude),
      );

  /// The same places, nearest first, for someone who is at this position.
  static List<SafePlace> seenFrom(double latitude, double longitude, Iterable<SafePlace> places) =>
      [for (final place in places) place._seenFrom(latitude, longitude)]
        ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));

  /// A short list with the nearest of each type in turn, so that a street
  /// full of clinics can't push the police off it. Shops known to be open go
  /// before others. [places] must be nearest first, and so is the result.
  static List<SafePlace> mix(List<SafePlace> places, int count) {
    final shops = places.where((p) => p.type == SafePlaceType.publicPlace);
    final queues = [
      [...places.where((p) => p.type == SafePlaceType.police)],
      [...places.where((p) => p.type == SafePlaceType.hospital)],
      [...shops.where((p) => p.open == true), ...shops.where((p) => p.open != true)],
    ];
    final chosen = <SafePlace>{};
    for (var turn = 0; chosen.length < count && turn < places.length; turn++) {
      for (final queue in queues) {
        if (turn < queue.length && chosen.length < count) chosen.add(queue[turn]);
      }
    }
    return [...places.where(chosen.contains)];
  }
}
