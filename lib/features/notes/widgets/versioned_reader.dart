import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:pgme/core/services/bookmark_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart' show isNoConnectionError;
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/highlight_service.dart';
import 'package:pgme/core/services/reader_files_service.dart';
import 'package:pgme/core/utils/reader_load_error.dart';
import 'package:pgme/core/widgets/app_back_button.dart';
import 'package:pgme/core/widgets/state_views.dart';
import 'package:pgme/features/notes/screens/epub_viewer_screen.dart';
import 'package:pgme/features/notes/screens/pdf_viewer_screen_pdfrx.dart';

/// Resolves the live format before choosing a reader, including when a
/// catalog entry was opened before an admin replaced a PDF with an EPUB.
class VersionedReader extends StatefulWidget {
  const VersionedReader({super.key, required this.item, this.onClose});

  final ReaderItem item;
  final VoidCallback? onClose;

  @override
  State<VersionedReader> createState() => _VersionedReaderState();
}

class _VersionedReaderState extends State<VersionedReader> {
  final _files = ReaderFilesService.shared;
  late Future<OpenReaderFile> _opening = _load();
  bool _updating = false;
  bool _updated = false;

  /// Progress of saving the latest edition while it opens (null: not saving).
  final _saving = ValueNotifier<double?>(null);

  /// The offline copy was replaced by the latest edition on opening.
  bool _autoUpdated = false;

  /// Notes, highlights and bookmarks from earlier editions (null: none to
  /// look for, or the reader is beside a video).
  Future<_EarlierNotes>? _earlier;

  @override
  void dispose() {
    _saving.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _updated = false;
      _autoUpdated = false;
      _earlier = null;
      _opening = _load();
    });
  }

  /// Opens the live edition. A saved copy that is outdated is replaced by
  /// it first (one download, opened from the device); if that fails the
  /// old copy stays and the latest edition opens online, with the update
  /// offered in the banner.
  Future<OpenReaderFile> _load() async {
    final item = widget.item;
    if (_files.isUpdating(item)) {
      // Being updated in the background: open the result.
      _saving.value = 0;
      await _files.whenIdle(item);
    }
    var file = await _files.open(item);
    if (file.url != null) {
      // Online: changes kept on this device for other editions are sent
      // (the reader sends those of the edition it opens).
      unawaited(EpubAnnotationStore.syncAllEditions(
        userId: file.userId,
        documentId: file.item.id,
        except: {file.edition},
      ).catchError((Object e) => debugPrint('Earlier notes not sent: $e')));
    }
    if (file.updateAvailable) {
      try {
        _saving.value = 0;
        file = await _files.saveOpened(file,
            onProgress: (progress) => _saving.value = progress);
        _autoUpdated = true;
      } catch (error) {
        debugPrint('Offline copy not updated on opening: $error');
      }
    }
    _saving.value = null;
    if (widget.onClose == null && file.edition != null) {
      _earlier = _earlierNotes(file);
    }
    return file;
  }

  void _message(String text) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _update() async {
    setState(() => _updating = true);
    try {
      final saved = await _files.save(widget.item);
      if (!mounted) return;
      setState(() => _updated = true);
      _message(saved ? 'Offline copy updated' : 'Your offline copy is up to date');
    } catch (error) {
      if (!mounted) return;
      _message(error is ReaderFileBusy
          ? error.message
          : 'Offline copy not updated. ${readerSaveErrorMessage(error)}');
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Widget _status(Widget child) {
    if (widget.onClose case final close?) {
      return Material(
        child: Column(children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
                onPressed: close,
                icon: const Icon(Icons.close),
                tooltip: 'Close reader'),
          ),
          Expanded(child: child),
        ]),
      );
    }
    return Scaffold(
      body: SafeArea(
          child: Column(children: [
        const Align(alignment: Alignment.centerLeft, child: AppBackButton()),
        Expanded(child: child),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<OpenReaderFile>(
      future: _opening,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _status(ValueListenableBuilder<double?>(
            valueListenable: _saving,
            builder: (context, progress, _) => Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(
                    value: progress == null || progress == 0 ? null : progress),
                if (progress != null) ...[
                  const SizedBox(height: 16),
                  const Text('Updating to the latest edition'),
                ],
              ]),
            ),
          ));
        }
        final file = snapshot.data;
        if (file == null) {
          return _status(AppErrorState(
            title: 'Could not open this file',
            message: _fileError(snapshot.error),
            onRetry: _reload,
          ));
        }
        if (_autoUpdated) {
          _autoUpdated = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _message('Updated to the latest edition');
          });
        }
        final item = file.item;
        final embedded = widget.onClose != null;
        final source = item.isEbook ? 'ebook' : 'document';
        final Widget reader = switch (item.format) {
          'epub' => EpubViewerScreen(
              key: ValueKey(file.cacheKey),
              documentId: item.id,
              source: source,
              title: item.title,
              embedded: embedded,
              onClose: widget.onClose,
              versionedFile: file,
              onReloadFile: _reload,
            ),
          'pdf' => PdfViewerScreen(
              key: ValueKey(file.cacheKey),
              documentId: item.id,
              source: source,
              title: item.title,
              embedded: embedded,
              onClose: widget.onClose,
              versionedFile: file,
              onReloadFile: _reload,
            ),
          _ => _status(const Center(
              child: Text('This file format cannot be opened in PGME.'))),
        };
        if (embedded) return reader;
        final showUpdate = file.updateAvailable && !_updated;
        final earlier = _earlier;
        // Always the same shape (the reader keeps its place when the
        // actions above it come and go).
        return FutureBuilder<_EarlierNotes>(
          future: earlier,
          builder: (context, notes) => _withActions(
            reader,
            showUpdate: showUpdate,
            earlier: notes.data != null && notes.data!.any ? earlier : null,
          ),
        );
      },
    );
  }

  Widget _withActions(Widget reader,
      {required bool showUpdate, Future<_EarlierNotes>? earlier}) {
    final showEarlierNotes = earlier != null;
    final showActions = showUpdate || showEarlierNotes;
    return Column(children: [
      if (showActions)
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            bottom: false,
            child: OverflowBar(
              alignment: MainAxisAlignment.center,
              children: [
                if (showUpdate)
                  TextButton.icon(
                    onPressed: _updating ? null : _update,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(_updating
                        ? 'Updating offline copy…'
                        : 'Update offline copy'),
                  ),
                if (showEarlierNotes)
                  TextButton(
                    onPressed: () => _showEarlierNotes(context, earlier),
                    child: const Text('Earlier edition notes'),
                  ),
              ],
            ),
          ),
        ),
      Expanded(
        key: const ValueKey('versioned-reader-content'),
        child: MediaQuery.removePadding(
          context: context,
          removeTop: showActions,
          child: reader,
        ),
      ),
    ]);
  }
}

