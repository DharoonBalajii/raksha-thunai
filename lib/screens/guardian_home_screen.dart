import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/guardian_alert.dart';
import '../models/guardian_response.dart';
import '../models/location_point.dart';
import '../models/threat_type.dart';
import '../providers/auth_provider.dart';
import '../providers/guardian_provider.dart';
import '../services/api_client.dart';
import '../services/launch_service.dart';
import '../theme/home_theme.dart';
import '../widgets/guardian_answer_row.dart';
import '../widgets/location_block.dart';
import '../widgets/ui.dart';

/// The Guardian's live dashboard: pending invitations from people who've
/// added this account to their Safety Circle, and every active SOS alert
/// from a protected user this account has an ACTIVE relationship with.
///
/// Refreshes on a short poll (see [GuardianProvider]) rather than a
/// Supabase Realtime subscription — Realtime isn't turned on for this
/// project yet. Nothing here is fabricated: an empty list reads "No active
/// alerts", never a placeholder incident.
class GuardianHomeScreen extends StatefulWidget {
  const GuardianHomeScreen({super.key});

  @override
  State<GuardianHomeScreen> createState() => _GuardianHomeScreenState();
}

class _GuardianHomeScreenState extends State<GuardianHomeScreen> {
  late final GuardianProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = GuardianProvider()..start();
  }

  @override
  void dispose() {
    _provider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<GuardianProvider>.value(
      value: _provider,
      child: const _GuardianDashboardBody(),
    );
  }
}

/// Runs a server action and says so if it fails, instead of leaving the
/// guardian thinking it went through.
Future<void> _attempt(BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    showMessage(
      context,
      error is ApiException && error.statusCode == 409
          ? error.message
          : "That didn't go through. Check your connection and try again.",
    );
  }
}

String _time(DateTime time) {
  final today = DateUtils.isSameDay(time, DateTime.now());
  return DateFormat(today ? 'h:mm a' : 'd MMM, h:mm a').format(time);
}

String _people(int count) => count == 1 ? '1 person' : '$count people';

class _GuardianDashboardBody extends StatelessWidget {
  const _GuardianDashboardBody();

