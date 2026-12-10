import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/utils/epub_page_gesture.dart';
import 'package:pgme/core/widgets/epub_appearance_sheet.dart';
import 'package:pgme/core/utils/epub_reader_theme.dart';

// Round 6: page turning on Android (Aviraj, 28 Nov). Swipes are recognised
// once, by the reader, on both platforms; this is the decision it makes.

const phone = Size(390, 640);
const tablet = Size(1180, 760);

EpubTouchOutcome touch({
  Offset delta = Offset.zero,
  int heldMs = 120,
  int? firstMoveMs,
  Size view = phone,
  bool paginated = true,
  bool multi = false,
  bool selection = false,
}) =>
    classifyEpubTouch(
      delta: delta,
      held: Duration(milliseconds: heldMs),
      firstMoveAfter:
          firstMoveMs == null ? null : Duration(milliseconds: firstMoveMs),
      view: view,
      paginated: paginated,
      multiTouch: multi,
      hadSelection: selection,
    );

void main() {
  group('swipe to turn', () {
    test('a flick to the left turns forward, to the right turns back', () {
      expect(touch(delta: const Offset(-160, 6), heldMs: 180, firstMoveMs: 20),
          EpubTouchOutcome.turnForward);
      expect(touch(delta: const Offset(150, -10), heldMs: 220, firstMoveMs: 30),
          EpubTouchOutcome.turnBack);
    });

    test('thumb swipes are not level: 70 px up or 60 px down still turn', () {
      // The page's own detector (round 5, Android) dropped these: forward
      // swipes that drifted 40 px up or down, back swipes 50 px down.
      expect(
          touch(delta: const Offset(-230, -70), heldMs: 200, firstMoveMs: 20),
          EpubTouchOutcome.turnForward);
      expect(
          touch(delta: const Offset(-240, 60), heldMs: 200, firstMoveMs: 20),
          EpubTouchOutcome.turnForward);
      expect(touch(delta: const Offset(240, 60), heldMs: 200, firstMoveMs: 20),
          EpubTouchOutcome.turnBack);
    });

    test('exactly one outcome per gesture: a flick is never also a tap', () {
      final flick =
          touch(delta: const Offset(-160, 0), heldMs: 150, firstMoveMs: 15);
      expect(flick, isNot(EpubTouchOutcome.tap));
      final tap = touch(delta: const Offset(3, 2), heldMs: 90);
      expect(tap, EpubTouchOutcome.tap);
    });

    test('too short, too slow or too vertical is not a turn', () {
      // Shorter than 40 px and 12% of the width.
      expect(touch(delta: const Offset(-40, 0), heldMs: 150, firstMoveMs: 20),
          EpubTouchOutcome.none);
      // Longer than a flick lasts.
      expect(touch(delta: const Offset(-200, 0), heldMs: 900, firstMoveMs: 30),
          EpubTouchOutcome.none);
      // Mostly up or down (reading down the page, a scroll attempt).
      expect(
          touch(delta: const Offset(-120, -100), heldMs: 200, firstMoveMs: 20),
          EpubTouchOutcome.none);
    });

    test('touch and hold, then drag, is selecting text: never a turn', () {
      // The finger rested 400 ms before moving (Android extends the
      // selection while the finger moves).
      expect(touch(delta: const Offset(-180, 0), heldMs: 650, firstMoveMs: 400),
          EpubTouchOutcome.none);
    });

    test('while text is selected, drags belong to the selection handles', () {
      expect(
          touch(
              delta: const Offset(-180, 0),
              heldMs: 200,
              firstMoveMs: 20,
              selection: true),
          EpubTouchOutcome.none);
    });

    test('scroll mode: swipes scroll the text, they never turn a page', () {
      expect(
          touch(
              delta: const Offset(-180, 0),
              heldMs: 200,
              firstMoveMs: 20,
              paginated: false),
          EpubTouchOutcome.none);
      // A tap is still a tap (controls, images, notes).
      expect(touch(paginated: false), EpubTouchOutcome.tap);
    });

    test('two fingers (pinch) are never a tap or a turn', () {
      expect(touch(multi: true), EpubTouchOutcome.none);
      expect(
          touch(
              delta: const Offset(-200, 0),
              heldMs: 200,
              firstMoveMs: 20,
              multi: true),
          EpubTouchOutcome.none);
    });

    test('a tablet spread needs 12% of its width, a phone 40 px or more', () {
      // 100 px is a flick on a phone (390 wide) ...
      expect(touch(delta: const Offset(-100, 0), heldMs: 150, firstMoveMs: 20),
          EpubTouchOutcome.turnForward);
      // ... but not across a 1180-wide landscape spread (needs 141.6).
      expect(
          touch(
              delta: const Offset(-100, 0),
              heldMs: 150,
              firstMoveMs: 20,
              view: tablet),
          EpubTouchOutcome.none);
      expect(
          touch(
              delta: const Offset(-160, 0),
              heldMs: 150,
              firstMoveMs: 20,
              view: tablet),
          EpubTouchOutcome.turnForward);
    });

    test('a long stationary press is not a tap (it selects a word)', () {
      expect(touch(heldMs: 600), EpubTouchOutcome.none);
    });
  });

  group('settings copy', () {
    test('every navigation mode says what it does in plain words', () {
      for (final turn in EpubPageTurn.values) {
        final text = EpubPageTurnHint.textFor(scroll: false, turn: turn);
        expect(text, contains('Swipe left or right'));
        expect(text, contains('tap the left or right edge'));
        expect(text, contains('arrows'));
      }
      expect(EpubPageTurnHint.textFor(scroll: true, turn: EpubPageTurn.slide),
          contains('Drag up and down'));
    });
  });
}
