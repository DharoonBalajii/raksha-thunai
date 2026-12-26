import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/emergency_incident.dart';
import '../models/location_point.dart';
import '../models/safe_place.dart';
import '../models/threat_level.dart';
import '../models/threat_type.dart';
import '../providers/contacts_provider.dart';
import '../providers/emergency_provider.dart';
import '../services/hidden_screen_service.dart';
import '../services/launch_service.dart';
import '../services/pin_service.dart';
import '../theme/home_theme.dart';
import '../widgets/guardian_answer_row.dart';
import '../widgets/incident_timeline.dart';
import '../widgets/location_block.dart';
import '../widgets/pin.dart';
import '../widgets/safe_place_row.dart';
import '../widgets/ui.dart';
import 'contacts_screen.dart';

/// Starts an SOS if none is live and shows it in the same frame. Nothing
/// here is awaited, so no permission, GPS or network delay can hold it up.
/// If the SOS screen is already open, goes back to it.
void openEmergency(NavigatorState navigator, {ThreatType? type}) {
  final emergency = navigator.context.read<EmergencyProvider>();
  if (!emergency.hasActiveIncident) {
    unawaited(type == null ? emergency.triggerVoiceSOS() : emergency.triggerSilentSOS(type));
  }
  final open = _openRoute;
  if (open != null && open.isActive && open.navigator == navigator) {
    navigator.popUntil((route) => route == open);
    return;
  }
  navigator.push(_openRoute = PageRouteBuilder<void>(
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => const EmergencyActiveScreen(),
  ));
}

Route<void>? _openRoute;

String _time(DateTime time) => DateFormat('h:mm a').format(time.toLocal());

class EmergencyActiveScreen extends StatelessWidget {
  const EmergencyActiveScreen({super.key});

  Future<void> _end(BuildContext context, {required bool resolved}) async {
    final emergency = context.read<EmergencyProvider>();
    final navigator = Navigator.of(context);
    final title = resolved ? 'Are you safe now?' : 'Cancel this SOS?';
    final message = resolved
        ? 'This ends the SOS and stops sharing your location.'
        : 'Only cancel if it was started by mistake.';
    final confirmLabel = resolved ? "Yes, I'm safe" : 'Cancel SOS';
    final confirmColor = resolved ? HomeColors.statusGreen : HomeColors.sosCrimson;

    final bool confirmed;
    if (emergency.pinNotNeeded) {
      confirmed = await confirmAction(
        context,
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        confirmColor: confirmColor,
      );
    } else {
      final from = emergency.endsWithoutPinFrom;
      confirmed = await confirmWithPin(
        context,
        title: title,
        message: from == null ? message : '$message Without the PIN, you can do this from ${_time(from)}.',
        confirmLabel: confirmLabel,
        confirmColor: confirmColor,
        onForgot: from == null ? () => _forgotPin(context) : null,
      );
    }
    if (!confirmed) return;
    navigator.pop();
    await (resolved ? emergency.resolveIncident() : emergency.cancelIncident());
  }

  Future<void> _forgotPin(BuildContext context) async {
    final emergency = context.read<EmergencyProvider>();
    final minutes = EmergencyProvider.forgottenPinWait.inMinutes;
    final confirmed = await confirmAction(
      context,
      title: 'Forgot your PIN?',
      message: 'In $minutes minutes you can end the SOS without it. Until then it stays on. '
          'Your guardians will be told, in case it is not you asking.',
      confirmLabel: 'Start the wait',
    );
    if (confirmed) emergency.forgotPin();
  }

  @override
  Widget build(BuildContext context) {
    final emergency = context.watch<EmergencyProvider>();
    final incident = emergency.activeIncident;

    if (incident == null) {
      return Scaffold(appBar: AppBar(), body: const Notice('This SOS has ended.'));
    }

    final started = _time(incident.startTime);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: HomeColors.sosCrimson,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        titleSpacing: 0,
        toolbarHeight: 68,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SOS is active', style: HomeText.title(color: Colors.white)),
            Text(
              incident.threatType == ThreatType.unknown
                  ? 'Started $started'
                  : '${incident.threatType.label}, started $started',
              style: HomeText.caption(color: Colors.white),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (emergency.pendingCheckIn != null) _CheckIn(emergency: emergency),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                _PrimaryActions(emergency: emergency),
                _Status(emergency: emergency, incident: incident),
                const SectionLabel('Say what is happening'),
                _ReportInput(emergency: emergency),
                _SafePlaces(emergency: emergency),
                const SectionLabel('Timeline'),
                IncidentTimeline(updates: incident.updates, hideHeard: true),
              ],
            ),
          ),
          const Divider(),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 12, pageMargin, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _end(context, resolved: false),
                      child: const Text('Cancel SOS'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: HomeColors.statusGreen),
                      onPressed: () => _end(context, resolved: true),
                      child: const Text("I'm safe"),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pinned above the scroll area so it can't be missed or scrolled past.
