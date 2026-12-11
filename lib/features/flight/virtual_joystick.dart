import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A fixed, spring-centred stick. Values are normalized inputs, not velocities:
/// X is positive to the right, Y is positive upwards. One pointer owns each
/// stick, so both sticks can be used independently with two fingers. A mouse
/// controls one stick at a time by holding the primary (left) button.
class VirtualJoystick extends StatefulWidget {
  const VirtualJoystick({
    super.key,
    required this.size,
    required this.label,
    required this.tooltip,
    required this.upLabel,
    required this.downLabel,
    required this.leftLabel,
    required this.rightLabel,
    required this.onChanged,
    this.enabled = true,
    this.resetToken = 0,
  });

  final double size;
  final String label;
  final String tooltip;
  final String upLabel;
  final String downLabel;
  final String leftLabel;
  final String rightLabel;
  final void Function(Offset value, bool engaged) onChanged;
  final bool enabled;
  final int resetToken;

  @override
  State<VirtualJoystick> createState() => _VirtualJoystickState();
}

class _VirtualJoystickState extends State<VirtualJoystick> {
  int? _pointer;
  Offset _value = Offset.zero;

  @override
  void dispose() {
    if (_pointer != null) {
      final onChanged = widget.onChanged;
      // A lazy list can remove the pad while its pointer is still held. Reset
      // its input after the widget-tree lock, rather than latching that value.
      scheduleMicrotask(() => onChanged(Offset.zero, false));
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(VirtualJoystick oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || widget.resetToken != oldWidget.resetToken) {
      // The owner has already stopped publishing. Ignore the old pointer until
      // a new press, rather than restarting input after a reconnect/reset.
      _pointer = null;
      _value = Offset.zero;
    }
  }

  void _update(Offset position) {
    if (!mounted) return;
    final centre = Offset(widget.size / 2, widget.size / 2);
    final travel = (widget.size / 2 - 2) * 0.62;
    var value = (position - centre) / travel;
    if (value.distance > 1) value /= value.distance;
    value = Offset(value.dx, -value.dy);
    setState(() => _value = value);
    widget.onChanged(value, true);
  }

  void _release(int pointer) {
    if (!mounted || _pointer != pointer) return;
    setState(() {
      _pointer = null;
      _value = Offset.zero;
    });
    widget.onChanged(Offset.zero, false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = widget.enabled ? scheme.primary : scheme.outline;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        label: widget.label,
        hint: widget.tooltip,
        enabled: widget.enabled,
        value:
            'Horizontal ${_value.dx.toStringAsFixed(2)}, '
            'vertical ${_value.dy.toStringAsFixed(2)}',
        child: SizedBox.square(
          dimension: widget.size,
          child: MouseRegion(
            cursor: !widget.enabled
                ? SystemMouseCursors.forbidden
                : _pointer == null
                ? SystemMouseCursors.grab
                : SystemMouseCursors.grabbing,
            child: RawGestureDetector(
              // Reserve drags for this stick instead of scrolling the Flight
              // page underneath the user's finger. Each pointer has its own arena.
              gestures: widget.enabled
                  ? {
                      EagerGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            EagerGestureRecognizer
                          >(() => EagerGestureRecognizer(), (_) {}),
                    }
                  : const {},
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) {
                  if (!widget.enabled ||
                      _pointer != null ||
                      (event.buttons & kPrimaryButton) == 0) {
                    return;
                  }
                  _pointer = event.pointer;
                  _update(event.localPosition);
                },
                onPointerMove: (event) {
                  if (widget.enabled && event.pointer == _pointer) {
                    // Mouse button changes can arrive as move events when a
                    // second button remains pressed. Stop on left-button release,
                    // not only when every mouse button has been released.
                    if (event.kind == PointerDeviceKind.mouse &&
                        (event.buttons & kPrimaryButton) == 0) {
                      _release(event.pointer);
                      return;
                    }
                    _update(event.localPosition);
                  }
                },
                onPointerUp: (event) => _release(event.pointer),
                onPointerCancel: (event) => _release(event.pointer),
                child: CustomPaint(
                  painter: _StickPainter(
                    value: _value,
                    color: active,
                    surface: scheme.surfaceContainerHighest,
                    engaged: _pointer != null,
                  ),
                  child: IgnorePointer(
                    child: Stack(
                      children: [
                        _label(Alignment.topCenter, widget.upLabel),
                        _label(Alignment.bottomCenter, widget.downLabel),
                        _label(Alignment.centerLeft, widget.leftLabel),
                        _label(Alignment.centerRight, widget.rightLabel),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(Alignment alignment, String text) => Align(
    alignment: alignment,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Text(text, style: const TextStyle(fontSize: 10)),
    ),
  );
}

class _StickPainter extends CustomPainter {
  const _StickPainter({
    required this.value,
    required this.color,
    required this.surface,
    required this.engaged,
  });

  final Offset value;
  final Color color;
  final Color surface;
  final bool engaged;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 2;
    final travel = radius * 0.62;
    canvas.drawCircle(
      centre,
      radius,
      Paint()..color = color.withValues(alpha: 0.06),
    );
    final guide = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(centre, radius, guide);
    canvas.drawCircle(centre, travel, guide);
    canvas.drawLine(
      centre - Offset(travel, 0),
      centre + Offset(travel, 0),
      guide,
    );
    canvas.drawLine(
      centre - Offset(0, travel),
      centre + Offset(0, travel),
      guide,
    );
    final knob = centre + Offset(value.dx, -value.dy) * travel;
    canvas.drawCircle(
      knob,
      radius * 0.22,
      Paint()..color = engaged ? color : surface,
    );
    canvas.drawCircle(knob, radius * 0.22, guide..color = color);
  }

  @override
  bool shouldRepaint(_StickPainter oldDelegate) =>
      value != oldDelegate.value ||
      color != oldDelegate.color ||
      surface != oldDelegate.surface ||
      engaged != oldDelegate.engaged;
}
