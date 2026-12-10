import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:pgme/core/models/ebook_access_model.dart';
import 'package:pgme/core/models/library_item_model.dart';
import 'package:pgme/core/models/selectable_document.dart';
import 'package:pgme/core/services/dashboard_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart';
import 'package:pgme/core/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Modal bottom sheet that shows the user's accessible documents (library
/// notes + purchased ebooks, PDF and EPUB) and lets them pick one to open
/// beside the video.
class DocumentPickerSheet extends StatefulWidget {
  final void Function(SelectableDocument) onDocumentSelected;

  const DocumentPickerSheet({
    super.key,
    required this.onDocumentSelected,
  });

  @override
  State<DocumentPickerSheet> createState() => _DocumentPickerSheetState();

  /// The documents that can be read beside a video: PDFs and EPUBs (Word and
  /// PowerPoint files have no reader here), each with its format.
  static ({List<SelectableDocument> library, List<SelectableDocument> ebooks})
      pickable(List<LibraryItemModel> library, List<EbookAccessModel> ebooks) {
    return (
      library: [
        for (final item in library)
          if (SelectableDocument.readableFormat(item.fileFormat,
                  url: item.fileUrl) !=
              null)
            SelectableDocument.fromLibraryItem(item),
      ],
      ebooks: [
        for (final ebook in ebooks)
          if (SelectableDocument.readableFormat(ebook.ebookFileFormat) != null)
            SelectableDocument.fromEbook(ebook),
      ],
    );
  }

  /// Where the last list is kept for [userId] (one list per account).
  static String cacheKey(String userId) => 'split_picker_documents_$userId';
}

class _DocumentPickerSheetState extends State<DocumentPickerSheet> {
  List<SelectableDocument> _libraryDocs = [];
  List<SelectableDocument> _ebookDocs = [];
  bool _isLoading = true;
  String? _error;

  /// The list could not be refreshed: the one from the last visit is shown.
  bool _showingSaved = false;

  @override
  void initState() {
    super.initState();
    _loadDocuments();
  }

  Future<void> _loadDocuments() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    String? userId;
    try {
      userId = await StorageService().getUserId();
    } catch (_) {}

    try {
      final results = await Future.wait([
        DashboardService().getUserLibrary(),
        EbookAccessService().getUserAccessibleEbooks(),
      ]);

      final libraryItems = results[0] as List<LibraryItemModel>;
      final ebooks = results[1] as List<EbookAccessModel>;
      final docs = DocumentPickerSheet.pickable(libraryItems, ebooks);

      if (!mounted) return;

      setState(() {
        _libraryDocs = docs.library;
        _ebookDocs = docs.ebooks;
        _showingSaved = false;
        _isLoading = false;
      });
      if (userId != null) await _save(userId, docs.library, docs.ebooks);
    } catch (e) {
      // Offline (or the server failed): the list from the last visit, so a
      // downloaded book can still be read beside a downloaded lecture.
      final saved = userId == null ? null : await _restore(userId);
      if (!mounted) return;
      setState(() {
        if (saved != null) {
          _libraryDocs = saved.library;
          _ebookDocs = saved.ebooks;
          _showingSaved = true;
        } else {
          _error = e.toString().replaceAll('Exception: ', '');
        }
        _isLoading = false;
      });
    }
  }

  Future<void> _save(String userId, List<SelectableDocument> library,
      List<SelectableDocument> ebooks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          DocumentPickerSheet.cacheKey(userId),
          jsonEncode({
            'library': [for (final d in library) d.toJson()],
            'ebooks': [for (final d in ebooks) d.toJson()],
          }));
    } catch (_) {}
  }

  Future<({List<SelectableDocument> library, List<SelectableDocument> ebooks})?>
      _restore(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(DocumentPickerSheet.cacheKey(userId));
      if (raw == null) return null;
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      List<SelectableDocument> list(Object? items) => [
            for (final item in (items is List ? items : const []))
              if (SelectableDocument.fromJson(item) case final doc?) doc
          ];
      final library = list(data['library']);
      final ebooks = list(data['ebooks']);
      if (library.isEmpty && ebooks.isEmpty) return null;
      return (library: library, ebooks: ebooks);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.3,
      maxChildSize: 0.85,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF1E1E2E),
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              // Drag handle
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              // Header
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Open a document',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'Poppins',
                    ),
                  ),
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              // Content
              Expanded(
                child: _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white54))
                    : _error != null
                        ? _buildError()
                        : _libraryDocs.isEmpty && _ebookDocs.isEmpty
                            ? _buildEmpty()
                            : _buildList(scrollController),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white38, size: 40),
            const SizedBox(height: 12),
            Text(
              _error ?? 'Failed to load documents',
              style: const TextStyle(color: Colors.white54, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: _loadDocuments,
              child: const Text('Retry',
                  style: TextStyle(color: Color(0xFF00BEFA))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_book, color: Colors.white24, size: 48),
            SizedBox(height: 12),
            Text(
              'No documents available',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 14,
                fontFamily: 'Poppins',
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Add notes to your library or purchase ebooks to see them here.',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 12,
                fontFamily: 'Poppins',
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(ScrollController scrollController) {
    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        if (_showingSaved) _buildSavedListNote(),
        if (_libraryDocs.isNotEmpty) ...[
          _buildSectionHeader('My Notes', _libraryDocs.length),
          ..._libraryDocs.map(_buildDocumentTile),
        ],
        if (_ebookDocs.isNotEmpty) ...[
          if (_libraryDocs.isNotEmpty) const SizedBox(height: 8),
          _buildSectionHeader('My eBooks', _ebookDocs.length),
          ..._ebookDocs.map(_buildDocumentTile),
        ],
      ],
    );
  }

  Widget _buildSectionHeader(String title, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Text(
        '$title ($count)',
        style: const TextStyle(
          color: Colors.white38,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFamily: 'Poppins',
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  /// Offline: says the list is the saved one and what will open.
  Widget _buildSavedListNote() {
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_outlined,
                color: Colors.white54, size: 18),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Could not refresh your documents. This is the list from your '
                'last visit; downloaded books open without internet.',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  height: 1.35,
                  fontFamily: 'Poppins',
                ),
              ),
            ),
            TextButton(
              onPressed: _loadDocuments,
              child: const Text('Retry',
                  style: TextStyle(color: Color(0xFF00BEFA))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDocumentTile(SelectableDocument doc) {
    // No file format (PDF, EPUB) for students (Aviraj, 28 Nov 2026)
    final subtitle = [
      doc.pageCountText,
      doc.formattedFileSize,
    ].where((s) => s.isNotEmpty).join('  •  ');

    return ListTile(
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          doc.source == DocumentSource.library
              ? Icons.description
              : Icons.menu_book,
          color: Colors.white38,
          size: 20,
        ),
      ),
      title: Text(
        doc.title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontFamily: 'Poppins',
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: subtitle.isNotEmpty
          ? Text(
              subtitle,
              style: const TextStyle(
                color: Colors.white38,
                fontSize: 12,
                fontFamily: 'Poppins',
              ),
            )
          : null,
      trailing: const Icon(Icons.chevron_right, color: Colors.white24, size: 20),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      onTap: () {
        Navigator.of(context).pop();
        widget.onDocumentSelected(doc);
      },
    );
  }
}
