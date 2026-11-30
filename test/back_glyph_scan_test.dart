// One back glyph everywhere (Aviraj, 28 Nov: "please use a common type of
// back"). The only back glyph in lib/core and lib/features is
// AppBackButton.glyph, defined in core/widgets/app_back_button.dart; screens
// use AppBackButton (or AppBackButton.glyph inside a reader's own toolbar
// chip). This fails when any other back-looking icon appears.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Icons that read as "back" (arrows and chevrons pointing left).
final _backGlyph = RegExp(
  r'\bIcons\.(arrow_back\w*|chevron_left\w*|keyboard_arrow_left\w*|'
  r'navigate_before\w*|keyboard_backspace\w*|arrow_left\w*|west\w*)\b'
  r'|\bCupertinoIcons\.(back\w*|left_chevron\w*|chevron_back\w*|'
  r'chevron_left\w*|arrow_left\w*)\b'
  r'|\bFontAwesomeIcons\.(arrowLeft\w*|chevronLeft\w*|angleLeft\w*|'
  r'caretLeft\w*|circleChevronLeft\w*)\b',
);

/// Where the back glyph is defined.
const _sharedWidget = 'lib/core/widgets/app_back_button.dart';

/// Real non-back uses, by file and the exact icon on that line.
const _allowed = <String, List<String>>{
  // Settings rows end in a forward chevron: arrow_back_ios drawn mirrored
  // (textDirection: rtl). Not a back button.
  'lib/features/settings/screens/settings_screen.dart': [
    'Icons.arrow_back_ios',
    'Icons.arrow_back_ios',
  ],
  // The EPUB reader's "Previous page" page-turn button (Android and iOS),
  // with chevron_right as its "Next page" twin. Not a back button. (Round 7:
  // moved out of epub_viewer_screen.dart into its own widget.)
  'lib/features/notes/widgets/epub_page_arrow.dart': ['Icons.chevron_left'],
};

void main() {
  test('no back glyph other than AppBackButton.glyph in lib/core, lib/features',
      () {
    final found = <String, List<String>>{};
    final where = <String>[];
    for (final dir in ['lib/core', 'lib/features']) {
      final files = Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'));
      for (final file in files) {
        final path = file.path.replaceAll(r'\', '/');
        if (path == _sharedWidget) continue;
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trimLeft();
          if (line.startsWith('//')) continue; // commented-out code
          for (final m in _backGlyph.allMatches(line)) {
            found.putIfAbsent(path, () => []).add(m.group(0)!);
            where.add('$path:${i + 1}: ${m.group(0)}');
          }
        }
      }
    }

    final unexpected = <String>[];
    for (final entry in found.entries) {
      final allowed = List<String>.of(_allowed[entry.key] ?? const []);
      for (final glyph in entry.value) {
        if (!allowed.remove(glyph)) {
          unexpected.addAll(where.where((w) =>
              w.startsWith('${entry.key}:') && w.endsWith(': $glyph')));
        }
      }
    }
    // Every allowed use is still there: proves the walk found the files,
    // and keeps the list from going stale.
    for (final entry in _allowed.entries) {
      expect(found[entry.key]?.where(entry.value.contains).length,
          entry.value.length,
          reason: '${entry.key}: allowed non-back icon moved or gone; '
              'update _allowed');
    }
    expect(unexpected.toSet().toList(), isEmpty,
        reason: 'Use AppBackButton (lib/core/widgets/app_back_button.dart) '
            'for every back button. If one of these is not a back button, add '
            'it to _allowed in this test with a comment saying what it is.');
  });

  test('the shared glyph is the iOS-style chevron', () {
    final source = File(_sharedWidget).readAsStringSync();
    expect(source,
        contains('static const IconData glyph = Icons.arrow_back_ios_new_rounded;'));
  });

  test('the scan sees the old glyphs (it is not looking at nothing)', () {
    for (final sample in [
      'Icon(Icons.arrow_back)',
      'Icons.arrow_back_ios_new',
      'Icons.arrow_back_rounded',
      'Icons.chevron_left',
      'CupertinoIcons.back',
      'CupertinoIcons.chevron_back',
    ]) {
      expect(_backGlyph.hasMatch(sample), isTrue, reason: sample);
    }
    expect(_backGlyph.hasMatch('Icons.close'), isFalse);
    expect(_backGlyph.hasMatch('Icons.arrow_forward'), isFalse);
    expect(
        Directory('lib/features').listSync(recursive: true).length,
        greaterThan(50));
  });
}