String _fileError(Object? error) {
  if (error is StateError) return error.message.toString();
  if (error is TimeoutException || (error != null && isNoConnectionError(error))) {
    return 'You are offline. Connect to the internet and tap Retry.';
  }
  if (error is DioException) {
    if (error.response?.statusCode == 403) return epubLoadErrorMessage(error);
    final data = error.response?.data;
    if (data is Map && data['message'] is String)
      return data['message'] as String;
  }
  return friendlyErrorMessage(error);
}

Future<void> _showEarlierNotes(
    BuildContext context, Future<_EarlierNotes> notes) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Earlier edition notes'),
      content: SizedBox(
        width: 420,
        child: FutureBuilder<_EarlierNotes>(
          future: notes,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return const Text(
                  'Connect to load your earlier notes and bookmarks.');
            if (!snapshot.hasData)
              return const Center(
                  heightFactor: 2, child: CircularProgressIndicator());
            final earlier = snapshot.data!;
            if (earlier.remote.isEmpty && earlier.local.isEmpty && !earlier.offline)
              return const Text(
                  'There are no saved notes or bookmarks from earlier editions.');
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (earlier.offline)
                    const Text('Connect to load earlier notes saved to your account.'),
                  if (earlier.remote.isNotEmpty)
                    const Text('These locations refer to an earlier edition.'),
                  for (final row in earlier.remote)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_noteText(row)),
                      subtitle: Text(row['chapter_title'] as String? ??
                          'Page ${row['page_number']}'),
                    ),
                  for (final note in earlier.local)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(note),
                      subtitle: const Text('Saved on this device'),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Close'))
      ],
    ),
  );
}

typedef _EarlierNotes = ({List<Map<String, dynamic>> remote, List<String> local, bool offline});

extension on _EarlierNotes {
  /// The student has something from an earlier edition to look at.
  bool get any => remote.isNotEmpty || local.isNotEmpty;
}

Future<_EarlierNotes> _earlierNotes(OpenReaderFile file) async {
  final local = await EpubAnnotationStore.earlierLocalNotes(
    userId: file.userId, documentId: file.item.id, edition: file.edition!,
  );
  try {
    final rows = await Future.wait([
      BookmarkService().getBookmarks(file.item.id, includeEditions: true),
      HighlightService().getHighlights(file.item.id, includeEditions: true),
    ]);
    return (
      remote: rows.expand((items) => items).where((row) => row['reader_edition'] != file.edition).toList(),
      local: local,
      offline: false,
    );
  } catch (_) {
    return (remote: <Map<String, dynamic>>[], local: local, offline: true);
  }
}

String _noteText(Map<String, dynamic> row) {
  final note = row['note'] as String?;
  final text = row['highlighted_text'] as String?;
  if (note != null && note.isNotEmpty && !note.startsWith('epubcfi(')) {
    return text == null || text.isEmpty ? note : '$note\n$text';
  }
  return text == null || text.isEmpty ? 'Bookmark' : text;
}
