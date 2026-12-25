import 'guardian_response.dart';
import 'threat_type.dart';

/// A live SOS alert as seen from a Guardian's dashboard — parsed straight
/// from `GET /incidents/alerts`. [threatType] is nullable (via
/// [ThreatTypeX.fromNameOrNull]) because the backend stores whatever
/// classification string the reporting device sent, which may not (yet)
/// match a value this build of the app recognizes.
class GuardianAlert {
  final String incidentId;
  final ThreatType? threatType;
  final String? aiSummary;
  final double? latitude;
  final double? longitude;
  final DateTime? locationAt;

  /// How far out the position may be, in meters.
  final double? locationAccuracy;
  final int? batteryPercent;
  final String protectedPhoneNumber;
  final String? protectedDisplayName;
  final DateTime createdAt;

  /// When the server last heard from the phone that started this SOS.
  final DateTime lastContactAt;

  /// How long that phone had been silent when the server sent this. Kept
  /// apart from [lastContactAt] so that this phone losing its own connection
  /// is never mistaken for the other one going quiet.
  final Duration silence;

  final GuardianResponse? myResponse;
  final List<GuardianAnswer> others;

  const GuardianAlert({
    required this.incidentId,
    required this.threatType,
    required this.aiSummary,
    required this.latitude,
    required this.longitude,
    required this.locationAt,
    required this.locationAccuracy,
    required this.batteryPercent,
    required this.protectedPhoneNumber,
    required this.protectedDisplayName,
    required this.createdAt,
    required this.lastContactAt,
    required this.silence,
    required this.myResponse,
    required this.others,
  });

  bool get hasLocation => latitude != null && longitude != null;
  String get who => protectedDisplayName ?? protectedPhoneNumber;

  /// The phone reports in every 15 seconds, so this is several missed.
  bool get phoneIsSilent => silence > const Duration(minutes: 1);

  /// Nobody ended it, and by now her app wouldn't pick it up again either.
  /// Never hidden, but no longer shown as something happening right now.
  bool get wasNeverEnded => silence > const Duration(hours: 12);

  bool get isSetAside => myResponse == GuardianResponse.safe;

  /// [now] is the server's time. Every other time is converted to this
  /// phone's clock, which may be wrong, so that "2 min ago" is still right.
  factory GuardianAlert.fromJson(Map<String, dynamic> json, {required DateTime now}) {
    DateTime? local(String key) => toThisPhonesClock(json[key] as String?, now);
    return GuardianAlert(
      incidentId: json['incidentId'] as String,
      threatType: ThreatTypeX.fromNameOrNull(json['threatType'] as String?),
      aiSummary: json['aiSummary'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      locationAt: local('locationAt'),
      locationAccuracy: (json['locationAccuracy'] as num?)?.toDouble(),
      batteryPercent: json['batteryPercent'] as int?,
      protectedPhoneNumber: json['protectedPhoneNumber'] as String,
      protectedDisplayName: json['protectedDisplayName'] as String?,
      createdAt: local('createdAt')!,
      lastContactAt: local('lastContactAt')!,
      silence: now.difference(DateTime.parse(json['lastContactAt'] as String)),
      myResponse: GuardianResponse.fromApi(json['myResponse']),
      others: [
        for (final other in json['otherResponses'] as List<dynamic>)
          GuardianAnswer.fromJson(other as Map<String, dynamic>),
      ],
    );
  }

  GuardianAlert answered(GuardianResponse response) => GuardianAlert(
        incidentId: incidentId,
        threatType: threatType,
        aiSummary: aiSummary,
        latitude: latitude,
        longitude: longitude,
        locationAt: locationAt,
        locationAccuracy: locationAccuracy,
        batteryPercent: batteryPercent,
        protectedPhoneNumber: protectedPhoneNumber,
        protectedDisplayName: protectedDisplayName,
        createdAt: createdAt,
        lastContactAt: lastContactAt,
        silence: silence,
        myResponse: response,
        others: others,
      );
}

/// An SOS that its owner ended in the last few hours.
class EndedAlert {
  final String incidentId;
  final String who;
  final String phoneNumber;
  final bool cancelled;
  final DateTime endedAt;

  const EndedAlert({
    required this.incidentId,
    required this.who,
    required this.phoneNumber,
    required this.cancelled,
    required this.endedAt,
  });

  factory EndedAlert.fromJson(Map<String, dynamic> json, {required DateTime now}) => EndedAlert(
        incidentId: json['incidentId'] as String,
        who: json['protectedDisplayName'] as String? ?? json['protectedPhoneNumber'] as String,
        phoneNumber: json['protectedPhoneNumber'] as String,
        cancelled: json['status'] == 'CANCELLED',
        endedAt: toThisPhonesClock(json['endedAt'] as String?, now)!,
      );
}

DateTime? toThisPhonesClock(String? time, DateTime serverNow) =>
    time == null ? null : DateTime.now().subtract(serverNow.difference(DateTime.parse(time)));
