import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/emergency_incident.dart';
import '../models/location_point.dart';
import '../models/threat_type.dart';
import '../models/trusted_contact.dart';
import 'launch_service.dart';

/// Notifies trusted contacts about an active emergency.
///
/// There is no backend/SMS gateway yet, so this prototype uses the
/// device's own SMS composer (via the `sms:` URI scheme) prefilled with
/// the emergency context, latest location and its time — the contact still
/// receives a real text message once the user hits send. [shareSummary]
/// is a fallback for platforms without SMS (e.g. web/desktop demo).
class AlertService {
  /// The link in a text message can't follow her, so it says when she was
  /// there. Plain characters only: others make phones split the message into
  /// more, shorter ones.
  String buildMessage(EmergencyIncident incident) {
    String time(DateTime time) => DateFormat('h:mm a').format(time.toLocal());
    final location = incident.latestLocation;
    final buffer = StringBuffer()
      ..writeln('EMERGENCY ALERT: ${incident.threatType.label}')
      ..writeln(incident.aiSummary.isNotEmpty ? incident.aiSummary : 'Please check on me now.')
      ..writeln('Started at ${time(incident.startTime)}');
    if (location == null) {
      buffer.writeln('My location is not known yet.');
    } else {
      final when = ['My location at ${time(location.timestamp)}', ?roughly(location.accuracy)].join(', ');
      buffer.writeln('$when: ${location.mapsUrl}');
    }
    return buffer.toString();
  }

  Future<bool> notifyContacts(List<TrustedContact> contacts, EmergencyIncident incident) =>
      openSms([for (final contact in contacts) contact.phone], buildMessage(incident));

  Future<void> shareSummary(EmergencyIncident incident) async {
    await Share.share(buildMessage(incident));
  }

  Future<bool> callContact(TrustedContact contact) async {
    final uri = Uri(scheme: 'tel', path: contact.phone);
    if (await canLaunchUrl(uri)) {
      return launchUrl(uri);
    }
    return false;
  }
}
