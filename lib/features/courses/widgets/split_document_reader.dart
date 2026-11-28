import 'package:flutter/widgets.dart';
import 'package:pgme/core/models/selectable_document.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:pgme/features/notes/screens/pdf_viewer_screen_pdfrx.dart'
    as pdfrx_reader;

/// Identifies the reader beside a video by format and document: another
/// document (or a PDF after an EPUB) gets a new reader, while rotating or
/// dragging the divider keeps the open one and its place.
Key splitReaderKey(SelectableDocument document) =>
    ValueKey('split-${document.format.name}-${document.id}');

/// The smallest size the reader pane may get along [axis]. Side by side
/// (landscape): 360 wide, so the toolbar and tool bar fit. Under the video
/// (portrait), an EPUB keeps 240 high: its toolbar, position line and tool
/// bar take about 165, and the page needs room for a few lines. A PDF keeps
/// the previous behaviour (no minimum).
double splitReaderMinExtent(SelectableDocument document, Axis axis) =>
    axis == Axis.horizontal ? 360 : (document.isEpub ? 240 : 0);

/// The reader in the pane beside a video ("Read Notes Alongside"): an EPUB
/// opens in the EPUB reader, a PDF in the pdfrx reader, both in embedded
/// mode with every annotation tool of the full-screen reader. They are
/// opened with the same document id and source as from Your Notes or the
/// e-book list, so highlights, notes, bookmarks, the reading position and a
/// downloaded copy are the same in both places.
Widget buildSplitDocumentReader(
  SelectableDocument document, {
  required VoidCallback onClose,
}) {
  if (document.isEpub) {
    return EpubViewerScreen(
      key: splitReaderKey(document),
      documentId: document.id,
      source: document.epubReaderSource,
      title: document.title,
      embedded: true,
      onClose: onClose,
    );
  }
  return pdfrx_reader.PdfViewerScreen(
    key: splitReaderKey(document),
    documentId: document.id,
    source: document.pdfReaderSource,
    title: document.title,
    embedded: true,
    onClose: onClose,
  );
}
