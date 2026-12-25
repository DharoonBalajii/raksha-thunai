import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/guardian_response.dart';
import '../theme/home_theme.dart';
import 'ui.dart';

/// What one guardian has answered, worded for the person in danger or, with
/// [forOtherGuardians], for the people helping alongside them.
class GuardianAnswerRow extends StatelessWidget {
  final GuardianAnswer answer;
  final bool forOtherGuardians;
  const GuardianAnswerRow(this.answer, {super.key, this.forOtherGuardians = false});

  @override
  Widget build(BuildContext context) {
    final who = answer.name ?? answer.phoneNumber ?? 'Another guardian';
    final (icon, color, title) = switch (answer.response) {
      GuardianResponse.onTheWay => (Icons.directions_run, HomeColors.statusGreen, '$who is on the way'),
      GuardianResponse.seen => (
          Icons.visibility_outlined,
          HomeColors.textSecondary,
          forOtherGuardians ? '$who has seen this' : '$who has seen your SOS',
        ),
      GuardianResponse.safe => (
          Icons.verified_user_outlined,
          HomeColors.textSecondary,
          forOtherGuardians ? '$who says they are safe' : '$who says you are safe',
        ),
      null => (Icons.schedule, HomeColors.textSecondary, '$who has not replied'),
    };
    final time = answer.respondedAt;
    final said = time == null ? null : 'Said at ${DateFormat('h:mm a').format(time.toLocal())}';
    return InfoRow(
      icon: icon,
      iconColor: color,
      title: title,
      detail: answer.response == GuardianResponse.safe && !forOtherGuardians
          ? 'Your SOS stays on until you press “I\'m safe”'
          : said,
    );
  }
}
