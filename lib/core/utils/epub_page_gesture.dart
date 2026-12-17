import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// What a finished one-finger touch on the book means.
enum EpubTouchOutcome {
  /// Nothing for the reader to do (a drag over the text, a pinch, a touch
  /// and hold that selected text, a slow drag, a swipe in scroll mode).
  none,

  /// A quick, stationary touch: the reader decides what was tapped (image,
  /// note, link, the page edge, or the page itself to show the controls).
  tap,

  /// A horizontal flick to the left: the next page.
  turnForward,

  /// A horizontal flick to the right: the previous page.
  turnBack,
}

/// Classifies a touch on the book, seen by the reader's Flutter listener
/// over the web view.
///
/// This is the only place a swipe becomes a page turn, on Android and iOS.
/// The book page itself does not turn on swipes (`pageHandlesSwipes: false`),
/// so one gesture can never turn two pages.
///
/// * [delta]: where the finger was lifted, minus where it went down.
/// * [held]: from finger down to finger up.
/// * [firstMoveAfter]: from finger down until the finger first moved further
///   than [EpubTouchLimits.tapSlop]; null when it never did.
/// * [view]: the book view's size (thresholds scale with its width, so a
///   tablet spread needs a longer swipe than a phone).
/// * [paginated]: false in Scroll mode, where swipes scroll the text.
/// * [hadSelection]: text was selected when the finger went down or is
///   selected now; drags then belong to the selection handles.
EpubTouchOutcome classifyEpubTouch({
  required Offset delta,
  required Duration held,
  required Duration? firstMoveAfter,
  required Size view,
  required bool paginated,
  bool multiTouch = false,
  bool hadSelection = false,
}) {
  if (multiTouch || view.isEmpty) return EpubTouchOutcome.none;

  // A quick, stationary touch is a tap. (Touch and hold selects text.)
  if (firstMoveAfter == null &&
      delta.distance <= EpubTouchLimits.tapSlop &&
      held < EpubTouchLimits.tapMaxHold) {
    return EpubTouchOutcome.tap;
  }

  if (hadSelection || !paginated) return EpubTouchOutcome.none;

  // Touch and hold, then drag: that selects text (Android extends the
  // selection while the finger moves). Never a page turn.
  if (firstMoveAfter != null &&
      firstMoveAfter >= EpubTouchLimits.holdBeforeDrag) {
    return EpubTouchOutcome.none;
  }

  final dx = delta.dx.abs();
  if (held < EpubTouchLimits.flickMaxDuration &&
      dx >=
          math.max(EpubTouchLimits.flickMinDistance,
              view.width * EpubTouchLimits.flickMinFraction) &&
      dx > delta.dy.abs() * EpubTouchLimits.flickMinSlope) {
    return delta.dx < 0
        ? EpubTouchOutcome.turnForward
        : EpubTouchOutcome.turnBack;
  }
  return EpubTouchOutcome.none;
}

/// Thresholds for [classifyEpubTouch].
class EpubTouchLimits {
  EpubTouchLimits._();

  /// Movement (logical pixels) a tap may have.
  static const double tapSlop = 12.0;

  /// A touch held longer than this is not a tap.
  static const Duration tapMaxHold = Duration(milliseconds: 450);

  /// A flick is shorter than this, from finger down to finger up.
  static const Duration flickMaxDuration = Duration(milliseconds: 700);

  /// A finger that rests this long before moving is selecting text.
  static const Duration holdBeforeDrag = Duration(milliseconds: 350);

  /// A flick moves at least this far sideways (logical pixels) ...
  static const double flickMinDistance = 40.0;

  /// ... and at least this share of the view's width ...
  static const double flickMinFraction = 0.12;

  /// ... and this many times further sideways than up or down.
  static const double flickMinSlope = 1.5;
}
