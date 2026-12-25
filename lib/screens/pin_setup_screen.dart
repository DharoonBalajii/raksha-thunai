import 'package:flutter/material.dart';

import '../services/pin_service.dart';
import '../widgets/pin.dart';
import '../widgets/ui.dart';

/// Closes with true once a PIN has been saved.
class PinSetupScreen extends StatefulWidget {
  const PinSetupScreen({super.key});

  @override
  State<PinSetupScreen> createState() => _PinSetupScreenState();
}

class _PinSetupScreenState extends State<PinSetupScreen> {
  final _pin = TextEditingController();
  final _again = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_pin.text.length < PinService.length) {
      setState(() => _error = 'Enter ${PinService.length} digits.');
      return;
    }
    if (_pin.text != _again.text) {
      setState(() => _error = 'The two PINs are different.');
      return;
    }
    try {
      await pinService.set(_pin.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) setState(() => _error = "This phone couldn't save the PIN.");
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: 'PIN to end an SOS',
      intro: 'Choose one that people around you would not guess. You never need it to start an SOS.',
      error: _error,
      submitLabel: 'Save PIN',
      onSubmit: _save,
      fields: [
        PinField(label: '${PinService.length}-digit PIN', controller: _pin, autofocus: true),
        PinField(label: 'Repeat it', controller: _again),
      ],
    );
  }
}
