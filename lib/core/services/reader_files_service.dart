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
  });

  final String id;
  final String title;
  final String format;
  final bool isEbook;
  final String? revision;

  String get key => '${isEbook ? 'ebook' : 'doc'}_$id';
}

class SavedReaderFile {
  const SavedReaderFile(this.item, this.fileName, this.edition);

  final ReaderItem item;
  final String fileName;
  final String? edition;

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

bool _validPart(String value) => RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(value);
bool _validRevision(Object? value) =>
    value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
const _formats = {'pdf', 'epub', 'doc', 'docx', 'ppt', 'pptx'};

class ReaderFilesService extends ChangeNotifier {
  ReaderFilesService({
    Future<Map<String, dynamic>> Function(ReaderItem)? fetchFile,
    Future<String?> Function()? currentUser,
  })  : _fetchFile = fetchFile ?? _getFile,
        _currentUser = currentUser ?? StorageService().getUserId;

  static final shared = ReaderFilesService();
  final Future<Map<String, dynamic>> Function(ReaderItem) _fetchFile;
  final Future<String?> Function() _currentUser;
  final _disk = DownloadService();
  final Set<String> _updating = {};

  String _prefix(String userId) => 'reader_download_${userId}_';
  String _key(String userId, ReaderItem item) =>
      '${_prefix(userId)}${item.key}';
  String _filename(String userId, ReaderItem item) =>
      'reader_${userId}_${item.key}_${item.revision}.${item.format}';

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
      (error is DioException && (error.response?.statusCode ?? 0) >= 500);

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
    );
    final annotationEdition =
        _validRevision(edition) ? edition as String : null;
    // A separate entry records the cache identity without storing a signed URL.
    await prefs.setString('reader_viewed_${_key(userId, item)}',
        _encode(SavedReaderFile(latest, '', annotationEdition)));
    final path = saved != null && saved.matches(latest)
        ? await _disk.getDownloadedPath(saved.fileName)
        : null;
    return OpenReaderFile(
      item: latest,
      userId: userId,
      edition: annotationEdition,
      url: url,
      localPath: path,
      download: saved,
    );
  }

  Future<SavedReaderFile?> _lookup(
      SharedPreferences prefs, String userId, ReaderItem item) async {
    if (!_validPart(item.id)) return null;
    final saved = _read(prefs.getString(_key(userId, item)));
    if (saved != null &&
        saved.item.key == item.key &&
        saved.fileName == _filename(userId, saved.item) &&
        await _disk.isDownloaded(saved.fileName)) {
      return saved;
    }

    // Only the older EPUB filenames identify their owner. Older shared PDF
    // names cannot establish ownership and are refreshed from the server.
    final legacyName =
        epubDownloadFileName(userId, item.id, isDocument: !item.isEbook);
    final legacyPath = await _disk.getDownloadedPath(legacyName);
    if (legacyPath != null && await isEpubArchive(File(legacyPath))) {
      return SavedReaderFile(
        ReaderItem(
            id: item.id,
            title: item.title,
            format: 'epub',
            isEbook: item.isEbook),
        legacyName,
        null,
      );
    }
    return null;
  }

  Future<List<SavedReaderFile>> downloads(
      {List<ReaderItem> known = const []}) async {
    final signedIn = await _currentUser();
    if (signedIn == null || !_validPart(signedIn)) return [];
    final prefs = await SharedPreferences.getInstance();
    final items = {for (final item in known) item.key: item};
    for (final key
        in prefs.getKeys().where((key) => key.startsWith(_prefix(signedIn)))) {
      final saved = _read(prefs.getString(key));
      if (saved != null) items.putIfAbsent(saved.item.key, () => saved.item);
    }
    final legacy = RegExp(
        '^${RegExp.escape(signedIn)}_(doc|ebook)_([a-zA-Z0-9_-]+)\\.epub\$');
    for (final name in await _disk.downloadedFileNames()) {
      final match = legacy.firstMatch(name);
      if (match == null) continue;
      final ebook = match[1] == 'ebook';
      final item = ReaderItem(
        id: match[2]!,
        title: ebook ? 'Saved eBook' : 'Saved study note',
        format: 'epub',
        isEbook: ebook,
      );
      final viewed =
          _read(prefs.getString('reader_viewed_${_key(signedIn, item)}'));
      items.putIfAbsent(item.key, () => viewed?.item ?? item);
    }
    final found = await Future.wait(
        items.values.map((item) => _lookup(prefs, signedIn, item)));
    return await _currentUser() == signedIn
        ? found.whereType<SavedReaderFile>().toList()
        : [];
  }

  Future<bool> save(ReaderItem item,
      {void Function(double)? onProgress}) async {
    final userId = await _owner();
    final key = _key(userId, item);
    if (!_updating.add(key)) return false;
    try {
      final latest = await open(item);
      final url = latest.url;
      if (latest.userId != userId)
        throw StateError('The signed-in account changed.');
      if (url == null)
        throw StateError('Connect to the internet to update this download.');
      if (latest.localPath != null) return false;

      final prefs = await SharedPreferences.getInstance();
      final previousRecord = prefs.getString(key);
      final fileName = _filename(userId, latest.item);
      final path = await _disk.downloadFile(
        url: url,
        fileName: fileName,
        onProgress: onProgress ?? (_) {},
      );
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
        final saved = SavedReaderFile(latest.item, fileName, latest.edition);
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
      return true;
    } finally {
      _updating.remove(key);
    }
  }

  Future<void> remove(ReaderItem item) async {
    final userId = await _owner();
    final key = _key(userId, item);
    if (!_updating.add(key)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await _lookup(prefs, userId, item);
      if (saved == null) return;
      await _disk.deleteDownload(saved.fileName);
      await prefs.remove(key);
      notifyListeners();
    } finally {
      _updating.remove(key);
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
    final header = await file
        .openRead(0, 1024)
        .fold<List<int>>([], (a, b) => a..addAll(b));
    return latin1.decode(header).contains('%PDF-');
  }

  String _encode(SavedReaderFile value) => jsonEncode({
        'id': value.item.id,
        'title': value.item.title,
        'format': value.item.format,
        'ebook': value.item.isEbook,
        'revision': value.item.revision,
        'edition': value.edition,
        'fileName': value.fileName,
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
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
