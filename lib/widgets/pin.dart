import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/pin_service.dart';
import '../theme/home_theme.dart';
import 'ui.dart';

/// Confirms something a stranger must not be able to do with her phone: with
/// her PIN if she has set one, otherwise like any other question.
Future<bool> confirmWithPin(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  Color confirmColor = HomeColors.brandIndigo,
  VoidCallback? onForgot,
}) async {
  final hasPin = await pinService.isSet();
  if (!context.mounted) return false;
  return hasPin
      ? askPin(context, title: title, message: message, onForgot: onForgot)
      : confirmAction(
          context,
          title: title,
          message: message,
          confirmLabel: confirmLabel,
          confirmColor: confirmColor,
        );
}

/// True once the right PIN has been typed, false if they went back.
Future<bool> askPin(
  BuildContext context, {
  required String title,
  required String message,
  VoidCallback? onForgot,
}) async {
  final right = await showDialog<bool>(
    context: context,
    animationStyle: AnimationStyle.noAnimation,
    builder: (_) => _PinDialog(title: title, message: message, onForgot: onForgot),
  );
  return right ?? false;
}

class _PinDialog extends StatefulWidget {
  final String title;
  final String message;
  final VoidCallback? onForgot;
  const _PinDialog({required this.title, required this.message, required this.onForgot});

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _pin = TextEditingController();
  bool _checking = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  /// The last digit is enough; there is no button to find under stress.
  Future<void> _check(String pin) async {
    if (pin.length < PinService.length || _checking) return;
    _checking = true;
    final result = await pinService.check(pin);
    _checking = false;
    if (!mounted) return;
    if (result == PinCheck.right) {
      Navigator.pop(context, true);
      return;
    }
    _pin.clear();
    setState(() => _error = result == PinCheck.wrong
        ? 'Wrong PIN. Try again.'
        : 'Too many wrong tries. Wait ${PinService.waitTime.inSeconds} seconds.');
  }

  @override
  Widget build(BuildContext context) {
    final onForgot = widget.onForgot;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title, style: HomeText.title()),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message, style: HomeText.body()),
          const SizedBox(height: 16),
          PinField(label: 'PIN', controller: _pin, autofocus: true, onChanged: _check),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(_error!, style: HomeText.body(color: HomeColors.sosCrimson))),
          ],
        ],
      ),
      actions: [
        if (onForgot != null)
          TextButton(
            onPressed: () {
              Navigator.pop(context, false);
              onForgot();
            },
            child: const Text('Forgot PIN'),
          ),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Back')),
      ],
    );
  }
}

class PinField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  const PinField({super.key, required this.label, required this.controller, this.autofocus = false, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      obscureText: true,
      enableSuggestions: false,
      autocorrect: false,
      keyboardType: TextInputType.number,
      maxLength: PinService.length,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: onChanged,
      style: HomeText.title(),
      decoration: InputDecoration(labelText: label, counterText: ''),
    );
  }
}