class _CheckIn extends StatelessWidget {
  final EmergencyProvider emergency;
  const _CheckIn({required this.emergency});

  Future<void> _answer(BuildContext context) async {
    if (await pinService.isSet()) {
      if (!context.mounted) return;
      final hers = await askPin(context, title: 'Are you okay?', message: 'Enter your PIN, so we know it is you.');
      if (!hers) return;
    }
    await emergency.confirmSafeFromCheckIn();
  }

  /// Doesn't say what was heard: whoever said it may be looking.
  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: HomeColors.textPrimary,
      padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Are you okay?', style: HomeText.headline(color: Colors.white)),
          const SizedBox(height: 4),
          Text(
            'With no answer in ${emergency.checkInSecondsRemaining} seconds, '
            'a message to your contacts will open.',
            style: HomeText.body(color: Colors.white),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: HomeColors.statusGreen),
              onPressed: () => _answer(context),
              child: const Text("I'm okay"),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryActions extends StatelessWidget {
  final EmergencyProvider emergency;
  const _PrimaryActions({required this.emergency});

  @override
  Widget build(BuildContext context) {
    final contacts = context.watch<ContactsProvider>().contacts;
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CallEmergencyButton(filled: true),
          const SizedBox(height: 10),
          if (contacts.isEmpty)
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ContactsScreen()),
              ),
              icon: const Icon(Icons.person_add_alt_1, size: 20),
              label: const Text('Add someone to message'),
            )
          else
            FilledButton.icon(
              onPressed: () async {
                final opened = await emergency.notifyAllContacts(contacts);
                if (!opened && context.mounted) {
                  showMessage(context, "Couldn't open a message on this phone. Call $emergencyNumber.");
                }
              },
              icon: const Icon(Icons.sms_outlined, size: 20),
              label: Text(contacts.length == 1 ? 'Message ${contacts.first.name}' : 'Message all contacts'),
            ),
        ],
      ),
    );
  }
}

/// What is and isn't working, in words. A failure is always shown as one:
/// believing help is on its way when it isn't is the worst outcome here.
class _Status extends StatelessWidget {
  final EmergencyProvider emergency;
  final EmergencyIncident incident;
  const _Status({required this.emergency, required this.incident});

  @override
  Widget build(BuildContext context) {
    final location = incident.latestLocation;
    final assessment = emergency.latestAmbientAssessment;
    // Null means nothing has been judged yet, which must never read as "safe".
    final level = assessment?.analyzed == true ? assessment!.level : null;
    final listening = emergency.isAmbientMonitoringEnabled;
    final guardians = emergency.guardians;
    final answers = [...?guardians?.where((g) => g.response != null)];

    return Column(
      children: [
        if (location != null)
          LocationBlock(
            latitude: location.latitude,
            longitude: location.longitude,
            detail: ['Your location at ${_time(location.timestamp)}', ?roughly(location.accuracy)].join(', '),
          )
        else
          InfoRow(
            icon: emergency.isLocating ? Icons.location_searching : Icons.location_off_outlined,
            iconColor: emergency.isLocating ? HomeColors.textSecondary : HomeColors.sosCrimson,
            title: emergency.isLocating ? 'Finding your location' : 'Location not found',
            detail: emergency.isLocating ? null : 'Turn on location, then try again',
            onTap: emergency.isLocating ? null : emergency.retryLocation,
            trailing: emergency.isLocating
                ? null
                : Text('Try again', style: HomeText.button(color: HomeColors.brandIndigo)),
          ),
        switch (emergency.guardianReport) {
          GuardianReportState.sent || GuardianReportState.delayed when guardians != null && guardians.isEmpty =>
            const InfoRow(
              icon: Icons.gpp_maybe_outlined,
              iconColor: HomeColors.sosCrimson,
              title: 'No guardians to alert',
              detail: 'Nobody has accepted yet. Call $emergencyNumber or message your contacts',
            ),
          GuardianReportState.sending => const InfoRow(
              icon: Icons.shield_outlined,
              title: 'Sending alert to your guardians',
            ),
          GuardianReportState.retrying => const InfoRow(
              icon: Icons.gpp_maybe_outlined,
              iconColor: HomeColors.sosCrimson,
              title: 'Guardians not alerted yet',
              detail: 'Still trying. Call $emergencyNumber or message your contacts',
            ),
          GuardianReportState.delayed => const InfoRow(
              icon: Icons.shield_outlined,
              title: 'Guardians alerted, but updates are delayed',
              detail: 'Weak connection. Still trying',
            ),
          GuardianReportState.sent => InfoRow(
              icon: Icons.shield_outlined,
              iconColor: HomeColors.statusGreen,
              title: 'Alert sent to your guardians',
              detail: answers.isEmpty ? 'No reply yet. They only see it while their app is open' : null,
            ),
          GuardianReportState.failed => const InfoRow(
              icon: Icons.gpp_maybe_outlined,
              iconColor: HomeColors.sosCrimson,
              title: 'Guardians were not alerted',
              detail: 'Call $emergencyNumber or message your contacts',
            ),
        },
        for (final answer in answers) GuardianAnswerRow(answer),
        if (incident.contactsNotified)
          InfoRow(
            icon: Icons.sms_outlined,
            title: 'Message opened at ${_time(incident.contactsNotifiedAt!)}',
            detail: 'It is only sent once you press send',
          ),
        InfoRow(
          icon: listening ? Icons.hearing : Icons.hearing_disabled,
          iconColor: listening ? (level?.color ?? HomeColors.textSecondary) : HomeColors.textSecondary,
          title: !listening ? 'Not listening' : level?.label ?? 'Microphone is on',
          // Only why it isn't working, never what it heard.
          detail: listening && assessment != null && !assessment.analyzed ? assessment.reason : null,
          trailing: TextButton(
            onPressed: listening ? emergency.stopAmbientMonitoring : emergency.startAmbientMonitoring,
            child: Text(listening ? 'Pause' : 'Resume'),
          ),
        ),
        if (HiddenScreenService.isSupported)
          InfoRow(
            icon: Icons.mobile_off_outlined,
            title: 'Make the phone look off',
            detail: 'Your secret word brings it back, or two fingers held for 5 seconds',
            trailing: TextButton(
              onPressed: () async {
                if (!await emergency.hideScreen() && context.mounted) {
                  showMessage(context, "This phone couldn't hide the screen.");
                }
              },
              child: const Text('Go black'),
            ),
          ),
      ],
    );
  }
}

