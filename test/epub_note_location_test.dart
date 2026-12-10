import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/utils/epub_reader_bridge.dart';

void main() {
  group('place of a saved location', () {
    test('chapter and page come from the location, not the stored number', () {
      final p = EpubPlace.fromJson({
        'cfi': 'epubcfi(/6/8!/4/2/1:0)',
        'chapter': '  Waste  ',
        'page': 12,
      })!;
      expect(p.chapter, 'Waste');
      expect(p.page, 12);
    });

    test('an unknown page is unknown, never page 1 or 0', () {
      for (final page in [null, 0, -3]) {
        expect(
            EpubPlace.fromJson({'cfi': 'epubcfi(/6/8!/4/2/1:0)', 'page': page})!
                .page,
            isNull);
      }
      expect(EpubPlace.fromJson({'page': 3}), isNull);
      expect(EpubPlace.fromJson('nonsense'), isNull);
    });

    test('the chapter file it is in', () {
      expect(epubSpineIndex('epubcfi(/6/2!/4/2/1:0)'), 0);
      expect(epubSpineIndex('epubcfi(/6/14[c7]!/4/2,/1:0,/1:5)'), 6);
      expect(epubSpineIndex('epubcfi(/6/250!/4/2/1:0)'), 124);
      expect(epubSpineIndex(''), isNull);
      expect(epubSpineIndex('chapter1.xhtml'), isNull);
    });
  });

  group('book order', () {
    void before(String a, String b) {
      expect(compareEpubCfi(a, b), lessThan(0), reason: '$a < $b');
      expect(compareEpubCfi(b, a), greaterThan(0), reason: '$b > $a');
    }

    test('numbers, not text: chapter 10 is after chapter 2', () {
      before('epubcfi(/6/4!/4/2/1:0)', 'epubcfi(/6/20!/4/2/1:0)');
      before('epubcfi(/6/4!/4/2/1:9)', 'epubcfi(/6/4!/4/2/1:10)');
      before('epubcfi(/6/4!/4/8/1:0)', 'epubcfi(/6/4!/4/10/1:0)');
    });

    test('a range counts from where it starts', () {
      before('epubcfi(/6/4!/4/2,/1:0,/1:900)', 'epubcfi(/6/4!/4/2/1:5)');
      before(
          'epubcfi(/6/4!/4,/2/1:3,/8/1:4)', 'epubcfi(/6/4!/4,/4/1:0,/4/1:4)');
      expect(
          compareEpubCfi(
              'epubcfi(/6/4!/4/2,/1:3,/1:9)', 'epubcfi(/6/4!/4/2/1:3)'),
          0);
    });

    test('ids in brackets do not change the order', () {
      expect(
          compareEpubCfi(
              'epubcfi(/6/4[chap02]!/4/2[p9]/1:3)', 'epubcfi(/6/4!/4/2/1:3)'),
          0);
      before('epubcfi(/6/4[z/9:1]!/4/2/1:3)', 'epubcfi(/6/6[a]!/4/2/1:0)');
      expect(
          compareEpubCfi(
              'epubcfi(/6/4[a^]b]!/4/2/1:3)', 'epubcfi(/6/4!/4/2/1:3)'),
          0);
    });

    test('an element is before the text inside it; nonsense goes last', () {
      before('epubcfi(/6/4!/4/2)', 'epubcfi(/6/4!/4/2/1:0)');
      before('epubcfi(/6/400!/4/2)', 'nonsense');
    });
  });

  // The layout code itself runs in the page; it is checked in a browser.
  test('the page helpers offer what the notes list needs', () {
    for (final name in [
      'pgme.describe = function',
      'pgme.exactPages = function',
      'pgme.flash = function',
      'pgme.pageInfo = function',
    ]) {
      expect(EpubReaderBridge.script, contains(name));
    }
  });
}
