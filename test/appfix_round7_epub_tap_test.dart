// Round 7 (Aviraj, 28 Nov): in the EPUB reader's full-screen view a tap to
// show or hide the controls sometimes turned the page. A tap on the page now
// only toggles the controls in full screen, in every page-turn style and in
// Scroll mode; with the controls up the left and right edges still turn the
// page, and the page arrows turn it only while they can be seen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/utils/epub_page_gesture.dart';
import 'package:pgme/features/notes/logic/epub_tap_action.dart';
import 'package:pgme/features/notes/widgets/epub_page_arrow.dart';

void main() {
  group('what a plain tap on the page does', () {
    const xs = [0.0, 0.02, 0.06, 0.11, 0.12, 0.2, 0.5, 0.8, 0.88, 0.89, 0.94, 0.99, 1.0];

    test('full screen (controls hidden): every tap only brings the controls back', () {
      expect(kEpubEdgeTapTurnsInFullScreen, isFalse);
      for (final paginated in [true, false]) {
        for (final x in xs) {
          expect(epubTapAction(x: x, paginated: paginated, controlsVisible: false), EpubTapAction.toggleControls,
              reason: 'x=$x paginated=$paginated');
        }
      }
    });

    test('a centre tap only toggles, whatever the state and mode', () {
      for (final visible in [true, false]) {
        for (final paginated in [true, false]) {
          for (var x = 0.13; x < 0.875; x += 0.01) {
            expect(epubTapAction(x: x, paginated: paginated, controlsVisible: visible), EpubTapAction.toggleControls,
                reason: 'x=$x visible=$visible paginated=$paginated');
          }
        }
      }
    });

    test('controls up, paginated: the outer 12 % of each side turns the page, as before', () {
      expect(epubTapAction(x: 0.02, paginated: true, controlsVisible: true), EpubTapAction.turnBack);
      expect(epubTapAction(x: 0.11, paginated: true, controlsVisible: true), EpubTapAction.turnBack);
      expect(epubTapAction(x: 0.12, paginated: true, controlsVisible: true), EpubTapAction.toggleControls);
      expect(epubTapAction(x: 0.88, paginated: true, controlsVisible: true), EpubTapAction.toggleControls);
      expect(epubTapAction(x: 0.89, paginated: true, controlsVisible: true), EpubTapAction.turnForward);
      expect(epubTapAction(x: 0.98, paginated: true, controlsVisible: true), EpubTapAction.turnForward);
    });

    test('Scroll mode never turns a page on a tap', () {
      for (final visible in [true, false]) {
        for (final x in xs) {
          expect(epubTapAction(x: x, paginated: false, controlsVisible: visible), EpubTapAction.toggleControls);
        }
      }
    });

    test('the line guide moves to a tapped line outside its window, in any state', () {
      for (final visible in [true, false]) {
        expect(epubTapAction(x: 0.5, paginated: true, controlsVisible: visible, guideMoves: true),
            EpubTapAction.moveGuide);
        expect(epubTapAction(x: 0.02, paginated: true, controlsVisible: visible, guideMoves: true),
            EpubTapAction.moveGuide);
      }
    });

    test('a quick still touch is a tap; a slight wobble is never a turn', () {
      const view = Size(390, 640);
      // The finger moved less than the tap allowance: a tap (which then only
      // toggles in full screen).
      expect(
          classifyEpubTouch(
              delta: const Offset(10, 3),
              held: const Duration(milliseconds: 120),
              firstMoveAfter: null,
              view: view,
              paginated: true),
          EpubTouchOutcome.tap);
      // A sloppy tap that drifted past the allowance but is far from a
      // swipe: nothing happens, never a turn.
      expect(
          classifyEpubTouch(
              delta: const Offset(25, 4),
              held: const Duration(milliseconds: 150),
              firstMoveAfter: const Duration(milliseconds: 60),
              view: view,
              paginated: true),
          EpubTouchOutcome.none);
    });
  });

  group('the page arrows', () {
    Future<({List<String> book, List<bool> turns})> pump(WidgetTester tester, {required bool shown, bool dim = false}) async {
      final book = <String>[];
      final turns = <bool>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(children: [
            // The book: the reader's Listener over the web view.
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerUp: (_) => book.add('tap'),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
            for (final forward in [false, true])
              Positioned(
                left: forward ? null : 4,
                right: forward ? 4 : null,
                top: 0,
                bottom: 0,
                child: Center(
                  child: EpubPageArrow(
                    forward: forward,
                    shown: shown,
                    dim: dim,
                    isDark: false,
                    onTap: (_) => turns.add(forward),
                  ),
                ),
              ),
          ]),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      return (book: book, turns: turns);
    }

    testWidgets('controls up: an arrow turns the page and the book does not see the tap', (tester) async {
      final r = await pump(tester, shown: true);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.turns, [true, false]);
      expect(r.book, isEmpty);
    });

    testWidgets('controls up, faded after a few seconds: still turns', (tester) async {
      final r = await pump(tester, shown: true, dim: true);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.turns, [true]);
    });

    testWidgets('full screen: the arrows are gone; a tap there reaches the page (shows the controls)',
        (tester) async {
      final r = await pump(tester, shown: false);
      final opacities = tester.widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity)).map((o) => o.opacity);
      expect(opacities, everyElement(0.0));
      await tester.tap(find.byIcon(Icons.chevron_right), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byIcon(Icons.chevron_left), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.turns, isEmpty, reason: 'no page turn');
      expect(r.book, ['tap', 'tap'], reason: 'the reader gets the taps and shows the controls');
    });
  });
}
