import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:pgme/core/widgets/tappable.dart';

/// The title bar several screens draw by hand: the app's back button on the
/// left and the screen name centred, in Poppins.
///
/// Same look as the hand-drawn version at normal text size: the title sits
/// [topGap] below the top inset and [bottomGap] above the content. What it
/// adds: the bar is at least 44 pt tall (the padding shrinks to make room)
/// so the back button gets a full 44 x 44 touch area and a "Back" label; long
/// titles end in an ellipsis instead of running under the button; the title
/// is a heading for screen readers.
class ScreenTitleBar extends StatelessWidget {
  const ScreenTitleBar({
    super.key,
    required this.title,
    this.onBack,
    required this.color,
    this.topInset = 0,
    this.horizontalPadding = 16,
    this.fontSize = 20,
    this.arrowSize = AppBackButton.defaultBoxSize,
    this.topGap = 16,
    this.bottomGap = 17,
    this.trailing,
  });

  final String title;

  /// Null: the shared back action ([AppBack.back]), the same as Android's
  /// Back on this screen.
  final VoidCallback? onBack;
  final Color color;

  /// Status bar height, usually `MediaQuery.of(context).padding.top`.
  final double topInset;
  final double horizontalPadding;
  final double fontSize;

  /// The box the back glyph sits in (see [AppBackButton.boxSize]).
  final double arrowSize;
  final double topGap;
  final double bottomGap;

  /// Optional action on the right, e.g. a filter icon.
  final Widget? trailing;

  static const double _minBar = 44;

  @override
  Widget build(BuildContext context) {
    final textHeight = MediaQuery.textScalerOf(context).scale(fontSize);
    final bar = math.max(_minBar, textHeight);
    final slack = (bar - textHeight) / 2;
    final sideRoom = horizontalPadding + arrowSize + 8;
    final target = math.max(_minBar, arrowSize);

    return Padding(
      padding: EdgeInsets.only(
        top: topInset + math.max(0, topGap - slack),
        bottom: math.max(0, bottomGap - slack),
      ),
      // Full width, whatever the parent's alignment: the back button at the
      // left edge and the title centred on the screen (in a centring Column
      // the bar otherwise shrinks to the title and the button sits beside it).
      child: SizedBox(
        height: bar,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: sideRoom),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontWeight: FontWeight.w500,
                    fontSize: fontSize,
                    height: 1.0,
                    letterSpacing: -0.5,
                    color: color,
                  ),
                ),
              ),
            ),
            // A 44 pt box around the button, so its touch area is not cut
            // by a parent sized to the 24 pt box. The box stays at
            // [horizontalPadding] from the edge.
            Positioned(
              left: horizontalPadding - (target - arrowSize) / 2,
              width: target,
              top: 0,
              bottom: 0,
              child: Center(
                child: AppBackButton(onPressed: onBack, color: color, boxSize: arrowSize),
              ),
            ),
            if (trailing != null)
              Positioned(
                right: horizontalPadding,
                top: 0,
                bottom: 0,
                child: Center(child: trailing!),
              ),
          ],
        ),
      ),
    );
  }
}
