import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart';
import 'package:pgme/core/services/epub_annotation_store.dart';
import 'package:pgme/core/services/storage_service.dart';
import 'package:pgme/core/utils/epub_file.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ReaderItem {
  const ReaderItem({
    required this.id,
    required this.title,
    required this.format,
    this.isEbook = false,
    this.revision,
    this.updatedAt,
    this.sizeMb,
  });

  final String id;
  final String title;
  final String format;
  final bool isEbook;
  final String? revision;

  /// When the server put the current file live (`file_updated_at`), null
  /// when unknown. Only used to judge copies saved without a revision.
  final DateTime? updatedAt;

  /// The current file's size in MB as the server reports it, null when
  /// unknown. Only used to judge copies saved without a revision.
  final double? sizeMb;

  String get key => '${isEbook ? 'ebook' : 'doc'}_$id';
}

class SavedReaderFile {
  const SavedReaderFile(this.item, this.fileName, this.edition,
      {this.checked = true});

  final ReaderItem item;
  final String fileName;
  final String? edition;

  /// Known to be the file of [item]'s revision. False for a copy app 2.0.8
  /// or earlier saved that nothing contradicts but nothing confirms either:
  /// it is used, not recorded, and checked again on opening.
  final bool checked;

  /// Saved by app 2.0.8 or earlier, with no revision: whether it is the live
  /// file is judged when the server is reachable (see [legacyCopyIsCurrent]).
  bool get isLegacy => item.revision == null;

  bool matches(ReaderItem latest) =>
      item.format == latest.format &&
      item.revision != null &&
      item.revision == latest.revision;
}

/// The exact file a single reader session opens. Its edition never changes
/// underneath the reader, even if an administrator publishes a replacement.
class OpenReaderFile {
  const OpenReaderFile({
    required this.item,
    required this.userId,
    this.edition,
    this.url,
    this.localPath,
    this.download,
  });

  final ReaderItem item;
  final String userId;
  final String? edition;
  final String? url;
  final String? localPath;
  final SavedReaderFile? download;

  String get cacheKey => '${userId}_${item.key}_${item.revision}';
  bool get updateAvailable =>
      url != null && download != null && !download!.matches(item);
}

/// The same book or note is already being saved or updated.
class ReaderFileBusy implements Exception {
  const ReaderFileBusy([this.message = 'Already updating']);
  final String message;

  @override
  String toString() => message;
}

/// Whether a copy saved without a revision (app 2.0.8 and earlier) is the
/// live file: false when anything known shows it is not.
///
/// - The server put a file live after the copy was downloaded
///   ([fileUpdatedAt]; unknown for files replaced before 7 Dec 2026).
/// - The sizes differ: to the byte when the stored file was asked
///   ([serverBytes]), else to the 0.01 MB the server rounds to.
///
/// When nothing can be compared it is kept as current; a copy is never
/// thrown away because the check could not run. A copy wrongly called
/// outdated costs one download; one wrongly called current stays old.
bool legacyCopyIsCurrent({
  DateTime? downloadedAt,
  int? localBytes,
  DateTime? fileUpdatedAt,
  double? serverMb,
  int? serverBytes,
}) {
  if (downloadedAt != null &&
      fileUpdatedAt != null &&
      fileUpdatedAt.isAfter(downloadedAt)) {
    return false;
  }
  if (localBytes == null) return true;
  if (serverBytes != null) return localBytes == serverBytes;
  if (serverMb != null) {
    return (localBytes / 1048576 - serverMb).abs() <= 0.0101;
  }
  return true;
}

/// What to tell the student when saving or updating an offline copy failed.
String readerSaveErrorMessage(Object error) {
  if (error is ReaderFileBusy) return error.message;
  if (error is StateError) return error.message.toString();
  if (error is DownloadContentException &&
      !error.message.startsWith('The download ended early')) {
    return 'The network sent something other than the file. If your Wi-Fi '
        'needs a sign-in, sign in and try again.';
  }
  if (error is DioException) {
    final status = error.response?.statusCode ?? 0;
    final data = error.response?.data;
    if (status >= 400 && status < 500) {
      if (data is Map && data['message'] is String) {
        return data['message'] as String;
      }
      return 'This file is not available to you right now.';
    }
  }
  if (error is FileSystemException) {
    return 'Could not save the file on this phone. Free up some space and '
        'try again.';
  }
  if (error is FormatException) {
    return 'The file could not be read. Try again later.';
  }
  return 'Could not reach the server. Check your connection and try again.';
}

