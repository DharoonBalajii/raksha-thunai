import 'package:flutter/material.dart';

import '../services/launch_service.dart';
import '../theme/home_theme.dart';

/// Horizontal page margin shared by every screen.
const pageMargin = 20.0;

class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(pageMargin, 24, pageMargin, 8),
      child: Row(
        children: [
          Expanded(child: Semantics(header: true, child: Text(text, style: HomeText.section()))),
          ?trailing,
        ],
      ),
    );
  }
}

/// The one list row used across the app: icon, title, optional detail, and
/// an optional trailing widget. Flat, divided by a hairline.
class InfoRow extends StatelessWidget {
  final IconData? icon;
  final Color iconColor;
  final String title;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;

  const InfoRow({
    super.key,
    required this.title,
    this.icon,
    this.iconColor = HomeColors.textSecondary,
    this.detail,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final row = Container(
      constraints: const BoxConstraints(minHeight: 56),
      margin: const EdgeInsets.symmetric(horizontal: pageMargin),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: HomeColors.cardBorder))),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 22, color: iconColor), const SizedBox(width: 14)],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: HomeText.rowTitle()),
                if (detail != null) Text(detail!, style: HomeText.caption()),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

class Chevron extends StatelessWidget {
  const Chevron({super.key});

  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.chevron_right, size: 22, color: HomeColors.textSecondary);
}

/// Plain text for empty, waiting and failed states. Waiting is stated in
/// words rather than with a spinner.
class Notice extends StatelessWidget {
  final String text;
  final Color color;
  const Notice(this.text, {super.key, this.color = HomeColors.textSecondary});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin, vertical: 8),
      child: Text(text, style: HomeText.body(color: color)),
    );
  }
}

class CallEmergencyButton extends StatelessWidget {
  final bool filled;
  const CallEmergencyButton({super.key, this.filled = false});

  @override
  Widget build(BuildContext context) {
    void call() => openDialer(emergencyNumber);
    const icon = Icon(Icons.call, size: 20);
    const label = Text('Call $emergencyNumber');
    return filled
        ? FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: HomeColors.sosCrimson),
            onPressed: call,
            icon: icon,
            label: label,
          )
        : OutlinedButton.icon(onPressed: call, icon: icon, label: label);
  }
}

/// Shared layout for short forms: fields on top, one full-width
/// button that stays above the keyboard.
class FormPage extends StatelessWidget {
  final String title;
  final String intro;
  final List<Widget> fields;
  final String? error;
  final String submitLabel;
  final VoidCallback? onSubmit;

  const FormPage({
    super.key,
    required this.title,
    required this.intro,
    required this.fields,
    required this.error,
    required this.submitLabel,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: Text(title)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 16),
                children: [
                  Text(intro, style: HomeText.body()),
                  const SizedBox(height: 20),
                  for (final field in fields) ...[field, const SizedBox(height: 14)],
                  if (error != null) Text(error!, style: HomeText.body(color: HomeColors.sosCrimson)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(pageMargin, 8, pageMargin, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: onSubmit, child: Text(submitLabel)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Back',
  Color confirmColor = HomeColors.brandIndigo,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    animationStyle: AnimationStyle.noAnimation,
    builder: (dialogContext) => AlertDialog(
      title: Text(title, style: HomeText.title()),
      content: Text(message, style: HomeText.body()),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(cancelLabel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: confirmColor),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
