import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// India's single emergency number (police, fire, ambulance).
const emergencyNumber = '112';

/// Opens the dialer with [number] filled in; the person places the call.
Future<bool> openDialer(String number) => _open(Uri(scheme: 'tel', path: number));

Future<bool> openInMaps(double latitude, double longitude) =>
    _open(Uri.parse('https://www.google.com/maps/search/?api=1&query=$latitude,$longitude'));

/// Opens one message addressed to every number; the person presses send.
Future<bool> openSms(List<String> numbers, String body) {
  final recipients = numbers.map((n) => n.replaceAll(RegExp(r'[^\d+]'), '')).join(',');
  // Not `queryParameters`: that writes spaces as "+", which some SMS apps
  // show as they are.
  final text = Uri.encodeComponent(body);
  return _open(Uri.parse(
    defaultTargetPlatform == TargetPlatform.iOS
        ? 'sms:/open?addresses=$recipients&body=$text'
        : 'sms:$recipients?body=$text',
  ));
}

/// Launches directly instead of asking `canLaunchUrl` first: on Android 11+
/// that answers "no" for any scheme missing from the manifest's queries,
/// which would make a working button do nothing.
Future<bool> _open(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
