import 'package:pgme/core/models/ebook_access_model.dart';
import 'package:pgme/core/models/library_item_model.dart';

enum DocumentSource { library, ebook }

/// The reader a document opens in beside a video.
enum DocumentFormat { pdf, epub }

/// Unified document type used by the document picker and inline PDF viewer.
/// Wraps both [LibraryItemModel] (user's saved notes) and [EbookAccessModel]
/// (purchased ebooks) into a single type.
class SelectableDocument {
  final String id;
  final String title;
  final String? thumbnailUrl;
  final int? pageCount;
  final double? fileSizeMb;
  final DocumentSource source;

  /// PDF or EPUB, from the server's `file_format` / `ebook_file_format`
  /// (see [readableFormat]). Documents saved before formats existed are PDF.
  final DocumentFormat format;

  const SelectableDocument({
    required this.id,
    required this.title,
    this.thumbnailUrl,
    this.pageCount,
    this.fileSizeMb,
    required this.source,
    this.format = DocumentFormat.pdf,
  });

  factory SelectableDocument.fromLibraryItem(LibraryItemModel item) {
    return SelectableDocument(
      id: item.documentId,
      title: item.title,
      thumbnailUrl: item.previewUrl,
      pageCount: item.pageCount,
      fileSizeMb: item.fileSizeMb,
      source: DocumentSource.library,
      format: readableFormat(item.fileFormat, url: item.fileUrl) ??
          DocumentFormat.pdf,
    );
  }

  factory SelectableDocument.fromEbook(EbookAccessModel ebook) {
    return SelectableDocument(
      id: ebook.bookId,
      title: ebook.title,
      thumbnailUrl: ebook.thumbnailUrl,
      pageCount: ebook.pages,
      fileSizeMb: ebook.ebookFileSizeMb,
      source: DocumentSource.ebook,
      format: readableFormat(ebook.ebookFileFormat) ?? DocumentFormat.pdf,
    );
  }

  bool get isEpub => format == DocumentFormat.epub;

  /// The `source` the full-screen EPUB reader is opened with for this
  /// document (Your Notes: 'document'; e-books: 'ebook'). The pane beside a
  /// video uses the same one, so both share the reading position, the
  /// downloaded copy and the notes.
  String get epubReaderSource =>
      source == DocumentSource.ebook ? 'ebook' : 'document';

  /// The `source` the PDF reader is opened with (null: a document).
  String? get pdfReaderSource =>
      source == DocumentSource.ebook ? 'ebook' : null;

  String get formatLabel => isEpub ? 'EPUB' : 'PDF';

  /// Which reader can open a file, from what the server says it is
  /// ([declared]: `file_format` of a document, `ebook_file_format` of an
  /// e-book) and, when that is missing or unclear, the file's name in [url].
  ///
  /// - 'epub' (any case, '.epub', 'application/epub+zip'): EPUB.
  /// - 'pdf', or nothing: PDF, unless the file itself is an `.epub`. Library
  ///   rows read a missing `file_format` as 'pdf', so a declared 'pdf' alone
  ///   cannot tell an old document from a real PDF.
  /// - Another format (doc, docx, ppt, pptx): null, there is no reader for it
  ///   beside a video, unless the file is an `.epub` or `.pdf`.
  static DocumentFormat? readableFormat(String? declared, {String? url}) {
    final kind = _normalise(declared);
    final ext = _extensionOf(url);
    if (kind == 'epub') return DocumentFormat.epub;
    if (kind == 'pdf' || kind.isEmpty) {
      if (ext == 'epub') return DocumentFormat.epub;
      if (kind.isEmpty && _unreadable.contains(ext)) return null;
      return DocumentFormat.pdf;
    }
    if (ext == 'epub') return DocumentFormat.epub;
    if (ext == 'pdf') return DocumentFormat.pdf;
    return null;
  }

  static const _unreadable = {'doc', 'docx', 'ppt', 'pptx'};

  static String _normalise(String? value) {
    var v = (value ?? '').trim().toLowerCase();
    if (v.startsWith('.')) v = v.substring(1);
    if (v == 'application/epub+zip' || v == 'epub2' || v == 'epub3') {
      return 'epub';
    }
    if (v == 'application/pdf') return 'pdf';
    return v;
  }

  /// The extension of the file a URL (or plain file name) points at, without
  /// its query or fragment: `.../books/abc.EPUB?X-Amz-...` gives 'epub'.
  static String _extensionOf(String? url) {
    if (url == null || url.trim().isEmpty) return '';
    var path = url.trim();
    final uri = Uri.tryParse(path);
    if (uri != null && uri.path.isNotEmpty) path = uri.path;
    final cut = path.indexOf(RegExp(r'[?#]'));
    if (cut >= 0) path = path.substring(0, cut);
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Kept on the device so the picker still lists documents offline (a
  /// downloaded book then opens without internet).
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (thumbnailUrl != null) 'thumbnail_url': thumbnailUrl,
        if (pageCount != null) 'page_count': pageCount,
        if (fileSizeMb != null) 'file_size_mb': fileSizeMb,
        'source': source.name,
        'format': format.name,
      };

  /// Null for anything that is not a document saved by [toJson].
  static SelectableDocument? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final title = raw['title'];
    if (id is! String || id.isEmpty || title is! String) return null;
    final size = raw['file_size_mb'];
    final pages = raw['page_count'];
    final thumb = raw['thumbnail_url'];
    return SelectableDocument(
      id: id,
      title: title,
      thumbnailUrl: thumb is String ? thumb : null,
      pageCount: pages is int ? pages : null,
      fileSizeMb: size is num ? size.toDouble() : null,
      source: raw['source'] == DocumentSource.ebook.name
          ? DocumentSource.ebook
          : DocumentSource.library,
      format: raw['format'] == DocumentFormat.epub.name
          ? DocumentFormat.epub
          : DocumentFormat.pdf,
    );
  }

  String get formattedFileSize {
    if (fileSizeMb == null) return '';
    if (fileSizeMb! < 1) {
      return '${(fileSizeMb! * 1024).toStringAsFixed(0)} KB';
    }
    return '${fileSizeMb!.toStringAsFixed(1)} MB';
  }

  String get pageCountText {
    if (pageCount == null) return '';
    return '$pageCount ${pageCount == 1 ? 'page' : 'pages'}';
  }
}
