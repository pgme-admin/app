import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:pgme/core/widgets/app_back_button.dart';

export 'package:pgme/core/widgets/app_back_button.dart'
    show AppBackButton, AppBack, UnsavedChangesGuard;

/// A drop-in replacement for `GestureDetector(onTap: ..., child: ...)` on
/// small controls (icons, chips, text links).
///
/// It adds three things and changes nothing on screen:
/// * a touch area of at least [minTargetSize] (44 pt by default), grown
///   around the child without changing its size, so the layout stays exactly
///   as designed while a thumb no longer misses a 24 pt arrow;
/// * a short dim while pressed, so a tap visibly lands;
/// * a screen-reader label ([semanticLabel]) for icon-only controls.
///
/// The touch area can only grow into space the parent widget already
/// occupies (Flutter does not deliver taps outside a parent's box), so in a
/// tight row it grows sideways and in a taller parent it grows both ways.
class Tappable extends StatefulWidget {
  const Tappable({
    super.key,
    required this.child,
    required this.onTap,
    this.semanticLabel,
    this.minTargetSize = 44,
    this.pressedOpacity = 0.55,
    this.excludeChildSemantics = false,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Read out by TalkBack and VoiceOver. Required for icon-only controls.
  final String? semanticLabel;

  /// Smallest touch area, in logical pixels, on each axis.
  final double minTargetSize;

  /// Opacity of the child while a finger is down.
  final double pressedOpacity;

  /// Hide the child's own semantics (an icon's glyph) behind [semanticLabel].
  final bool excludeChildSemantics;

  @override
  State<Tappable> createState() => _TappableState();
}

class _TappableState extends State<Tappable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget child = widget.child;
    if (widget.excludeChildSemantics) child = ExcludeSemantics(child: child);

    // HitSlop must be the outermost render object: any box above it would
    // turn away touches outside the child's own size before they reach it.
    return HitSlop(
      minSize: widget.minTargetSize,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.semanticLabel,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: enabled ? (_) => _setPressed(true) : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          onTapCancel: enabled ? () => _setPressed(false) : null,
          child: AnimatedOpacity(
            opacity: _pressed ? widget.pressedOpacity : 1,
            duration: const Duration(milliseconds: 90),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The back button of the app's own screen headers. Kept for existing
/// callers: it is the shared [AppBackButton] (one glyph, size and behaviour
/// everywhere). [size] is the box the glyph sits in, as before.
class HeaderBackButton extends StatelessWidget {
  const HeaderBackButton({
    super.key,
    this.onTap,
    this.color,
    this.size = AppBackButton.defaultBoxSize,
    this.semanticLabel = 'Back',
  });

  /// Null: the shared back action ([AppBack.back]).
  final VoidCallback? onTap;
  final Color? color;
  final double size;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return AppBackButton(
      onPressed: onTap,
      color: color,
      boxSize: size,
      semanticLabel: semanticLabel,
    );
  }
}

/// Grows the area that accepts touches to at least [minSize] square, centred
/// on the child, without changing the child's size. Taps in the grown area
/// reach the child as if they landed on its nearest edge.
class HitSlop extends SingleChildRenderObjectWidget {
  const HitSlop({super.key, this.minSize = 44, super.child});

  final double minSize;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderHitSlop(minSize);

  @override
  void updateRenderObject(BuildContext context, RenderHitSlop renderObject) {
    renderObject.minSize = minSize;
  }
}

class RenderHitSlop extends RenderProxyBox {
  RenderHitSlop(this._minSize);

  double _minSize;
  double get minSize => _minSize;
  set minSize(double value) {
    if (value == _minSize) return;
    _minSize = value;
  }

  /// The area that accepts touches, in this box's coordinates.
  Rect get touchRect {
    final dx = math.max(0.0, (_minSize - size.width) / 2);
    final dy = math.max(0.0, (_minSize - size.height) / 2);
    return Rect.fromLTRB(-dx, -dy, size.width + dx, size.height + dy);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!touchRect.contains(position)) return false;
    final inside = Offset(
      position.dx.clamp(0.0, math.max(0.0, size.width - 0.01)),
      position.dy.clamp(0.0, math.max(0.0, size.height - 0.01)),
    );
    final hitChild = child != null && child!.hitTest(result, position: inside);
    if (hitChild) result.add(BoxHitTestEntry(this, position));
    return hitChild;
  }
}