/// Type or hold to speak, side by side: whichever is safer right now.
class _ReportInput extends StatefulWidget {
  final EmergencyProvider emergency;
  const _ReportInput({required this.emergency});

  @override
  State<_ReportInput> createState() => _ReportInputState();
}

class _ReportInputState extends State<_ReportInput> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    widget.emergency.sendTextUpdate(text);
    _controller.clear();
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final emergency = widget.emergency;
    final recording = emergency.isRecordingVoice;
    final status = recording
        ? 'Recording. Let go to send.'
        : emergency.isAnalyzingVoice
            ? 'Turning your words into text.'
            : 'Hold the microphone to speak.';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  style: HomeText.rowTitle(),
                  decoration: InputDecoration(
                    hintText: 'Type an update',
                    suffixIcon: IconButton(
                      tooltip: 'Send',
                      onPressed: _send,
                      icon: const Icon(Icons.send, color: HomeColors.brandIndigo),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Semantics(
                container: true,
                button: true,
                label: 'Hold to speak an update',
                child: GestureDetector(
                  onLongPressStart: (_) => emergency.startVoiceRecording(),
                  onLongPressEnd: (_) => emergency.stopVoiceRecordingAndAnalyze(),
                  // The system took over the touch, for a call or a dialog.
                  onLongPressCancel: emergency.stopVoiceRecordingAndAnalyze,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: recording ? HomeColors.sosCrimson : HomeColors.brandIndigo,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.mic, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(status, style: HomeText.caption()),
        ],
      ),
    );
  }
}

class _SafePlaces extends StatelessWidget {
  final EmergencyProvider emergency;
  const _SafePlaces({required this.emergency});

  @override
  Widget build(BuildContext context) {
    final places = SafePlace.mix(emergency.safePlaces, 4);
    final searching = emergency.isFindingSafePlaces || emergency.isLocating;
    final missing = emergency.safePlacesLookupFailed ? notFoundYet(places) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionLabel(
          'Nearest help',
          trailing: searching
              ? null
              : TextButton(onPressed: emergency.refreshSafePlaces, child: const Text('Refresh')),
        ),
        if (places.isNotEmpty) ...[
          for (final place in places) SafePlaceRow(place: place),
          if (missing != null) Notice(missing),
        ] else if (searching)
          const Notice('Looking for places near you.')
        else if (emergency.activeIncident?.latestLocation == null)
          const Notice('This needs your location.')
        else if (emergency.safePlacesLookupFailed)
          const Notice("Couldn't search the map. Trying again by itself.")
        else
          const Notice(nothingNearby),
      ],
    );
  }
}
