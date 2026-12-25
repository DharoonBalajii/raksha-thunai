/// Says how far out a position may be, once that is more than a glance
/// around would settle: "within about 800 m".
String? roughly(double? accuracy) {
  if (accuracy == null || accuracy <= _exactEnough) return null;
  final distance = accuracy < 950 ? '${(accuracy / 100).round()}00 m' : '${(accuracy / 1000).toStringAsFixed(1)} km';
  return 'within about $distance';
}

const _exactEnough = 100.0;

class LocationPoint {
  final double latitude;
  final double longitude;

  /// How far out it may be, in meters.
  final double? accuracy;
  final DateTime timestamp;

  const LocationPoint({
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.accuracy,
  });

  /// Whether this should replace [last]. A rough position only does once she
  /// could have gone farther than it is out, at the speed of a car in town.
  bool isBetterThan(LocationPoint last) {
    final mine = accuracy, before = last.accuracy;
    if (mine == null || before == null || mine <= _exactEnough) return true;
    const metersPerSecond = 15;
    return mine <= before + timestamp.difference(last.timestamp).inSeconds * metersPerSecond;
  }

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        'accuracy': accuracy,
        'timestamp': timestamp.toIso8601String(),
      };

  factory LocationPoint.fromJson(Map<String, dynamic> json) => LocationPoint(
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        accuracy: (json['accuracy'] as num?)?.toDouble(),
        timestamp: DateTime.parse(json['timestamp'] as String),
      );

  String get mapsUrl =>
      'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';
}
