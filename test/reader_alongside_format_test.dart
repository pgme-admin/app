import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/ebook_access_model.dart';
import 'package:pgme/core/models/library_item_model.dart';
import 'package:pgme/core/models/selectable_document.dart';
import 'package:pgme/core/services/ebook_access_service.dart';
import 'package:pgme/core/utils/epub_annotation.dart';
import 'package:pgme/core/utils/reader_load_error.dart';
import 'package:pgme/features/courses/widgets/document_picker_sheet.dart';
import 'package:pgme/features/courses/widgets/inline_pdf_viewer_pdfrx.dart';
import 'package:pgme/features/courses/widgets/split_document_reader.dart'
    as android_split;
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart'
    as android_epub;
import 'package:pgme/features/notes/screens/pdf_viewer_screen_pdfrx.dart'
    as android_pdf;
import 'package:pgme/features_ios/courses/widgets/split_document_reader.dart'
    as ios_split;
import 'package:pgme/features_ios/notes/screens/epub_viewer_screen.dart'
    as ios_epub;

// Read Notes Alongside (R5.1): which reader a document opens in beside a
// video, and with which id and source (the same as full screen, so notes,
// bookmarks, the reading position and downloads are shared).

LibraryItemModel libraryItem(String id,
        {String format = 'pdf', String? url, String title = 'Doc'}) =>
    LibraryItemModel(
        libraryId: 'l$id',
        documentId: id,
        title: title,
        fileFormat: format,
        fileUrl: url);

EbookAccessModel ebook(String id, {String? format}) => EbookAccessModel(
    purchaseId: 'p$id', bookId: id, title: 'Book $id', ebookFileFormat: format);

