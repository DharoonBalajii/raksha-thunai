import '../models/guardian_alert.dart';
import '../models/guardian_invite.dart';
import '../models/guardian_response.dart';
import 'api_client.dart';

/// Thin client for this app's own backend `/guardian/*` and
/// `/incidents/alerts` routes — guardian linking and live-alert reads.
class GuardianService {
  /// True if they were already connected, so there is nothing to accept.
  Future<bool> inviteGuardian({required String guardianPhoneNumber, String? label}) async {
    final result = await ApiClient.post('/guardian/invite', {
      'guardianPhoneNumber': guardianPhoneNumber,
      if (label != null && label.isNotEmpty) 'label': label,
    });
    return result['status'] == 'ACTIVE';
  }

  Future<List<GuardianRelationshipSummary>> fetchMyRelationships() async {
    final result = await ApiClient.get('/guardian/relationships');
    return (result['relationships'] as List<dynamic>)
        .map((r) => GuardianRelationshipSummary.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Takes effect at once, also during an SOS. The server doesn't tell them.
  Future<void> removeGuardian(String relationshipId) => ApiClient.delete('/guardian/relationships/$relationshipId');

  Future<List<GuardianInvite>> fetchPendingInvites() async {
    final result = await ApiClient.get('/guardian/invites');
    return (result['invites'] as List<dynamic>)
        .map((i) => GuardianInvite.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  Future<void> respondToInvite(String relationshipId, {required bool accept}) async {
    await ApiClient.post('/guardian/invites/$relationshipId/respond', {'accept': accept});
  }

  Future<({List<GuardianAlert> alerts, List<EndedAlert> ended})> fetchAlerts() async {
    final result = await ApiClient.get('/incidents/alerts');
    final now = DateTime.parse(result['now'] as String);
    return (
      alerts: [
        for (final a in result['alerts'] as List<dynamic>)
          GuardianAlert.fromJson(a as Map<String, dynamic>, now: now),
      ],
      ended: [
        for (final e in result['ended'] as List<dynamic>) EndedAlert.fromJson(e as Map<String, dynamic>, now: now),
      ],
    );
  }

  Future<void> respondToAlert(String incidentId, GuardianResponse response) async {
    await ApiClient.patch('/incidents/$incidentId/response', {'response': response.apiValue});
  }
}

final guardianService = GuardianService();
