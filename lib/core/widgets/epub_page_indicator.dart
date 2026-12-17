import 'dart:math' as math;

import 'package:flutter/material.dart';

/// "Page 12 of 47" under the text, above the reader's bottom bar.
///
/// Sits on the page colour so it reads as part of the page, grows with the
/// reader's text size (and the phone's), and keeps its height while there is
/// nothing to show: a change of height would re-lay out the book.
class EpubPageIndicator extends StatelessWidget {
  const EpubPageIndicator({
    super.key,
    required this.label,
    required this.semanticsLabel,
    required this.textSize,
    required this.color,
    required this.background,
    this.onTap,
  });

  /// Empty while the book is opening.
  final String label;

  /// What a screen reader says ("Page 12 of 47, 3 pages left in chapter").
  final String semanticsLabel;

  /// The reader's text size (13 to 24).
  final int textSize;
  final Color color;
  final Color background;

  /// Go to page.
  final VoidCallback? onTap;

  static double fontSizeFor(int textSize) =>
      (11.5 + (textSize - 15) * 0.25).clamp(11.0, 13.75).toDouble();

  static double heightFor(int textSize, TextScaler scaler,
          {bool compact = false}) =>
      (_scaler(scaler).scale(fontSizeFor(textSize)) * 1.35 + (compact ? 4 : 10))
          .ceilToDouble();

  /// The phone's text size, up to the point where the line would take over
  /// the page.
  static TextScaler _scaler(TextScaler scaler) =>
      scaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.6);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final side = math.max(media.padding.left, media.padding.right);
    return Container(
      width: double.infinity,
      height: heightFor(textSize, media.textScaler,
          compact: media.size.height < 480),
      color: background,
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(horizontal: 16 + side),
      child: label.isEmpty
          ? null
          : Semantics(
              container: true,
              liveRegion: true,
              button: onTap != null,
              label: semanticsLabel,
              onTapHint: onTap == null ? null : 'go to a page',
              onTap: onTap,
              child: ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      textScaler: _scaler(media.textScaler),
                      style: TextStyle(
                        fontSize: fontSizeFor(textSize),
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.2,
                        color: color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