  Future<void> _signOut(BuildContext context) async {
    final auth = context.read<AuthProvider>();
    final confirmed = await confirmAction(
      context,
      title: 'Sign out?',
      message: 'You will stop seeing SOS alerts on this phone.',
      confirmLabel: 'Sign out',
    );
    if (confirmed) await auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final guardian = context.watch<GuardianProvider>();
    final open = guardian.alerts.where((a) => !a.isSetAside);
    final urgent = [...open.where((a) => !a.wasNeverEnded)];
    final neverEnded = [...open.where((a) => a.wasNeverEnded)];
    final setAside = [...guardian.alerts.where((a) => a.isSetAside)];
    final checkedAt = guardian.checkedAt;

    // "No one needs help" is a promise, so it is only made when the server
    // has just said so.
    final heading = urgent.isNotEmpty
        ? '${_people(urgent.length)} ${urgent.length == 1 ? 'needs' : 'need'} help'
        : !guardian.connected
            ? 'Not connected'
            : guardian.loading
                ? 'Checking for alerts'
                : neverEnded.isNotEmpty
                    ? 'Lost contact with ${_people(neverEnded.length)}'
                    : setAside.isNotEmpty
                        ? 'No new alerts'
                        : 'No one needs help';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Raksha Thunai'),
        actions: [
          TextButton(onPressed: () => _signOut(context), child: const Text('Sign out')),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        color: HomeColors.brandIndigo,
        onRefresh: guardian.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 0),
              child: Text(
                heading,
                style: HomeText.headline(
                  color: urgent.isNotEmpty || !guardian.connected ? HomeColors.sosCrimson : HomeColors.textPrimary,
                ),
              ),
            ),
            if (!guardian.connected)
              Notice(
                checkedAt == null
                    ? "Alerts can't reach you right now. Retrying every few seconds."
                    : 'No connection since ${_time(checkedAt)}, so this may be out of date. Retrying every few seconds.',
                color: HomeColors.sosCrimson,
              )
            else if (guardian.alerts.isEmpty)
              const Notice('An SOS from someone you look after appears here within seconds. Keep the app open.'),
            for (final alert in [...urgent, ...neverEnded]) _Alert(key: ValueKey(alert.incidentId), alert: alert),
            for (final alert in setAside) _SetAside(key: ValueKey(alert.incidentId), alert: alert),
            if (guardian.ended.isNotEmpty) const SectionLabel('Ended'),
            for (final ended in guardian.ended)
              InfoRow(
                title: ended.who,
                detail: ended.cancelled
                    ? 'Cancelled the SOS at ${_time(ended.endedAt)}'
                    : 'Said they are safe at ${_time(ended.endedAt)}',
                trailing: TextButton(
                  onPressed: () => openDialer(ended.phoneNumber),
                  child: const Text('Call'),
                ),
              ),
            if (guardian.invites.isNotEmpty) const SectionLabel('Invitations'),
            for (final invite in guardian.invites)
              InfoRow(
                title: invite.protectedPhoneNumber,
                detail: invite.label?.isNotEmpty == true
                    ? 'Wants you as a guardian, named “${invite.label}”'
                    : 'Wants you as a guardian',
                trailing: Row(
                  children: [
                    TextButton(
                      onPressed: () => _attempt(
                        context,
                        () => guardian.respondToInvite(invite.relationshipId, accept: false),
                      ),
                      child: const Text('Decline'),
                    ),
                    FilledButton(
                      onPressed: () => _attempt(
                        context,
                        () => guardian.respondToInvite(invite.relationshipId, accept: true),
                      ),
                      child: const Text('Accept'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// An SOS this guardian has said is fine, but which is still on.
class _SetAside extends StatelessWidget {
  final GuardianAlert alert;
  const _SetAside({super.key, required this.alert});

  @override
  Widget build(BuildContext context) {
    final guardian = context.read<GuardianProvider>();
    return InfoRow(
      icon: Icons.verified_user_outlined,
      title: alert.who,
      detail: 'You said they are safe, but their SOS is still on. You will see it again if they send a new message.',
      trailing: TextButton(
        onPressed: () => _attempt(context, () => guardian.respond(alert.incidentId, GuardianResponse.seen)),
        child: const Text('Undo'),
      ),
    );
  }
}

class _Alert extends StatelessWidget {
  final GuardianAlert alert;
  const _Alert({super.key, required this.alert});

  String _ago(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} h ago';
    return '${diff.inDays} d ago';
  }

  Future<void> _saySafe(BuildContext context) async {
    final guardian = context.read<GuardianProvider>();
    final confirmed = await confirmAction(
      context,
      title: 'Are they safe?',
      message: 'Only say so if you have spoken to them. The SOS stays on for the other guardians until they end it.',
      confirmLabel: 'Yes, they are safe',
      confirmColor: HomeColors.statusGreen,
    );
    if (confirmed && context.mounted) {
      await _attempt(context, () => guardian.respond(alert.incidentId, GuardianResponse.safe));
    }
  }

  @override
  Widget build(BuildContext context) {
    final guardian = context.read<GuardianProvider>();
    final locatedAt = alert.locationAt;
    final summary = alert.aiSummary;
    final coming = alert.myResponse == GuardianResponse.onTheWay;
    void answer(GuardianResponse response) =>
        _attempt(context, () => guardian.respond(alert.incidentId, response));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 16),
          color: alert.wasNeverEnded ? HomeColors.textPrimary : HomeColors.sosCrimson,
          padding: const EdgeInsets.symmetric(horizontal: pageMargin, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(alert.who, style: HomeText.title(color: Colors.white)),
              Text(
                '${alert.threatType?.label ?? 'Emergency'}, ${_ago(alert.createdAt)}',
                style: HomeText.body(color: Colors.white),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 14, pageMargin, 6),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => openDialer(alert.protectedPhoneNumber),
                  icon: const Icon(Icons.call, size: 20),
                  label: const Text('Call'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: alert.hasLocation ? () => openInMaps(alert.latitude!, alert.longitude!) : null,
                  icon: const Icon(Icons.directions, size: 20),
                  label: const Text('Directions'),
                ),
              ),
            ],
          ),
        ),
        if (alert.phoneIsSilent)
          InfoRow(
            icon: Icons.phonelink_erase,
            iconColor: HomeColors.sosCrimson,
            title: 'No contact with their phone since ${_time(alert.lastContactAt)}',
            detail: 'It may be off or out of signal. What you see below is the last it sent',
          ),
        for (final other in alert.others) GuardianAnswerRow(other, forOtherGuardians: true),
        if (alert.hasLocation)
          LocationBlock(
            latitude: alert.latitude!,
            longitude: alert.longitude!,
            detail: [
              locatedAt == null ? 'Last known location' : 'Updated ${_ago(locatedAt)}',
              ?roughly(alert.locationAccuracy),
            ].join(', '),
          )
        else
          const InfoRow(icon: Icons.location_off_outlined, title: 'No location yet'),
        if (summary != null && summary.isNotEmpty) InfoRow(icon: Icons.notes, title: summary),
        if (alert.batteryPercent != null)
          InfoRow(
            icon: Icons.battery_std,
            iconColor: alert.batteryPercent! <= 15 ? HomeColors.sosCrimson : HomeColors.textSecondary,
            title: 'Phone battery ${alert.batteryPercent}%',
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 14, pageMargin, 0),
          child: Row(
            children: [
              Expanded(
                child: alert.myResponse == GuardianResponse.seen
                    ? const _Chosen('Seen')
                    : OutlinedButton(
                        onPressed: () => answer(GuardianResponse.seen),
                        child: Text(coming ? "I can't come" : "I've seen it"),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: coming
                    ? const _Chosen('On the way')
                    : OutlinedButton(
                        onPressed: () => answer(GuardianResponse.onTheWay),
                        child: const Text("I'm on my way"),
                      ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 10, pageMargin, 0),
          child: OutlinedButton(onPressed: () => _saySafe(context), child: const Text('They are safe')),
        ),
      ],
    );
  }
}

/// The answer this guardian has given: clearly set, not merely greyed out.
class _Chosen extends StatelessWidget {
  final String label;
  const _Chosen(this.label);

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        disabledForegroundColor: HomeColors.statusGreen,
        side: const BorderSide(color: HomeColors.statusGreen),
      ),
      onPressed: null,
      icon: const Icon(Icons.check, size: 20),
      label: Text(label),
    );
  }
}
