import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/home_theme.dart';

/// The SOS trigger. Press and hold; the darker fill shows how much longer.
/// Letting go early cancels, and a plain tap does nothing.
///
/// The fill is the only animation in the app, because it carries information.
class SosHoldButton extends StatefulWidget {
  final VoidCallback onArmed;
  final Duration holdDuration;

  const SosHoldButton({
    super.key,
    required this.onArmed,
    this.holdDuration = const Duration(milliseconds: 1500),
  });

  @override
  State<SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<SosHoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _hold;
  bool _holding = false;

  @override
  void initState() {
    super.initState();
    _hold = AnimationController(
      vsync: this,
      duration: widget.holdDuration,
      // By default Flutter shortens animations to 5% when the phone's
      // "remove animations" setting is on, which would turn this safeguard
      // into an accidental tap.
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener((status) {
        if (status != AnimationStatus.completed) return;
        HapticFeedback.heavyImpact();
        _stop();
        widget.onArmed();
      });
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  void _start() {
    HapticFeedback.lightImpact();
    setState(() => _holding = true);
    _hold.forward(from: 0);
  }

  void _stop() {
    _hold.reset();
    if (_holding) setState(() => _holding = false);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'SOS',
      onLongPressHint: 'start an emergency',
      onLongPress: widget.onArmed,
      excludeSemantics: true,
      child: RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          // Claims the touch almost at once instead of after the usual 500 ms,
          // and once claimed a shaking or sliding finger can't cancel it.
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 40), debugOwner: this),
            (recognizer) => recognizer
              ..onLongPressStart = ((_) => _start())
              ..onLongPressEnd = ((_) => _stop())
              ..onLongPressCancel = _stop,
          ),
        },
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: ColoredBox(
              color: HomeColors.sosCrimson,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _hold,
                      builder: (context, child) => FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _hold.value,
                        child: child,
                      ),
                      child: const ColoredBox(color: HomeColors.sosCrimsonDark),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 116, minWidth: double.infinity),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text(
                          'SOS',
                          style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            height: 1.1,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _holding ? 'Keep holding' : 'Press and hold',
                          style: HomeText.button(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
