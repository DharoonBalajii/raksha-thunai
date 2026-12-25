import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/emergency_incident.dart';
import '../models/threat_type.dart';
import '../providers/emergency_provider.dart';
import '../theme/home_theme.dart';
import '../widgets/incident_timeline.dart';
import '../widgets/ui.dart';

extension on IncidentStatus {
  String get label => switch (this) {
        IncidentStatus.active => 'Not closed',
        IncidentStatus.resolved => 'Safe',
        IncidentStatus.cancelled => 'Cancelled',
      };

  Color get color => switch (this) {
        IncidentStatus.active => HomeColors.sosCrimson,
        IncidentStatus.resolved => HomeColors.statusGreen,
        IncidentStatus.cancelled => HomeColors.textSecondary,
      };
}

String _when(EmergencyIncident incident) =>
    DateFormat("d MMM, h:mm a").format(incident.startTime.toLocal());

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final history = context.watch<EmergencyProvider>().history;

    return Scaffold(
      appBar: AppBar(title: const Text('Activity')),
      body: history.isEmpty
          ? const Notice('No SOS yet. Each one you start is saved here on this phone.')
          : ListView.builder(
              itemCount: history.length,
              itemBuilder: (context, index) {
                final incident = history[index];
                return InfoRow(
                  icon: incident.threatType.icon,
                  title: incident.threatType.label,
                  detail: _when(incident),
                  trailing: Text(incident.status.label, style: HomeText.section(color: incident.status.color)),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => IncidentDetailScreen(incident: incident)),
                  ),
                );
              },
            ),
    );
  }
}

class IncidentDetailScreen extends StatelessWidget {
  final EmergencyIncident incident;
  const IncidentDetailScreen({super.key, required this.incident});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: Text(incident.threatType.label)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          InfoRow(
            title: _when(incident),
            trailing: Text(incident.status.label, style: HomeText.section(color: incident.status.color)),
          ),
          if (incident.aiSummary.isNotEmpty) InfoRow(title: incident.aiSummary),
          const SectionLabel('Timeline'),
          IncidentTimeline(updates: incident.updates),
        ],
      ),
    );
  }
}