bool _validPart(String value) => RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(value);
bool _validRevision(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
const _formats = {'pdf', 'epub', 'doc', 'docx', 'ppt', 'pptx'};

/// Unfinished downloads of books and notes: this app's names, and the names
/// app 2.0.8 and earlier used (`doc_<id>.pdf`, `<user>_ebook_<id>.epub`).
final _readerPart = RegExp(
    r'^(?:reader_[a-zA-Z0-9_-]+|(?:[a-zA-Z0-9_-]+_)?(?:doc|ebook)_[a-zA-Z0-9_-]+)'
    r'\.(?:pdf|epub|docx?|pptx?)\.part(?:\.json)?$');

class ReaderFilesService extends ChangeNotifier {
  ReaderFilesService({
    Future<Map<String, dynamic>> Function(ReaderItem)? fetchFile,
    Future<String?> Function()? currentUser,
    Future<void> Function(String userId, String documentId)? syncNotes,
    Future<LiveFileFacts?> Function(String url)? liveFile,
  })  : _fetchFile = fetchFile ?? _getFile,
        _liveFile = liveFile ?? DownloadService().liveFileFacts,
        _currentUser = currentUser ?? StorageService().getUserId,
        _syncNotes = syncNotes ?? _syncAllEditions;

  static final shared = ReaderFilesService();
  final Future<Map<String, dynamic>> Function(ReaderItem) _fetchFile;
  final Future<String?> Function() _currentUser;
  final Future<void> Function(String userId, String documentId) _syncNotes;
  final Future<LiveFileFacts?> Function(String url) _liveFile;
  final _disk = DownloadService();

  /// Per-account keys being saved, updated or deleted.
  final Set<String> _updating = {};

  /// Items being saved or updated (for the screens), with a way to wait.
  final Map<String, Completer<void>> _saving = {};

  /// Files being written now: their part files are never cleaned up.
  final Set<String> _activeFiles = {};

  /// Background updates waiting, latest item data first in line.
  final Map<String, ReaderItem> _queue = {};
  bool _backgroundRunning = false;

  /// Background updates that failed in this session (item and revision):
  /// not tried again by themselves; the student can still update by hand.
  final Set<String> _gaveUp = {};

  static Future<void> _syncAllEditions(String userId, String documentId) =>
      EpubAnnotationStore.syncAllEditions(
          userId: userId, documentId: documentId);

  String _prefix(String userId) => 'reader_download_${userId}_';
  String _key(String userId, ReaderItem item) =>
      '${_prefix(userId)}${item.key}';
  String _filename(String userId, ReaderItem item) =>
      'reader_${userId}_${item.key}_${item.revision}.${item.format}';

  /// The name app 2.0.8 and earlier saved [item] under. EPUB names carry
  /// their owner; PDF names do not, and such a PDF opens for whoever is
  /// signed in, as it did then (online, the server's access check still
  /// decides).
  String? _legacyName(String userId, ReaderItem item) => switch (item.format) {
        'epub' =>
          epubDownloadFileName(userId, item.id, isDocument: !item.isEbook),
        'pdf' => '${item.isEbook ? 'ebook' : 'doc'}_${item.id}.pdf',
        _ => null,
      };

  static Future<Map<String, dynamic>> _getFile(ReaderItem item) async {
    // Use the same entitlement endpoints as before, and keep HTTP status
    // distinct from a transport failure when deciding whether to go offline.
    final response = await ApiService()
        .dio
        .get(
          item.isEbook
              ? ApiConstants.activeReadViewUrl(item.id)
              : ApiConstants.documentViewUrl(item.id),
        )
        .timeout(const Duration(seconds: 8));
    return Map<String, dynamic>.from(response.data['data'] as Map);
  }

  Future<String> _owner() async {
    final id = await _currentUser();
    if (id == null || !_validPart(id)) {
      throw StateError('Sign in to open this resource.');
    }
    return id;
  }

  static bool _unreachable(Object error) =>
      isNoConnectionError(error) ||
      error is TimeoutException ||
      error is SocketException ||
      error is DownloadStalledException ||
      (error is DioException && (error.response?.statusCode ?? 0) >= 500);

  /// Whether [item] is being saved or updated now.
  bool isUpdating(ReaderItem item) => _saving.containsKey(item.key);

  /// Completes when no save or update of [item] is running.
  Future<void> whenIdle(ReaderItem item) =>
      _saving[item.key]?.future ?? Future.value();

  Future<OpenReaderFile> open(ReaderItem item) async {
    if (!_validPart(item.id)) throw StateError('This file is unavailable.');
    final userId = await _owner();
    final prefs = await SharedPreferences.getInstance();
    final saved = await _lookup(prefs, userId, item);
    final blockedKey = 'reader_blocked_${_key(userId, item)}';
    late final Map<String, dynamic> data;
    try {
      data = await _fetchFile(item);
    } catch (error) {
      final status = error is DioException ? error.response?.statusCode : null;
      if (status == 403 || status == 404) await prefs.setBool(blockedKey, true);
      if (await _currentUser() != userId) rethrow;
      if (_unreachable(error) && prefs.getBool(blockedKey) != true) {
        if (saved != null) {
          final path = await _disk.getDownloadedPath(saved.fileName);
          if (path != null) {
            return OpenReaderFile(
              item: saved.item,
              userId: userId,
              edition: saved.edition,
              localPath: path,
              download: saved,
            );
          }
        }
        final viewed =
            _read(prefs.getString('reader_viewed_${_key(userId, item)}'));
        if (viewed != null) {
          return OpenReaderFile(
              item: viewed.item, userId: userId, edition: viewed.edition);
        }
      }
      rethrow;
    }
    if (await _currentUser() != userId)
      throw StateError('The signed-in account changed.');
    if (prefs.containsKey(blockedKey)) await prefs.remove(blockedKey);

    final url = data['url'] as String?;
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw StateError('This file is unavailable.');
    }
    final revision = data['file_revision'];
    final edition = data['reader_edition'];
    final format =
        ((data['file_format'] as String?) ?? item.format).toLowerCase();
    if (!_formats.contains(format))
      throw StateError('This file format is unsupported.');
    final size = data['file_size_mb'];
    final latest = ReaderItem(
      id: item.id,
      title: data['title'] as String? ?? item.title,
      format: format,
      isEbook: item.isEbook,
      revision: _validRevision(revision)
          ? revision as String
          : sha256
              .convert(utf8.encode('$format|${uri.origin}${uri.path}'))
              .toString(),
      updatedAt: serverFileTime(data['file_updated_at']),
      sizeMb: size is num && size > 0 ? size.toDouble() : null,
    );
    final annotationEdition =
        _validRevision(edition) ? edition as String : null;
    // A separate entry records the cache identity without storing a signed URL.
    await prefs.setString('reader_viewed_${_key(userId, item)}',
        _encode(SavedReaderFile(latest, '', annotationEdition)));
    final copy = saved == null
        ? null
        : await _judgeLegacy(prefs, userId, saved, latest, annotationEdition,
            url: url);
    final path = copy != null && copy.matches(latest)
        ? await _disk.getDownloadedPath(copy.fileName)
        : null;
    return OpenReaderFile(
      item: latest,
      userId: userId,
      edition: annotationEdition,
      url: url,
      localPath: path,
      download: copy,
    );
  }

  Future<SavedReaderFile?> _lookup(
      SharedPreferences prefs, String userId, ReaderItem item) async {
    if (!_validPart(item.id)) return null;
    final saved = _read(prefs.getString(_key(userId, item)));
    if (saved != null &&
        saved.item.key == item.key &&
        (saved.fileName == _filename(userId, saved.item) ||
            // A 2.0.8 copy recorded by the first 2.0.9 builds, which did
            // not check it, is judged again.
            saved.checked && saved.fileName == _legacyName(userId, saved.item)) &&
        await _disk.isDownloaded(saved.fileName)) {
      return saved;
    }
    return _legacy(userId, item);
  }

  /// A copy app 2.0.8 or earlier saved (no revision), left where it is.
  Future<SavedReaderFile?> _legacy(String userId, ReaderItem item) async {
    for (final format in const ['epub', 'pdf']) {
      final candidate = ReaderItem(
          id: item.id,
          title: item.title,
          format: format,
          isEbook: item.isEbook);
      final name = _legacyName(userId, candidate)!;
      final path = await _disk.getDownloadedPath(name);
      if (path == null) continue;
      final file = File(path);
      final readable = format == 'epub'
          ? await isEpubArchive(file)
          : await _isPdf(file);
      if (readable) return SavedReaderFile(candidate, name, null);
    }
    return null;
  }

  /// A copy saved without a revision that is the live file ([latest]) is
  /// recorded under the latest revision (its file keeps its name), so later
  /// checks compare revisions. One that is known to be older is answered
  /// unchanged.
  ///
  /// The server does not know when files replaced before 7 Dec 2026 went
  /// live. For those the stored file itself is asked ([url], its signed
  /// link); without an answer the copy is used but not recorded, so it is
  /// asked again next time.
  Future<SavedReaderFile> _judgeLegacy(SharedPreferences prefs, String userId,
      SavedReaderFile saved, ReaderItem latest, String? edition,
      {String? url}) async {
    if (!saved.isLegacy ||
        !_validRevision(latest.revision) ||
        saved.item.format != latest.format) {
      return saved;
    }
    final path = await _disk.getDownloadedPath(saved.fileName);
    if (path == null) return saved;
    final file = File(path);
    DateTime? downloadedAt;
    int? localBytes;
    try {
      downloadedAt = await file.lastModified();
      localBytes = await file.length();
    } on FileSystemException catch (error) {
      debugPrint('Could not read the offline copy: $error');
    }
    bool isCurrent([LiveFileFacts? live]) => legacyCopyIsCurrent(
          downloadedAt: downloadedAt,
          localBytes: localBytes,
          fileUpdatedAt: latest.updatedAt ?? live?.storedAt,
          serverMb: latest.sizeMb,
          serverBytes: live?.bytes,
        );
    if (!isCurrent()) return saved;
    final bool checked;
    if (downloadedAt != null && latest.updatedAt != null) {
      checked = true;
    } else {
      final live = url == null ? null : await _liveFile(url);
      if (live != null && !isCurrent(live)) return saved;
      checked = live != null;
    }
    if (await _currentUser() != userId) return saved;
    if (!checked) {
      return SavedReaderFile(latest, saved.fileName, null, checked: false);
    }
    final adopted = SavedReaderFile(latest, saved.fileName, edition);
    try {
      if (!await prefs.setString(_key(userId, latest), _encode(adopted))) {
        return saved;
      }
    } catch (error) {
      debugPrint('Could not record the offline copy: $error');
      return saved;
    }
    return adopted;
  }

  /// The signed-in account's saved books and notes. [known] is item data
  /// from the server: with it, copies saved without a revision are judged
  /// (see [legacyCopyIsCurrent]).
  Future<List<SavedReaderFile>> downloads(
      {List<ReaderItem> known = const []}) async {
    final signedIn = await _currentUser();
    if (signedIn == null || !_validPart(signedIn)) return [];
    final prefs = await SharedPreferences.getInstance();
    final live = {for (final item in known) item.key: item};
    final items = {...live};
    for (final key
        in prefs.getKeys().where((key) => key.startsWith(_prefix(signedIn)))) {
      final saved = _read(prefs.getString(key));
      if (saved != null) items.putIfAbsent(saved.item.key, () => saved.item);
    }
    final legacyEpub = RegExp(
        '^${RegExp.escape(signedIn)}_(doc|ebook)_([a-zA-Z0-9_-]+)\\.epub\$');
    final legacyPdf = RegExp(r'^(doc|ebook)_([a-zA-Z0-9_-]+)\.pdf$');
    for (final name in await _disk.downloadedFileNames()) {
      final match = legacyEpub.firstMatch(name) ?? legacyPdf.firstMatch(name);
      if (match == null) continue;
      final ebook = match[1] == 'ebook';
      final item = ReaderItem(
        id: match[2]!,
        title: ebook ? 'Saved eBook' : 'Saved study note',
        format: name.endsWith('.epub') ? 'epub' : 'pdf',
        isEbook: ebook,
      );
      final viewed =
          _read(prefs.getString('reader_viewed_${_key(signedIn, item)}'));
      items.putIfAbsent(item.key, () => viewed?.item ?? item);
    }
    final found = await Future.wait(items.values.map((item) async {
      final saved = await _lookup(prefs, signedIn, item);
      final latest = live[item.key];
      if (saved == null || latest == null) return saved;
      return _judgeLegacy(
          prefs, signedIn, saved, latest, _viewedEdition(prefs, signedIn, latest));
    }));
    return await _currentUser() == signedIn
        ? found.whereType<SavedReaderFile>().toList()
        : [];
  }

  /// The edition last opened online, when it is [latest]'s file.
  String? _viewedEdition(
      SharedPreferences prefs, String userId, ReaderItem latest) {
    final viewed =
        _read(prefs.getString('reader_viewed_${_key(userId, latest)}'));
    return viewed != null && viewed.item.revision == latest.revision
        ? viewed.edition
        : null;
  }

  bool _begin(String key, ReaderItem item) {
    if (!_updating.add(key)) return false;
    _saving[item.key] = Completer<void>();
    notifyListeners();
    return true;
  }

  void _end(String key, ReaderItem item) {
    _updating.remove(key);
    _saving.remove(item.key)?.complete();
    notifyListeners();
  }

  /// Saves the live edition of [item] as its offline copy (replacing an
  /// older one only once the new one is verified). False when the saved
  /// copy already is the live edition. Throws [ReaderFileBusy] while the
  /// same item is being saved.
  Future<bool> save(ReaderItem item,
      {void Function(double)? onProgress}) async {
    final userId = await _owner();
    final key = _key(userId, item);
    if (!_begin(key, item)) throw const ReaderFileBusy();
    try {
      final latest = await open(item);
      if (latest.userId != userId)
        throw StateError('The signed-in account changed.');
      // Offline (the saved copy opened instead): tried again when online.
      if (latest.url == null) throw const NoConnectionException();
      if (latest.localPath != null) return false;
      await _download(latest, key, onProgress);
      return true;
    } finally {
      _end(key, item);
    }
  }

  /// Saves the edition [file] was just opened with (online, its saved copy
  /// outdated) as the offline copy, and answers it opened from the device,
  /// so the reader downloads it once. The old copy stays if this fails.
  Future<OpenReaderFile> saveOpened(OpenReaderFile file,
      {void Function(double)? onProgress}) async {
    final userId = await _owner();
    if (file.userId != userId) {
      throw StateError('The signed-in account changed.');
    }
    if (file.url == null) throw const NoConnectionException();
    final key = _key(userId, file.item);
    if (!_begin(key, file.item)) throw const ReaderFileBusy();
    try {
      final saved = await _download(file, key, onProgress);
      final path = await _disk.getDownloadedPath(saved.fileName);
      if (path == null) {
        throw const FileSystemException('The saved file is missing.');
      }
      return OpenReaderFile(
        item: file.item,
        userId: userId,
        edition: file.edition,
        url: file.url,
        localPath: path,
        download: saved,
      );
    } finally {
      _end(key, file.item);
    }
  }

  /// Downloads [latest] to a part file, verifies it, records it, and only
  /// then deletes the copy it replaces.
  Future<SavedReaderFile> _download(OpenReaderFile latest, String key,
      void Function(double)? onProgress) async {
    final userId = latest.userId;
    final prefs = await SharedPreferences.getInstance();
    final previousRecord = prefs.getString(key);
    final fileName = _filename(userId, latest.item);
    _activeFiles.add(fileName);
    final String path;
    try {
      path = await _disk.downloadFile(
        url: latest.url!,
        fileName: fileName,
        onProgress: onProgress ?? (_) {},
      );
    } finally {
      _activeFiles.remove(fileName);
    }
    final saved = SavedReaderFile(latest.item, fileName, latest.edition);
    try {
      final file = File(path);
      final valid = switch (latest.item.format) {
        'epub' => await isEpubArchive(file),
        'pdf' => await _isPdf(file),
        _ => await file.length() > 0,
      };
      if (!valid)
        throw const FormatException('The downloaded file could not be read.');
      if (await _currentUser() != userId)
        throw StateError('The signed-in account changed.');
      // Notes made offline in any edition reach the account before the copy
      // moves to this edition; what cannot be sent stays queued.
      await _sendEarlierNotes(userId, latest.item.id);
      if (!await prefs.setString(key, _encode(saved))) {
        throw const FileSystemException('Could not save the download.');
      }
    } catch (_) {
      if (previousRecord != prefs.getString(key)) {
        try {
          if (previousRecord == null) {
            await prefs.remove(key);
          } else {
            await prefs.setString(key, previousRecord);
          }
        } catch (error) {
          debugPrint('Could not restore the offline file reference: $error');
        }
      }
      await _delete(fileName);
      rethrow;
    }
    final previous = latest.download;
    if (previous != null && previous.fileName != fileName)
      await _delete(previous.fileName);
    notifyListeners();
    return saved;
  }

  Future<void> _sendEarlierNotes(String userId, String documentId) async {
    try {
      await _syncNotes(userId, documentId)
          .timeout(const Duration(seconds: 20));
    } catch (error) {
      debugPrint('Earlier notes stay queued on this device: $error');
    }
  }

  /// Brings saved copies that [latest] (fresh item data from the server)
  /// shows to be outdated up to date, one at a time, in the background.
  /// Items given while a run is going on join its queue. Stops when the
  /// server cannot be reached; the next list load tries again.
  Future<void> updateOutdated(List<ReaderItem> latest) async {
    for (final item in latest) {
      if (item.revision != null && _validPart(item.id)) _queue[item.key] = item;
    }
    if (_backgroundRunning || _queue.isEmpty) return;
    _backgroundRunning = true;
    try {
      final userId = await _currentUser();
      if (userId == null || !_validPart(userId)) return;
      final prefs = await SharedPreferences.getInstance();
      while (_queue.isNotEmpty) {
        final item = _queue.remove(_queue.keys.first)!;
        if (await _currentUser() != userId) return;
        final tried = '${item.key}|${item.revision}';
        if (isUpdating(item) || _gaveUp.contains(tried)) continue;
        final saved = await _lookup(prefs, userId, item);
        if (saved == null) continue;
        final copy = await _judgeLegacy(
            prefs, userId, saved, item, _viewedEdition(prefs, userId, item));
        if (copy.matches(item) && copy.checked) continue;
        try {
          // Not known for sure: ask the stored file, quietly.
          if (copy.matches(item) && !(await open(item)).updateAvailable) {
            continue;
          }
          await save(item);
        } on ReaderFileBusy {
          continue;
        } catch (error) {
          debugPrint('Background update of ${item.key} stopped: $error');
          if (_unreachable(error) || error is FileSystemException) return;
          _gaveUp.add(tried);
        }
      }
    } finally {
      _queue.clear();
      _backgroundRunning = false;
    }
  }

  /// Deletes the offline copy. Throws [ReaderFileBusy] while it is being
  /// updated.
  Future<void> remove(ReaderItem item) async {
    final userId = await _owner();
    final key = _key(userId, item);
    if (!_updating.add(key)) {
      throw const ReaderFileBusy(
          'This file is being updated. Delete it when the update finishes.');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await _lookup(prefs, userId, item);
      if (saved == null) return;
      await _disk.deleteDownload(saved.fileName);
      await prefs.remove(key);
      // A copy app 2.0.8 saved of an earlier format (the PDF a chapter was
      // before its EPUB) goes too, or it would come back in its place.
      for (var older = await _legacy(userId, item);
          older != null;
          older = await _legacy(userId, item)) {
        await _disk.deleteDownload(older.fileName);
      }
      notifyListeners();
    } finally {
      _updating.remove(key);
    }
  }

  /// Unfinished book and note downloads (the app was closed in the middle),
  /// except any being written now. Run at startup.
  Future<void> removeStalePartials() async {
    try {
      for (final name in await _disk.downloadedFileNames()) {
        if (!_readerPart.hasMatch(name)) continue;
        final base = name.substring(0, name.indexOf('.part'));
        if (_activeFiles.contains(base)) continue;
        await _disk.discardPartial(base);
      }
    } catch (error) {
      debugPrint('Could not clean up unfinished reader downloads: $error');
    }
  }

  Future<void> _delete(String fileName) async {
    try {
      await _disk.deleteDownload(fileName);
    } on FileSystemException catch (error) {
      debugPrint('Could not clean up an old reader download: $error');
    }
  }

  Future<bool> _isPdf(File file) async {
    try {
      final header = await file
          .openRead(0, 1024)
          .fold<List<int>>([], (a, b) => a..addAll(b));
      return latin1.decode(header).contains('%PDF-');
    } on FileSystemException {
      return false;
    }
  }

  String _encode(SavedReaderFile value) => jsonEncode({
        'id': value.item.id,
        'title': value.item.title,
        'format': value.item.format,
        'ebook': value.item.isEbook,
        'revision': value.item.revision,
        'edition': value.edition,
        'fileName': value.fileName,
        'checked': value.checked,
      });

  SavedReaderFile? _read(String? value) {
    if (value == null) return null;
    try {
      final data = jsonDecode(value) as Map<String, dynamic>;
      final id = data['id'] as String;
      final format = data['format'] as String;
      final revision = data['revision'];
      if (!_validPart(id) ||
          !_formats.contains(format) ||
          !_validRevision(revision)) return null;
      return SavedReaderFile(
        ReaderItem(
            id: id,
            title: data['title'] as String,
            format: format,
            isEbook: data['ebook'] == true,
            revision: revision as String),
        data['fileName'] as String,
        _validRevision(data['edition']) ? data['edition'] as String : null,
        checked: data['checked'] == true ||
            (data['fileName'] as String).startsWith('reader_'),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