void main() {
  group('format of a document', () {
    const epub = DocumentFormat.epub, pdf = DocumentFormat.pdf;
    final cases = <(String?, String?, DocumentFormat?)>[
      // What the server says.
      ('epub', null, epub),
      ('EPUB', null, epub),
      (' .epub ', null, epub),
      ('application/epub+zip', null, epub),
      ('pdf', null, pdf),
      ('application/pdf', null, pdf),
      // Old documents without a format: PDF, unless the file is an EPUB.
      (null, null, pdf),
      ('', null, pdf),
      (null, 'https://cdn.x/books/abc.epub', epub),
      (null, 'https://s3.x/docs/abc.PDF?X-Amz-Signature=1', pdf),
      (null, 'https://cdn.x/stream?id=12', pdf),
      (null, 'https://cdn.x/notes/abc.docx', null),
      // Library rows read a missing format as 'pdf': the file decides.
      ('pdf', 'https://s3.x/a/b/notes.epub?X-Amz-Expires=3600#p', epub),
      ('pdf', 'https://s3.x/a/b/notes.pdf', pdf),
      ('epub', 'https://s3.x/a/b/notes.pdf', epub),
      // No reader for Word or PowerPoint beside a video.
      ('docx', null, null),
      ('pptx', 'https://s3.x/a.pptx', null),
      ('doc', 'https://s3.x/a.epub', epub),
      ('ppt', 'https://s3.x/a.pdf', pdf),
    ];
    for (final (declared, url, expected) in cases) {
      test('$declared + $url -> $expected', () {
        expect(SelectableDocument.readableFormat(declared, url: url), expected);
      });
    }

    test('library items and e-books carry their format', () {
      final doc = SelectableDocument.fromLibraryItem(libraryItem('d1',
          format: 'epub', url: 'https://s3.x/d1.epub', title: 'Anatomy'));
      expect(doc.format, DocumentFormat.epub);
      expect(doc.isEpub, isTrue);
      expect(doc.source, DocumentSource.library);
      expect(doc.formatLabel, 'EPUB');

      expect(SelectableDocument.fromEbook(ebook('b1', format: 'epub')).format,
          DocumentFormat.epub);
      // Books from before EPUB support have no format: PDF.
      expect(
          SelectableDocument.fromEbook(ebook('b2')).format, DocumentFormat.pdf);
      expect(SelectableDocument.fromEbook(ebook('b3', format: 'PDF')).format,
          DocumentFormat.pdf);
    });

    test('the reader source matches the full-screen readers', () {
      final note = SelectableDocument.fromLibraryItem(libraryItem('d1'));
      final book = SelectableDocument.fromEbook(ebook('b1', format: 'epub'));
      // Your Notes opens EPUBs with source 'document'; the e-book list with
      // none, which the reader reads as 'ebook'.
      expect(note.epubReaderSource, 'document');
      expect(book.epubReaderSource, 'ebook');
      expect(note.pdfReaderSource, isNull);
      expect(book.pdfReaderSource, 'ebook');
    });

    test('saved on the device and read back', () {
      final doc = SelectableDocument.fromLibraryItem(libraryItem('d9',
          format: 'epub', title: 'Physiology notes'));
      final back = SelectableDocument.fromJson(doc.toJson())!;
      expect(back.id, 'd9');
      expect(back.title, 'Physiology notes');
      expect(back.format, DocumentFormat.epub);
      expect(back.source, DocumentSource.library);
      final book = SelectableDocument.fromJson(SelectableDocument.fromEbook(
              ebook('b1', format: 'pdf'))
          .toJson())!;
      expect(book.source, DocumentSource.ebook);
      expect(book.format, DocumentFormat.pdf);
      expect(SelectableDocument.fromJson({'title': 'no id'}), isNull);
      expect(SelectableDocument.fromJson('junk'), isNull);
    });
  });

  group('document picker', () {
    test('lists PDFs and EPUBs, not Word or PowerPoint files', () {
      final docs = DocumentPickerSheet.pickable([
        libraryItem('pdf1'),
        libraryItem('epub1', format: 'epub'),
        libraryItem('docx1', format: 'docx'),
        libraryItem('ppt1', format: 'pptx'),
        libraryItem('drift', url: 'https://s3.x/drift.epub'),
      ], [
        ebook('b-pdf', format: 'pdf'),
        ebook('b-epub', format: 'epub'),
        ebook('b-old'),
      ]);
      expect([for (final d in docs.library) '${d.id}:${d.format.name}'],
          ['pdf1:pdf', 'epub1:epub', 'drift:epub']);
      expect([for (final d in docs.ebooks) '${d.id}:${d.format.name}'],
          ['b-pdf:pdf', 'b-epub:epub', 'b-old:pdf']);
    });

    test('the saved list is per account', () {
      expect(DocumentPickerSheet.cacheKey('u1'),
          isNot(DocumentPickerSheet.cacheKey('u2')));
    });
  });

  group('routing beside the video', () {
    final epubNote = SelectableDocument.fromLibraryItem(
        libraryItem('d1', format: 'epub', title: 'Epub note'));
    final pdfNote = SelectableDocument.fromLibraryItem(
        libraryItem('d2', title: 'Pdf note'));
    final epubBook = SelectableDocument.fromEbook(ebook('b1', format: 'epub'));
    final pdfBook = SelectableDocument.fromEbook(ebook('b2', format: 'pdf'));
    void close() {}

    test('main app: EPUB in the EPUB reader, PDF in the PDF reader', () {
      final a = android_split.buildSplitDocumentReader(epubNote, onClose: close)
          as android_epub.EpubViewerScreen;
      expect(a.embedded, isTrue);
      expect(a.onClose, same(close));
      expect(a.documentId, 'd1');
      expect(a.source, 'document');
      expect(a.title, 'Epub note');

      final b = android_split.buildSplitDocumentReader(epubBook, onClose: close)
          as android_epub.EpubViewerScreen;
      expect(b.source, 'ebook');
      expect(b.documentId, 'b1');

      final c = android_split.buildSplitDocumentReader(pdfNote, onClose: close)
          as android_pdf.PdfViewerScreen;
      expect(c.embedded, isTrue);
      expect(c.documentId, 'd2');
      expect(c.source, isNull);

      final d = android_split.buildSplitDocumentReader(pdfBook, onClose: close)
          as android_pdf.PdfViewerScreen;
      expect(d.source, 'ebook');
    });

    test('keyed by format and document', () {
      final keys = {
        for (final doc in [epubNote, pdfNote, epubBook, pdfBook])
          android_split.splitReaderKey(doc)
      };
      expect(keys, hasLength(4));
      expect(android_split.splitReaderKey(pdfNote),
          const ValueKey('split-pdf-d2'));
      expect(android_split.splitReaderKey(epubNote),
          const ValueKey('split-epub-d1'));
      // The same EPUB again: the same reader (rotation, divider drags).
      expect(
          android_split.splitReaderKey(epubNote),
          android_split.splitReaderKey(SelectableDocument.fromLibraryItem(
              libraryItem('d1', format: 'epub'))));
    });

    test('the pane keeps room for the reader', () {
      expect(android_split.splitReaderMinExtent(epubNote, Axis.horizontal), 360);
      expect(android_split.splitReaderMinExtent(pdfNote, Axis.horizontal), 360);
      expect(android_split.splitReaderMinExtent(epubNote, Axis.vertical), 240);
      // PDFs as before.
      expect(android_split.splitReaderMinExtent(pdfNote, Axis.vertical), 0);
      expect(ios_split.splitReaderMinExtent(epubBook, Axis.vertical), 240);
      expect(ios_split.splitReaderMinExtent(pdfBook, Axis.horizontal), 360);
    });

    test('main_ios app: EPUB in its EPUB reader, PDF in the inline viewer', () {
      const key = ValueKey('k');
      final a = ios_split.buildSplitDocumentReader(epubBook,
          key: key, onClose: close) as ios_epub.EpubViewerScreen;
      expect(a.embedded, isTrue);
      expect(a.key, key);
      expect(a.documentId, 'b1');
      expect(a.source, 'ebook');
      final b = ios_split.buildSplitDocumentReader(pdfNote,
          key: key, onClose: close) as InlinePdfViewerPdfrx;
      expect(b.document.id, 'd2');
    });
  });

  group('why a book did not open', () {
    DioException refused(int status, [String? message]) => DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(
            requestOptions: RequestOptions(path: '/x'),
            statusCode: status,
            data: {'success': false, if (message != null) 'message': message}));

    test('offline', () {
      for (final e in [
        const NoConnectionException(),
        DioException(
            requestOptions: RequestOptions(path: '/x'),
            type: DioExceptionType.connectionError),
        Exception('Network error: Failed host lookup'),
      ]) {
        expect(epubLoadErrorMessage(e), startsWith('You are offline.'),
            reason: '$e');
      }
    });

    test('not bought, access ended, gone', () {
      expect(epubLoadErrorMessage(Exception('You have not purchased this ebook')),
          contains('free sample'));
      expect(epubLoadErrorMessage(refused(403, 'You have not purchased this ebook')),
          contains('free sample'));
      expect(
          epubLoadErrorMessage(refused(403,
              'You do not have access to this content. Please purchase the required package.')),
          'You do not have access to this content. Please purchase the required package.');
      expect(epubLoadErrorMessage(refused(403)),
          'You do not have access to this book.');
      expect(epubLoadErrorMessage(refused(404, 'Document not found')),
          'This book is no longer available.');
      expect(epubLoadErrorMessage(Exception('Book not found')),
          'This book is no longer available.');
      expect(
          epubLoadErrorMessage(Exception(
              'Your access to this content has been revoked. Please contact support.')),
          contains('revoked'));
    });

    test('a broken file and anything else', () {
      expect(epubLoadErrorMessage(const FormatException('Not an EPUB archive')),
          'This e-book file could not be read. Please contact support.');
      expect(epubLoadErrorMessage(StateError('No EPUB file URL')),
          'Could not download this e-book. Please try again.');
      expect(epubLoadErrorMessage(refused(500, 'boom')),
          'Could not download this e-book. Please try again.');
      expect(epubLoadErrorMessage(Exception('x'), sample: true),
          'This sample could not be opened.');
    });
  });

  group('location of a saved annotation', () {
    const cfi = 'epubcfi(/6/8!/4/2,/1:0,/1:14)';
    test('the server location first, else the old copy', () {
      expect(epubLocationOfRow({'location': cfi}), cfi);
      expect(
          epubLocationOfRow({
            'location': cfi,
            'bounds_data': [
              {'text': 'epubcfi(/6/2!/4/2/1:0)'}
            ]
          }),
          cfi);
      expect(
          epubLocationOfRow({
            'bounds_data': [
              {'text': cfi}
            ]
          }),
          cfi);
      expect(epubLocationOfRow({'bounds_data': []}), '');
      expect(epubLocationOfRow({'location': 'page-3'}), '');
      expect(epubLocationOfBookmark({'location': cfi, 'note': 'x'}), cfi);
      expect(epubLocationOfBookmark({'note': cfi}), cfi);
      expect(epubLocationOfBookmark({'note': 'my words'}), 'my words');
    });
  });
}
