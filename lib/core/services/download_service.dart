import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/offline_video_model.dart';
import 'package:pgme/core/services/api_service.dart';

/// The device has no room for the rest of a download.
class DownloadStorageException implements Exception {
  const DownloadStorageException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The server sent something that is not the file (a Wi-Fi sign-in page,
/// an error document), or fewer bytes than it announced.
class DownloadContentException implements Exception {
  const DownloadContentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// No data arrived for [ResumableDownload.idleTimeout]: the connection is
/// stuck (a network switch often leaves one open but dead).
class DownloadStalledException implements Exception {
  const DownloadStalledException();
  @override
  String toString() => 'The connection stopped sending data.';
}

/// What the server said about a video, with its message when it refused.
typedef VideoAccessResult = ({
  OfflineAccessCheck result,
  String? message,
  String? fileRevision,
  DateTime? fileUpdatedAt,
});

/// A stored file's exact size and when it was stored (each null when it was
/// not told).
typedef LiveFileFacts = ({int? bytes, DateTime? storedAt});

/// A time the server sent (`file_updated_at`), or null when absent or not a
/// time.
DateTime? serverFileTime(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

class DownloadService {
  static final DownloadService _instance = DownloadService._internal();
  factory DownloadService() => _instance;
  DownloadService._internal();

  final ApiService _apiService = ApiService();

  static const _storageChannel = MethodChannel('com.pgme.app/storage_info');
  bool _backupExclusionMissing = false;
  bool _dirExcludedFromBackup = false;

  /// Get the persistent downloads directory
  Future<Directory> _getDownloadsDir() async {
    final appDir = await getApplicationDocumentsDirectory();
    final downloadsDir = Directory('${appDir.path}/pgme_downloads');
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }
    // Create .nomedia file to hide from device media scanner / file browser
    final nomediaFile = File('${downloadsDir.path}/.nomedia');
    if (!await nomediaFile.exists()) {
      await nomediaFile.create();
    }
    if (!_dirExcludedFromBackup) {
      _dirExcludedFromBackup = true;
      await _excludeFromBackup(downloadsDir.path);
    }
    return downloadsDir;
  }

  /// Get video download URL from backend
  Future<Map<String, dynamic>> getVideoDownloadUrl(String videoId) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.videoDownloadUrl(videoId),
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(response.data['message'] ?? 'Failed to get download URL');
    } on DioException catch (e) {
      // No connection: passed on as is, so the download is retried (or
      // paused) like a dropped transfer, not reported as a server refusal.
      if (e.response == null && e.type != DioExceptionType.cancel) rethrow;
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to get video download URL: ${e.toString()}');
    }
  }

  /// Asks the server whether the signed-in account may watch [videoId] now
  /// (the same check streaming makes). 403 and 404 are a "no"; no answer
  /// in [timeout] (offline, slow network, server error) is "unknown".
  Future<VideoAccessResult> checkVideoAccess(String videoId,
      {Duration timeout = const Duration(seconds: 8)}) async {
    try {
      final response = await _apiService.dio
          .get(ApiConstants.videoPlayback(videoId))
          .timeout(timeout);
      final data = response.data;
      if (response.statusCode == 200 &&
          data is Map &&
          data['success'] == true) {
        final payload = data['data'];
        final playback = payload is Map ? payload['video'] : null;
        return (
          result: OfflineAccessCheck.allowed,
          message: null,
          fileRevision: playback is Map ? playback['file_revision'] as String? : null,
          fileUpdatedAt:
              playback is Map ? serverFileTime(playback['file_updated_at']) : null,
        );
      }
      return _unknownAccess;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403 || code == 404) {
        final data = e.response?.data;
        final message = data is Map ? data['message'] as String? : null;
        return (
          result: OfflineAccessCheck.denied,
          message: message,
          fileRevision: null,
          fileUpdatedAt: null,
        );
      }
      return _unknownAccess;
    } catch (_) {
      return _unknownAccess;
    }
  }

  static const VideoAccessResult _unknownAccess = (
    result: OfflineAccessCheck.unknown,
    message: null,
    fileRevision: null,
    fileUpdatedAt: null,
  );

