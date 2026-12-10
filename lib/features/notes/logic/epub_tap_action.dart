/// What a plain tap on the book does, once the reader knows it was not on an
/// image, table, figure, note or link (those open; a link is followed).
///
/// Aviraj, 28 Nov: in the full-screen view (controls hidden, only the page,
/// as in Apple Books) a tap to bring the controls back sometimes turned the
/// page. Full screen shows nothing that marks the left and right page-turn
/// strips, and the page arrows there were faded to 12 % but still took taps,
/// so a tap meant for the controls could land on either and turn the page.
///
/// The rule now:
/// * Controls hidden (full screen): a tap anywhere on the page shows the
///   controls. It never turns the page. Swipes still turn it.
/// * Controls shown: the outer [kEpubEdgeZone] of each side turns the page
///   (paginated only), as before; anywhere else hides the controls.
/// * Scroll mode: a tap only shows or hides the controls.
/// * The line guide, when on, moves to a tapped line outside its window.
///
/// The page-turn style (Slide, Curl, Fast fade) is not an input: the
/// decision is the same in each, and only [EpubTapAction.turnBack] and
/// [EpubTapAction.turnForward] ever lead to a turn.
library;

/// Share of the book view's width, on each side, where a tap turns the page
/// while the controls are shown.
const double kEpubEdgeZone = 0.12;

/// Set to true to let taps on the left and right strips turn the page in
/// full screen too (Apple Books does). Off: in full screen the first tap
/// always brings the controls back, which is what was asked for.
const bool kEpubEdgeTapTurnsInFullScreen = false;

enum EpubTapAction {
  /// Show or hide the reader controls. The page never moves.
  toggleControls,

  /// The previous page.
  turnBack,

  /// The next page.
  turnForward,

  /// Move the line guide to the tapped line.
  moveGuide,
}

/// [x]: where the tap was, 0 (left edge) to 1 (right edge) of the book view.
/// [controlsVisible]: whether the reader controls were on screen when the
/// finger came up (the pane beside a video always has them).
/// [guideMoves]: the line guide is on and the tap was outside its window.
EpubTapAction epubTapAction({
  required double x,
  required bool paginated,
  required bool controlsVisible,
  bool guideMoves = false,
}) {
  if (guideMoves) return EpubTapAction.moveGuide;
  if (!paginated) return EpubTapAction.toggleControls;
  if (!controlsVisible && !kEpubEdgeTapTurnsInFullScreen) {
    return EpubTapAction.toggleControls;
  }
  if (x < kEpubEdgeZone) return EpubTapAction.turnBack;
  if (x > 1 - kEpubEdgeZone) return EpubTapAction.turnForward;
  return EpubTapAction.toggleControls;
}
