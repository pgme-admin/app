import 'package:flutter/widgets.dart';
import 'package:pgme/core/models/selectable_document.dart';
import 'package:pgme/features/courses/widgets/inline_pdf_viewer_pdfrx.dart';
import 'package:pgme/features_ios/notes/screens/epub_viewer_screen.dart';

/// The smallest size the reader pane may get along [axis]. Side by side
/// (landscape): 360 wide, so the toolbar and tool bar fit. Under the video
/// (portrait), an EPUB keeps 240 high: its toolbar, position line and tool
/// bar take about 165, and the page needs room for a few lines. A PDF keeps
/// the previous behaviour (no minimum).
double splitReaderMinExtent(SelectableDocument document, Axis axis) =>
    axis == Axis.horizontal ? 360 : (document.isEpub ? 240 : 0);

/// The reader in the pane beside a video ("Read Notes Alongside"), in the
/// `main_ios.dart` app: an EPUB opens in this tree's EPUB reader in embedded
/// mode (highlight, underline, notes, bookmarks, search, text size, theme),
/// with the same document id and source as from Your Notes or the e-book
/// list; a PDF opens in the inline pdfrx viewer, as before.
///
/// [key] identifies the open document (a new one per document), so another
/// document gets a new reader and a rotation keeps the open one.
Widget buildSplitDocumentReader(
  SelectableDocument document, {
  required Key key,
  required VoidCallback onClose,
  VoidCallback? onPdfReady,
}) {
  if (document.isEpub) {
    return EpubViewerScreen(
      key: key,
      documentId: document.id,
      source: document.epubReaderSource,
      title: document.title,
      embedded: true,
      onClose: onClose,
    );
  }
  return InlinePdfViewerPdfrx(
    key: key,
    document: document,
    onClose: onClose,
    onPdfReady: onPdfReady,
  );
}