  /// Download a file with progress tracking and optional cancellation.
  ///
  /// The file is written to `<name>.part` and renamed once complete, so a
  /// file that exists under its final name is always whole.
  ///
  /// With [resume], an interrupted download keeps its part file and the next
  /// call continues from where it stopped (HTTP Range; the server's ETag must
  /// still match, otherwise it starts again). Without it (documents), any
  /// failure removes the part file, as before.
  ///
  /// [checkSpace] is called once the size is known with the bytes still to
  /// come; return a message to stop (not enough storage).
  Future<String> downloadFile({
    required String url,
    required String fileName,
    required Function(double) onProgress,
    CancelToken? cancelToken,
    bool resume = false,
    String? fileRevision,
    Future<String?> Function(int bytesToCome)? checkSpace,
  }) async {
    final dir = await _getDownloadsDir();
    final filePath = '${dir.path}/$fileName';
    final download = ResumableDownload(
      dio: downloadDio,
      url: url,
      partPath: '$filePath.part',
      cancelToken: cancelToken,
      fileRevision: fileRevision,
      onProgress: (received, total) {
        if (total > 0) onProgress(received / total);
      },
      checkSpace: checkSpace,
    );
    try {
      await download.run(resume: resume);
      await File('$filePath.part').rename(filePath);
      await ResumableDownload.forget('$filePath.part');
    } catch (e) {
      final keep = resume &&
          !(e is DioException && e.type == DioExceptionType.cancel) &&
          e is! DownloadContentException;
      if (!keep) await discardPartial(fileName);
      rethrow;
    }
    return filePath;
  }

  /// A separate Dio without the API's base URL or auth headers (the signed
  /// file URL must not receive the student's token). Tests replace its
  /// adapter.
  @visibleForTesting
  late final Dio downloadDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 30),
    // Waiting for the first response bytes only; a stalled body is caught
    // by ResumableDownload.idleTimeout.
    receiveTimeout: const Duration(seconds: 60),
  ));

  /// What the file behind a signed [url] says about itself: its exact size
  /// and when it was stored. Asks for one byte, so it costs nothing. Null
  /// when it cannot be told (offline, an expired link, a slow network).
  Future<LiveFileFacts?> liveFileFacts(String url,
      {Duration timeout = const Duration(seconds: 6)}) async {
    final cancel = CancelToken();
    try {
      return await _liveFileFacts(url, cancel).timeout(timeout);
    } catch (error) {
      debugPrint('DownloadService: could not read the live file - $error');
      return null;
    } finally {
      // A server without Range sends the whole file: stop it.
      if (!cancel.isCancelled) cancel.cancel();
    }
  }

  Future<LiveFileFacts?> _liveFileFacts(String url, CancelToken cancel) async {
    final response = await downloadDio.get<ResponseBody>(
      url,
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Range': 'bytes=0-0'},
      ),
    );
    await response.data?.stream.listen((_) {}, onError: (_) {}).cancel();
    final bytes = response.statusCode == HttpStatus.partialContent
        ? int.tryParse(
            (response.headers.value('content-range') ?? '').split('/').last)
        : int.tryParse(response.headers.value('content-length') ?? '');
    DateTime? storedAt;
    try {
      final value = response.headers.value('last-modified');
      if (value != null) storedAt = HttpDate.parse(value);
    } on HttpException {
      storedAt = null;
    }
    if ((bytes == null || bytes <= 0) && storedAt == null) return null;
    return (bytes: bytes != null && bytes > 0 ? bytes : null, storedAt: storedAt);
  }

  /// Bytes already saved for an interrupted download of [fileName].
  Future<int> partialBytes(String fileName) async {
    final dir = await _getDownloadsDir();
    final part = File('${dir.path}/$fileName.part');
    return await part.exists() ? await part.length() : 0;
  }

  /// Removes what an interrupted download of [fileName] left behind.
  Future<void> discardPartial(String fileName) async {
    final dir = await _getDownloadsDir();
    final partPath = '${dir.path}/$fileName.part';
    try {
      final part = File(partPath);
      if (await part.exists()) await part.delete();
    } catch (_) {/* best-effort */}
    await ResumableDownload.forget(partPath);
  }

  /// Part files of video downloads nobody is waiting for any more (after a
  /// dismissed failure, or an app update), except [keep]. Freed on load.
  Future<void> removeStalePartials(Set<String> keep) async {
    try {
      final dir = await _getDownloadsDir();
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (!name.startsWith('video_')) continue;
        if (!name.endsWith('.part') && !name.endsWith('.part.json')) continue;
        final base = name.endsWith('.part.json')
            ? name.substring(0, name.length - '.part.json'.length)
            : name.substring(0, name.length - '.part'.length);
        if (keep.contains(base)) continue;
        try {
          await entity.delete();
        } catch (_) {/* best-effort */}
      }
    } catch (e) {
      debugPrint('DownloadService: stale part cleanup failed - $e');
    }
  }

  /// iOS: keeps the downloads folder (videos, PDFs, EPUBs) out of iCloud and
  /// computer backups: everything in it can be downloaded again, and paid
  /// content must not leave the app that way. Needs `excludeFromBackup` on
  /// the `com.pgme.app/storage_info` channel in AppDelegate.swift (see
  /// READER_DOWNLOADS_ROUND6_REPORT.md); until that exists this does nothing.
  Future<void> _excludeFromBackup(String path) async {
    if (!Platform.isIOS || _backupExclusionMissing) return;
    try {
      await _storageChannel
          .invokeMethod<bool>('excludeFromBackup', {'path': path});
    } on MissingPluginException {
      _backupExclusionMissing = true;
    } catch (e) {
      debugPrint('DownloadService: backup exclusion failed - $e');
    }
  }

  /// Check if a file is already downloaded
  Future<bool> isDownloaded(String fileName) async {
    final dir = await _getDownloadsDir();
    final file = File('${dir.path}/$fileName');
    return file.exists();
  }

  Future<List<String>> downloadedFileNames() async {
    final dir = await _getDownloadsDir();
    return dir.list(followLinks: false)
        .where((entry) => entry is File)
        .map((entry) => entry.uri.pathSegments.last)
        .toList();
  }

  /// Get path of a downloaded file (null if not downloaded)
  Future<String?> getDownloadedPath(String fileName) async {
    final dir = await _getDownloadsDir();
    final file = File('${dir.path}/$fileName');
    if (await file.exists()) {
      return file.path;
    }
    return null;
  }

  /// Delete a downloaded file (and any unfinished part of it)
  Future<void> deleteDownload(String fileName) async {
    final dir = await _getDownloadsDir();
    final file = File('${dir.path}/$fileName');
    if (await file.exists()) {
      await file.delete();
    }
    await discardPartial(fileName);
  }
}

