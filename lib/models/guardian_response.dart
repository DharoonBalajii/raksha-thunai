/// What a guardian has said about an SOS. Each speaks only for themselves,
/// and none of these ends it: only the person who started it can.
enum GuardianResponse {
  seen('SEEN'),
  onTheWay('ON_THE_WAY'),
  safe('SAFE');

  const GuardianResponse(this.apiValue);
  final String apiValue;

  static GuardianResponse? fromApi(Object? value) => values.where((r) => r.apiValue == value).firstOrNull;
}

/// One guardian linked to an SOS, and their answer if they have given one.
class GuardianAnswer {
  /// What the protected person calls them, e.g. "Amma".
  final String? name;

  /// Only known to the protected person, never to other guardians.
  final String? phoneNumber;
  final GuardianResponse? response;
  final DateTime? respondedAt;

  const GuardianAnswer({this.name, this.phoneNumber, this.response, this.respondedAt});

  factory GuardianAnswer.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?)?.trim() ?? '';
    return GuardianAnswer(
      name: name.isEmpty ? null : name,
      phoneNumber: json['phoneNumber'] as String?,
      response: GuardianResponse.fromApi(json['response']),
      respondedAt: DateTime.tryParse(json['respondedAt'] as String? ?? ''),
    );
  }
}
