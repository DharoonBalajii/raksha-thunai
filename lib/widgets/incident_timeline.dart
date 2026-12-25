import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/incident_update.dart';
import '../theme/home_theme.dart';
import 'ui.dart';

/// What has been reported so far, newest first.
class IncidentTimeline extends StatelessWidget {
  final List<IncidentUpdate> updates;

  /// Leaves out what the phone overheard. During an SOS, the person it is
  /// about may be the one looking at the screen.
  final bool hideHeard;

  const IncidentTimeline({super.key, required this.updates, this.hideHeard = false});

  String _text(IncidentUpdate update) => hideHeard && update.source == UpdateSource.ambient
      ? 'The phone heard something worrying. What it was is hidden here to keep you safe.'
      : update.text;

  @override
  Widget build(BuildContext context) {
    if (updates.isEmpty) return const Notice('No updates yet.');

    return Column(
      children: [
        for (final update in updates.reversed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: pageMargin, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 76,
                  child: Text(
                    DateFormat('h:mm a').format(update.timestamp.toLocal()),
                    style: HomeText.body().copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
                Expanded(child: Text(_text(update), style: HomeText.body(color: HomeColors.textPrimary))),
              ],
            ),
          ),
      ],
    );
  }
}
