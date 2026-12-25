import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/emergency_incident.dart';

/// On-device persistence for the incident history list. A hackathon-scope
/// stand-in for the real "Emergency Backend" incident-records service.
class IncidentStore {
  static const _prefKey = 'incident_history';

  Future<List<EmergencyIncident>> load() async => _read(await SharedPreferences.getInstance());

  /// Skips entries it can't read: damaged history must never stop an SOS
  /// from being saved or ended.
  List<EmergencyIncident> _read(SharedPreferences prefs) {
    final incidents = <EmergencyIncident>[];
    try {
      for (final entry in jsonDecode(prefs.getString(_prefKey) ?? '[]') as List<dynamic>) {
        try {
          incidents.add(EmergencyIncident.fromJson(entry as Map<String, dynamic>));
        } catch (_) {}
      }
    } catch (_) {}
    return incidents..sort((a, b) => b.startTime.compareTo(a.startTime));
  }

  /// Forgets every incident, except [live] if there is one.
  Future<void> clear({EmergencyIncident? live}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefKey);
    if (live != null) await upsert(live);
  }

  Future<void> upsert(EmergencyIncident incident) async {
    final prefs = await SharedPreferences.getInstance();
    // Nothing is awaited between reading and writing, so two saves at once
    // can't undo each other.
    final incidents = _read(prefs)..removeWhere((i) => i.id == incident.id);
    await prefs.setString(_prefKey, jsonEncode([...incidents, incident].map((i) => i.toJson()).toList()));
  }
}