/// One HTTP download into a part file, resumable with HTTP Range.
///
/// Next to the part file, `<part>.json` keeps the server's ETag and the full
/// size, so a resumed download only appends to bytes of the same file.
class ResumableDownload {
  ResumableDownload({
    required this.dio,
    required this.url,
    required this.partPath,
    required this.onProgress,
    this.cancelToken,
    this.checkSpace,
    this.fileRevision,
    this.idleTimeout = const Duration(seconds: 60),
  });

  final Dio dio;
  final String url;
  final String partPath;
  final String? fileRevision;
  final CancelToken? cancelToken;
  final void Function(int received, int total) onProgress;
  final Future<String?> Function(int bytesToCome)? checkSpace;

  /// A download that receives nothing for this long is stalled.
  final Duration idleTimeout;

  static String _metaPath(String partPath) => '$partPath.json';

  /// Deletes the resume notes for [partPath].
  static Future<void> forget(String partPath) async {
    try {
      final meta = File(_metaPath(partPath));
      if (await meta.exists()) await meta.delete();
    } catch (_) {/* best-effort */}
  }

  Future<Map<String, dynamic>?> _readMeta() async {
    try {
      final meta = File(_metaPath(partPath));
      if (!await meta.exists()) return null;
      final data = jsonDecode(await meta.readAsString());
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMeta(String? etag, int total) async {
    try {
      await File(_metaPath(partPath))
          .writeAsString(jsonEncode({
            'etag': etag,
            'total': total,
            if (fileRevision != null) 'file_revision': fileRevision,
          }));
    } catch (_) {/* resume then simply starts again */}
  }

  /// Content types that are never the file: a Wi-Fi sign-in page, an
  /// error document.
  static bool isErrorContentType(String? contentType) {
    if (contentType == null) return false;
    final type = contentType.split(';').first.trim().toLowerCase();
    return type == 'text/html' ||
        type == 'application/xml' ||
        type == 'text/xml' ||
        type == 'application/json';
  }

  /// `bytes 100-999/1000` -> (start: 100, total: 1000).
  static ({int start, int total})? parseContentRange(String? value) {
    if (value == null) return null;
    final m = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(value);
    if (m == null) return null;
    final total = int.tryParse(m.group(3)!) ?? -1;
    return (start: int.parse(m.group(1)!), total: total);
  }

  /// Downloads into [partPath]; complete when this returns.
  Future<void> run({bool resume = true}) async {
    final part = File(partPath);
    var existing = resume && await part.exists() ? await part.length() : 0;
    final meta = existing > 0 ? await _readMeta() : null;
    final etag = meta?['etag'] as String?;
    final knownTotal = (meta?['total'] as num?)?.toInt() ?? -1;

    // A part without notes (written before resume existed) cannot be
    // trusted to belong to the same file: start again.
    if (existing > 0 && (meta == null || meta['file_revision'] != fileRevision)) existing = 0;
    if (existing > 0 && knownTotal > 0 && existing == knownTotal) return;

    final headers = <String, String>{
      if (existing > 0) 'range': 'bytes=$existing-',
      if (existing > 0 && etag != null) 'if-match': etag,
    };
    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: headers,
        validateStatus: (s) => s == 200 || s == 206 || s == 412 || s == 416,
      ),
    );
    final status = response.statusCode ?? 0;
    final body = response.data;
    if (status == 412 || status == 416) {
      // The file changed on the server (412), or the part is not a valid
      // start of it (416): start from the beginning once.
      await _drain(body);
      if (existing == 0) {
        throw DioException(
            requestOptions: response.requestOptions,
            response: response,
            type: DioExceptionType.badResponse,
            message: 'The server refused the download ($status).');
      }
      await _reset(part);
      return run(resume: false);
    }
    if (body == null) {
      throw const DownloadContentException('The server sent no data.');
    }
    final contentType = response.headers.value(Headers.contentTypeHeader);
    if (isErrorContentType(contentType)) {
      await _drain(body);
      throw const DownloadContentException(
          'The network sent a web page instead of the video. If you are on '
          'a Wi-Fi that needs a sign-in, sign in and try again.');
    }

    final length = int.tryParse(
            response.headers.value(Headers.contentLengthHeader) ?? '') ??
        -1;
    var append = false;
    var total = length;
    if (status == 206) {
      final range = parseContentRange(response.headers.value('content-range'));
      if (range == null || range.start != existing) {
        // Not the part we asked for: start again.
        await _drain(body);
        await _reset(part);
        return run(resume: false);
      }
      append = true;
      total = range.total;
    } else {
      existing = 0; // 200: the whole file again
    }
    await _writeMeta(response.headers.value('etag'), total);

    if (checkSpace != null && total > 0) {
      final problem = await checkSpace!(total - existing);
      if (problem != null) {
        await _drain(body);
        throw DownloadStorageException(problem);
      }
    }

    await part.parent.create(recursive: true);
    final raf =
        await part.open(mode: append ? FileMode.append : FileMode.write);
    var received = existing;
    onProgress(received, total);
    final done = Completer<void>();
    Timer? idle;
    var pending = Future<void>.value();
    late final StreamSubscription<Uint8List> sub;
    void finish([Object? error, StackTrace? stack]) {
      idle?.cancel();
      if (done.isCompleted) return;
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error, stack);
      }
    }

    void armIdle() {
      idle?.cancel();
      idle = Timer(idleTimeout, () {
        unawaited(sub.cancel());
        finish(const DownloadStalledException());
      });
    }

    // One chunk at a time (pause while it is written), so a fast network
    // never piles data up in memory ahead of the disk.
    sub = body.stream.listen(
      (chunk) {
        sub.pause();
        pending = raf.writeFrom(chunk).then((_) {
          received += chunk.length;
          onProgress(received, total);
          if (!done.isCompleted) {
            armIdle();
            sub.resume();
          }
        }).catchError((Object e, StackTrace st) {
          unawaited(sub.cancel());
          finish(e, st);
        });
      },
      onError: (Object e, StackTrace st) => finish(e, st),
      onDone: () async {
        await pending;
        finish();
      },
      cancelOnError: true,
    );
    unawaited(cancelToken?.whenCancel.then((_) {
      unawaited(sub.cancel());
      finish(DioException(
          requestOptions: response.requestOptions,
          type: DioExceptionType.cancel,
          message: 'Download cancelled'));
    }));
    armIdle();
    try {
      await done.future;
    } finally {
      idle?.cancel();
      await pending.catchError((_) {});
      await raf.close();
    }
    if (total > 0 && received != total) {
      throw DownloadContentException(
          'The download ended early ($received of $total bytes).');
    }
  }

  Future<void> _reset(File part) async {
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
    await forget(partPath);
  }

  /// Closes a response body without reading it (it may be large).
  static Future<void> _drain(ResponseBody? body) async {
    try {
      await body?.stream.listen(null).cancel();
    } catch (_) {}
  }
}
