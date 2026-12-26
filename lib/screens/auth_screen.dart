import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/user_role.dart';
import '../providers/auth_provider.dart';
import '../services/auth_service.dart';
import '../services/launch_service.dart';
import '../theme/home_theme.dart';
import '../widgets/ui.dart';

enum _Step { phone, otp }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _phoneController = TextEditingController(text: '+91');
  final _otpController = TextEditingController();

  _Step _step = _Step.phone;
  UserRole _role = UserRole.protected;
  bool _loading = false;
  bool _otpIsMock = false;
  bool _otpIsTesters = false;
  String? _error;

  static final _phonePattern = RegExp(r'^\+[1-9]\d{7,14}$');

  @override
  void dispose() {
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _sendOtp() async {
    final phone = _phoneController.text.trim();
    if (!_phonePattern.hasMatch(phone)) {
      setState(() => _error = 'Enter your number with country code, like +919876543210.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await context.read<AuthProvider>().sendOtp(phoneNumber: phone, role: _role);
      setState(() {
        _step = _Step.otp;
        _otpIsMock = result.mock;
        _otpIsTesters = result.tester;
        _loading = false;
      });
    } on AuthException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      setState(() {
        _error = "Couldn't reach the server. Check your connection and try again.";
        _loading = false;
      });
    }
  }

  Future<void> _verifyOtp() async {
    final code = _otpController.text.trim();
    if (code.length < 4) {
      setState(() => _error = 'Enter the code you received.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await context.read<AuthProvider>().verifyOtp(
            phoneNumber: _phoneController.text.trim(),
            role: _role,
            code: code,
          );
      // AuthGate in main.dart swaps screens once AuthProvider reports signed-in.
    } on AuthException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      setState(() {
        _error = "Couldn't reach the server. Check your connection and try again.";
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final phoneStep = _step == _Step.phone;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Raksha Thunai'),
        actions: [
          TextButton.icon(
            onPressed: () => openDialer(emergencyNumber),
            style: TextButton.styleFrom(foregroundColor: HomeColors.sosCrimson),
            icon: const Icon(Icons.call, size: 18),
            label: const Text('Call $emergencyNumber'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(pageMargin, 16, pageMargin, 24),
          children: [
            Text(phoneStep ? 'Enter your phone number' : 'Enter the code', style: HomeText.headline()),
            const SizedBox(height: 6),
            Text(
              phoneStep
                  ? 'We use it to sign you in.'
                  : _otpIsMock
                      ? 'Text messages are not set up yet, so none was sent. Use 000000.'
                      : _otpIsTesters
                          ? 'Text messages are not set up yet, so none was sent. Use the code you were given.'
                          : 'Sent to ${_phoneController.text.trim()}',
              style: HomeText.body(),
            ),
            const SizedBox(height: 20),
            ...(phoneStep ? _phoneFields() : _codeFields()),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: HomeText.body(color: HomeColors.sosCrimson)),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _loading ? null : (phoneStep ? _sendOtp : _verifyOtp),
              child: Text(
                phoneStep ? (_loading ? 'Sending code' : 'Send code') : (_loading ? 'Checking code' : 'Continue'),
              ),
            ),
            const SizedBox(height: 8),
            if (!phoneStep)
              TextButton(
                onPressed: _loading
                    ? null
                    : () => setState(() {
                          _step = _Step.phone;
                          _error = null;
                        }),
                child: const Text('Change phone number'),
              ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: HomeColors.textSecondary),
              onPressed: () => context.read<AuthProvider>().skipSignIn(_role),
              child: const Text('Skip for demo'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _phoneFields() => [
        TextField(
          controller: _phoneController,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          style: HomeText.title(),
          decoration: const InputDecoration(labelText: 'Phone number'),
        ),
        const SizedBox(height: 12),
        _RoleOption(
          title: 'I want protection',
          detail: 'Start an SOS when I need help',
          selected: _role == UserRole.protected,
          onTap: () => setState(() => _role = UserRole.protected),
        ),
        _RoleOption(
          title: "I'm a guardian",
          detail: 'Get alerts from people I look after',
          selected: _role == UserRole.guardian,
          onTap: () => setState(() => _role = UserRole.guardian),
        ),
      ];

  List<Widget> _codeFields() => [
        TextField(
          controller: _otpController,
          autofocus: true,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          onSubmitted: (_) => _verifyOtp(),
          style: HomeText.title(),
          decoration: const InputDecoration(labelText: '6-digit code'),
        ),
      ];
}

class _RoleOption extends StatelessWidget {
  final String title;
  final String detail;
  final bool selected;
  final VoidCallback onTap;
  const _RoleOption({required this.title, required this.detail, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? HomeColors.brandIndigo : HomeColors.textSecondary,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: HomeText.rowTitle()),
                    Text(detail, style: HomeText.caption()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
