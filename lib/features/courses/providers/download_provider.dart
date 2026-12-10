import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pgme/core/models/offline_video_model.dart';
import 'package:pgme/core/services/background_task_service.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/download_notification_service.dart';
import 'package:pgme/core/services/offline_storage_service.dart';
import 'package:pgme/core/services/storage_helper.dart';
import 'package:pgme/core/services/storage_service.dart';

/// Holds metadata needed to start/retry a download
class DownloadParams {
  final String videoId;
  final String title;
  final String? thumbnailUrl;
  final String facultyName;
  final int durationSeconds;
  final String? moduleName;
  final String? seriesName;

  /// The account that started it (null in params saved by older builds).
  final String? userId;
  final bool replacement;
  final bool alternateFile;

  String get fileName => alternateFile ? 'video_${videoId}_update.mp4' : 'video_$videoId.mp4';

  DownloadParams({
    required this.videoId,
    required this.title,
    this.thumbnailUrl,
    this.facultyName = '',
    this.durationSeconds = 0,
    this.moduleName,
    this.seriesName,
    this.userId,
    this.replacement = false,
    this.alternateFile = false,
  });

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'title': title,
    'thumbnailUrl': thumbnailUrl,
    'facultyName': facultyName,
    'durationSeconds': durationSeconds,
    'moduleName': moduleName,
    'seriesName': seriesName,
    if (userId != null) 'userId': userId,
    if (replacement) 'replacement': true,
    if (alternateFile) 'alternateFile': true,
  };

  factory DownloadParams.fromJson(Map<String, dynamic> json) => DownloadParams(
    videoId: json['videoId'] as String,
    title: json['title'] as String,
    thumbnailUrl: json['thumbnailUrl'] as String?,
    facultyName: json['facultyName'] as String? ?? '',
    durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
    moduleName: json['moduleName'] as String?,
    seriesName: json['seriesName'] as String?,
    userId: json['userId'] as String?,
    replacement: json['replacement'] == true,
    alternateFile: json['alternateFile'] == true,
  );
}

/// Info about a download failure for UI callbacks
class DownloadFailureInfo {
  final String videoId;
  final String title;
  final String errorMessage;
  DownloadFailureInfo({required this.videoId, required this.title, required this.errorMessage});
}

/// How a download (or an update of a saved lecture) ended.
enum DownloadOutcome {
  /// Saved: a new download, or a newer lecture replaced the saved one.
  saved,

  /// Nothing to download: already saved and, for an update, the saved copy
  /// is the live lecture.
  upToDate,

  /// It is already downloading.
  busy,

  /// The student cancelled it.
  cancelled,

  /// Interrupted with the app in the background; it resumes on return.
  paused,

  /// It failed (see [DownloadProvider.failedDownloads]).
  failed,
}

/// What went wrong with a download, and what to do about it.
enum DownloadErrorKind {
  /// The student cancelled it.
  cancelled,

  /// The connection dropped while the app was in the background: kept as
  /// "Paused" and resumed (from where it stopped) when the app returns.
  paused,

  /// The connection dropped or stalled in the foreground: retried a few
  /// times by itself, then "Failed - tap to retry" (it resumes).
  network,

  /// The phone has no room for the rest of it.
  storage,

  /// The server refused, or sent something that is not the video.
  refused,
}

/// Sorts a download error. Pure, so it can be tested.
({DownloadErrorKind kind, String message}) classifyDownloadError(
  Object error, {
  required bool appInForeground,
}) {
  ({DownloadErrorKind kind, String message}) dropped() => appInForeground
      ? (
          kind: DownloadErrorKind.network,
          message: 'Connection lost. Tap to retry; it continues from where '
              'it stopped.'
        )
      : (kind: DownloadErrorKind.paused, message: 'Paused');

  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.cancel:
        return (kind: DownloadErrorKind.cancelled, message: 'Cancelled');
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return dropped();
      case DioExceptionType.badResponse:
        final code = error.response?.statusCode ?? 0;
        if (code >= 500) return dropped();
        return (
          kind: DownloadErrorKind.refused,
          message: 'The video server refused the download ($code). '
              'Please try again later.'
        );
      case DioExceptionType.unknown:
        if (error.response == null) {
          final inner = error.error;
          if (inner != null && inner is! DioException) {
            return classifyDownloadError(inner,
                appInForeground: appInForeground);
          }
          return dropped();
        }
        return (
          kind: DownloadErrorKind.refused,
          message: error.message ?? 'Download failed'
        );
      case DioExceptionType.badCertificate:
        return (
          kind: DownloadErrorKind.refused,
          message: 'The connection is not secure. Check the network and '
              'try again.'
        );
    }
  }
  if (error is DownloadStorageException) {
    return (kind: DownloadErrorKind.storage, message: error.message);
  }
  if (error is FileSystemException) {
    final os = error.osError;
    // ENOSPC (28) on Android and iOS.
    if (os?.errorCode == 28 ||
        (os?.message.toLowerCase().contains('no space') ?? false)) {
      return (
        kind: DownloadErrorKind.storage,
        message: 'Your phone ran out of storage. Free up space, then tap '
            'to retry.'
      );
    }
    return (
      kind: DownloadErrorKind.refused,
      message: 'The video could not be saved on this phone.'
    );
  }
  if (error is DownloadStalledException ||
      error is SocketException ||
      error is HttpException ||
      error is TlsException ||
      error is TimeoutException) {
    return dropped();
  }
  if (error is DownloadContentException) {
    // A short read is a dropped connection; anything else is not the video.
    if (error.message.startsWith('The download ended early')) return dropped();
    return (kind: DownloadErrorKind.refused, message: error.message);
  }
  return (
    kind: DownloadErrorKind.refused,
    message: error.toString().replaceAll('Exception: ', '')
  );
}

/// Download states shown in the UI (active with progress, failed with a
/// message, paused). Pure, so the transitions can be tested.
class DownloadTracker {
  final Map<String, double> active = {}; // videoId -> progress 0.0..1.0
  final Map<String, String> failed = {}; // videoId -> error message
  final Set<String> paused = {}; // interrupted by app backgrounding
  final Map<String, DateTime> _lastUiUpdate = {};

  /// Least time between two progress repaints for one download.
  static const Duration uiInterval = Duration(milliseconds: 250);

  /// Claims [videoId] for a new download, synchronously, before any await:
  /// a second tap (or a retry racing a start) then finds it taken. False
  /// when it is already downloading or downloaded.
  bool tryReserve(String videoId, {required bool downloaded}) {
    if (downloaded || active.containsKey(videoId)) return false;
    failed.remove(videoId);
    paused.remove(videoId);
    active[videoId] = 0.0;
    _lastUiUpdate.remove(videoId);
    return true;
  }

  /// Records progress; true when the UI should repaint (at most every
  /// [uiInterval], and always at the start and the end).
  bool progress(String videoId, double value, DateTime now) {
    if (!active.containsKey(videoId)) return false;
    final previous = active[videoId] ?? 0;
    active[videoId] = value.clamp(0.0, 1.0);
    final last = _lastUiUpdate[videoId];
    if (last == null ||
        value >= 1 ||
        (previous == 0 && value > 0) ||
        now.difference(last) >= uiInterval) {
      _lastUiUpdate[videoId] = now;
      return true;
    }
    return false;
  }

  void completed(String videoId) => _clear(videoId);

  void cancelled(String videoId) => _clear(videoId);

  void failedWith(String videoId, String message) {
    _clear(videoId);
    failed[videoId] = message;
  }

  void pausedInBackground(String videoId) {
    _clear(videoId);
    paused.add(videoId);
    failed[videoId] = 'Paused';
  }

  /// A failure or pause the student dismissed.
  void dismissed(String videoId) => _clear(videoId);

  bool isActive(String videoId) => active.containsKey(videoId);
  bool isPaused(String videoId) => paused.contains(videoId);
  bool hasFailed(String videoId) =>
      failed.containsKey(videoId) && !paused.contains(videoId);

  void _clear(String videoId) {
    active.remove(videoId);
    failed.remove(videoId);
    paused.remove(videoId);
    _lastUiUpdate.remove(videoId);
  }
}

class DownloadProvider with ChangeNotifier, WidgetsBindingObserver {
  final DownloadService _downloadService = DownloadService();
  final OfflineStorageService _offlineStorage = OfflineStorageService();
  final DownloadNotificationService _notificationService =
      DownloadNotificationService();
  final BackgroundTaskService _backgroundTaskService = BackgroundTaskService();

  static const String _pendingParamsKey = 'pgme_pending_download_params';

  /// Automatic retries of a dropped connection while the app is open, and
  /// the wait before each (each continues from the saved part).
  static const List<Duration> _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
  ];

  // State
  List<OfflineVideoModel> _downloadedVideos = [];
  final DownloadTracker _tracker = DownloadTracker();
  final Map<String, DownloadParams> _downloadParams = {}; // for retry
  final Map<String, CancelToken> _cancelTokens = {}; // for cancellation
  final Map<String, Future<DownloadOutcome>> _running = {};
  bool _checkingUpdates = false;
  double _totalStorageUsedMb = 0;
  bool _isLoaded = false;
  bool _isInitializing = false;
  bool _lifecycleObserverAdded = false;
  bool _appInForeground = true;

  /// The account the loaded list belongs to.
  String? _scopeUserId;

  /// Callback invoked when a download fails — set by the UI to show retry dialog
  void Function(DownloadFailureInfo failure)? onDownloadFailed;

  /// Callback invoked when storage is too low to start a download.
  /// The parameter is a human-readable string of the free space (e.g. "120 MB").
  void Function(String freeSpace)? onStorageFull;

  // Getters
  List<OfflineVideoModel> get downloadedVideos => _downloadedVideos;
  Map<String, double> get activeDownloads => Map.unmodifiable(_tracker.active);
  Map<String, String> get failedDownloads => Map.unmodifiable(_tracker.failed);
  double get totalStorageUsedMb => _totalStorageUsedMb;
  bool get isLoaded => _isLoaded;
  int get downloadedCount => _downloadedVideos.length;
  bool get hasActiveDownloads => _tracker.active.isNotEmpty;
  bool get hasPausedDownloads => _tracker.paused.isNotEmpty;

  String get formattedTotalStorage {
    if (_totalStorageUsedMb >= 1024) {
      return '${(_totalStorageUsedMb / 1024).toStringAsFixed(1)} GB';
    }
    return '${_totalStorageUsedMb.toStringAsFixed(1)} MB';
  }

  @override
  void dispose() {
    if (_lifecycleObserverAdded) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInForeground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      // Auto-resume background-paused downloads
      if (_tracker.paused.isNotEmpty) {
        _resumeBackgroundPausedDownloads();
      }
      // Also check for persisted pending downloads (survived app restart)
      _resumePersistedPendingDownloads();
    }
  }

  void _resumeBackgroundPausedDownloads() {
    final toResume = List<String>.from(_tracker.paused);
    debugPrint('DownloadProvider: Auto-resuming ${toResume.length} paused download(s) after foreground');
    for (final videoId in toResume) {
      retryDownload(videoId);
    }
  }

  /// Resume downloads that were persisted before app was killed
  Future<void> _resumePersistedPendingDownloads() async {
    if (_downloadParams.isNotEmpty) return; // already have in-memory params
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingParamsKey);
      if (raw == null || raw.isEmpty) return;

      final Map<String, dynamic> paramsMap = jsonDecode(raw) as Map<String, dynamic>;
      if (paramsMap.isEmpty) return;

      debugPrint('DownloadProvider: Found ${paramsMap.length} persisted pending download(s)');
      final userId = await _currentUserId();
      var dropped = false;
      for (final entry in paramsMap.entries) {
        final params = DownloadParams.fromJson(entry.value as Map<String, dynamic>);
        // Another account's unfinished download is not offered to this one.
        if (params.userId != null && params.userId != userId) {
          dropped = true;
          await _downloadService.discardPartial(params.fileName);
          continue;
        }
        // Only resume if not already downloaded or actively downloading
        final saved = getOfflineVideo(params.videoId);
        if ((saved == null || (params.replacement && saved.fileName != params.fileName)) &&
            !isDownloading(params.videoId)) {
          _downloadParams[params.videoId] = params;
          _tracker.failedWith(params.videoId, 'Interrupted. Tap to retry.');
        }
      }
      // Kept until each one finishes, is cancelled or is dismissed, so a
      // second interruption is not forgotten.
      if (dropped) await _persistPendingParams();
      if (_tracker.failed.isNotEmpty) {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('DownloadProvider: Failed to restore pending downloads - $e');
    }
  }

  /// Persist current download params so they survive app restart
  Future<void> _persistPendingParams() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_downloadParams.isEmpty) {
        await prefs.remove(_pendingParamsKey);
        return;
      }
      final map = <String, dynamic>{};
      for (final entry in _downloadParams.entries) {
        map[entry.key] = entry.value.toJson();
      }
      await prefs.setString(_pendingParamsKey, jsonEncode(map));
    } catch (e) {
      debugPrint('DownloadProvider: Failed to persist pending params - $e');
    }
  }

  Future<String?> _currentUserId() async {
    try {
      final id = await StorageService().getUserId();
      return id == null || id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  /// Initialize: load persisted metadata and verify files still exist.
  ///
  /// Downloads belong to the account that made them. The list is loaded
  /// again whenever another account (or nobody) is signed in: signed out,
  /// none show; when another account signs in, the previous account's
  /// downloads are deleted from the phone (paid content, and their privacy).
  Future<void> loadDownloads({bool force = false}) async {
    if (_isInitializing) return;
    _isInitializing = true;

    // Register lifecycle observer so we can auto-resume background-paused downloads
    if (!_lifecycleObserverAdded) {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleObserverAdded = true;
      final state = WidgetsBinding.instance.lifecycleState;
      _appInForeground = state == null || state == AppLifecycleState.resumed;
    }

    try {
      final userId = await _currentUserId();
      if (_isLoaded && !force && userId == _scopeUserId) return;
      debugPrint('DownloadProvider: Loading downloads');
      await _notificationService.initialize();
      var all = await _offlineStorage.getOfflineVideos();

      // Older downloads have no owner: the signed-in account adopts them.
      var changed = false;
      if (userId != null) {
        changed = all.any((v) => v.userId == null);
        all = [
          for (final v in all)
            if (v.userId == null) v.copyWith(userId: userId) else v
        ];
        final others = all.where((v) => v.userId != userId).toList();
        for (final v in others) {
          await _downloadService.deleteDownload(v.fileName);
          await _notificationService.cancel(v.videoId);
        }
        if (others.isNotEmpty) {
          debugPrint('DownloadProvider: removed ${others.length} download(s) of another account');
          all.removeWhere((v) => v.userId != userId);
          changed = true;
        }
      }

      // Verify files still exist on disk (user might have cleared storage)
      final kept = <OfflineVideoModel>[];
      for (final video in all) {
        if (await _downloadService.isDownloaded(video.fileName)) {
          kept.add(video);
        } else {
          changed = true;
        }
      }
      if (changed) await _offlineStorage.replaceOfflineVideos(kept);

      _scopeUserId = userId;
      // Signed out: nothing is listed (and nothing plays, see the player).
      _downloadedVideos = userId == null ? [] : kept;

      // Restore any pending downloads from a previous session
      await _resumePersistedPendingDownloads();

      // Unfinished parts nobody will resume (dismissed, or from old builds).
      await _downloadService.removeStalePartials({
        for (final params in _downloadParams.values) params.fileName,
      });

      _totalStorageUsedMb = _downloadedVideos.fold<double>(
          0.0, (sum, v) => sum + v.fileSizeMb);
      _isLoaded = true;
      notifyListeners();
      debugPrint(
          'DownloadProvider: Loaded ${_downloadedVideos.length} videos, $formattedTotalStorage used');
    } catch (e) {
      // Show what is known rather than a spinner for ever.
      debugPrint('DownloadProvider: loading downloads failed - $e');
      _isLoaded = true;
      notifyListeners();
    } finally {
      _isInitializing = false;
    }
  }

  /// Pull to refresh on the Downloads page.
  Future<void> refresh() => loadDownloads(force: true);

  /// Check if a video is downloaded (persistent check)
  bool isDownloaded(String videoId) {
    return _downloadedVideos.any((v) => v.videoId == videoId);
  }

  /// Check if a video is currently downloading
  bool isDownloading(String videoId) => _tracker.isActive(videoId);

  /// Check if a video download failed (real failure, not background pause)
  bool hasFailed(String videoId) => _tracker.hasFailed(videoId);

  /// Check if a video download was paused because the app was backgrounded
  bool isPaused(String videoId) => _tracker.isPaused(videoId);

  /// Get failure error message
  String? getFailureMessage(String videoId) => _tracker.failed[videoId];

  /// Get download progress for a video (null if not downloading)
  double? getProgress(String videoId) => _tracker.active[videoId];

  /// Get offline metadata for a video
  OfflineVideoModel? getOfflineVideo(String videoId) {
    try {
      return _downloadedVideos.firstWhere((v) => v.videoId == videoId);
    } catch (_) {
      return null;
    }
  }

  /// Get the title for a video that is downloading or failed
  String? getActiveDownloadTitle(String videoId) {
    return _downloadParams[videoId]?.title;
  }

  /// Asks the server whether this account may still watch a downloaded
  /// video; a "yes" renews its offline allowance
  /// ([OfflinePlaybackPolicy.grace]).
  ///
  /// It also records whether a newer lecture replaced the saved one
  /// ([OfflineVideoModel.updateAvailable]); a copy saved without a revision
  /// that is the live lecture takes the live revision.
  Future<VideoAccessResult> confirmAccess(String videoId) async {
    final check = await _downloadService.checkVideoAccess(videoId);
    if (check.result == OfflineAccessCheck.allowed) {
      final saved = await _offlineStorage.getOfflineVideo(videoId);
      if (saved != null) {
        final next = await _recordCheck(saved,
            revision: check.fileRevision,
            fileUpdatedAt: check.fileUpdatedAt,
            verifiedAt: DateTime.now());
        if (next.updateAvailable != saved.updateAvailable) notifyListeners();
      }
    }
    return check;
  }

  /// Saves what the server said about [saved] (the live [revision], put live
  /// at [fileUpdatedAt]). Never throws: a failed write only loses the note.
  Future<OfflineVideoModel> _recordCheck(
    OfflineVideoModel saved, {
    required String? revision,
    required DateTime? fileUpdatedAt,
    DateTime? verifiedAt,
  }) async {
    final older = saved.isOlderThan(revision, fileUpdatedAt: fileUpdatedAt);
    final adopt = saved.fileRevision == null && !older && revision != null;
    final next = saved.copyWith(
      verifiedAt: verifiedAt,
      fileRevision: adopt ? revision : null,
      updateAvailable: older,
    );
    try {
      await _offlineStorage.updateOfflineVideo(next, adoptRevision: adopt);
    } catch (e) {
      debugPrint('DownloadProvider: could not record the check - $e');
      return saved;
    }
    final i = _downloadedVideos.indexWhere((v) => v.videoId == saved.videoId);
    if (i >= 0 &&
        _downloadedVideos[i].fileName == saved.fileName &&
        _downloadedVideos[i].fileRevision == saved.fileRevision) {
      _downloadedVideos[i] = next;
    }
    return next;
  }

  /// Asks the server about saved lectures not checked for [olderThan]
  /// (oldest first, at most [limit] per call), so Downloads can show
  /// "Update available". Stops when the server cannot be reached. Lectures
  /// are never downloaded again by themselves (large files): the student
  /// taps Update.
  Future<void> checkForUpdates({
    Duration olderThan = const Duration(hours: 12),
    int limit = 8,
  }) async {
    if (_checkingUpdates || !_isLoaded) return;
    _checkingUpdates = true;
    try {
      final userId = _scopeUserId;
      if (userId == null) return;
      final now = DateTime.now();
      final due = _downloadedVideos
          .where((v) =>
              !isDownloading(v.videoId) &&
              now.difference(v.lastConfirmedAt) >= olderThan)
          .toList()
        ..sort((a, b) => a.lastConfirmedAt.compareTo(b.lastConfirmedAt));
      for (final video in due.take(limit)) {
        if (await _currentUserId() != userId) return;
        final check = await confirmAccess(video.videoId);
        if (check.result == OfflineAccessCheck.unknown) return;
      }
    } finally {
      _checkingUpdates = false;
    }
  }

  /// Start downloading a video.
  /// Does NOT throw on failure — instead sets error state in [failedDownloads]
  /// and invokes [onDownloadFailed] callback so the UI can show a retry dialog.
  /// Answers how it ended.
  Future<DownloadOutcome> startDownload({
    required String videoId,
    required String title,
    String? thumbnailUrl,
    String facultyName = '',
    int durationSeconds = 0,
    String? moduleName,
    String? seriesName,
    bool replaceExisting = false,
  }) {
    // Claimed before any await: a double tap starts one download. The
    // cancel token exists from here on, so Cancel works at any moment.
    final previous = getOfflineVideo(videoId);
    if (!_tracker.tryReserve(videoId, downloaded: previous != null && !replaceExisting)) {
      return Future.value(isDownloading(videoId)
          ? DownloadOutcome.busy
          : DownloadOutcome.upToDate);
    }
    final cancelToken = CancelToken();
    _cancelTokens[videoId] = cancelToken;
    notifyListeners();
    final run = _start(
      videoId: videoId,
      title: title,
      thumbnailUrl: thumbnailUrl,
      facultyName: facultyName,
      durationSeconds: durationSeconds,
      moduleName: moduleName,
      seriesName: seriesName,
      replaceExisting: replaceExisting,
      previous: previous,
      cancelToken: cancelToken,
    );
    _running[videoId] = run;
    unawaited(run.whenComplete(() {
      if (identical(_running[videoId], run)) _running.remove(videoId);
    }).then<void>((_) {}, onError: (Object _) {}));
    return run;
  }

  Future<DownloadOutcome> _start({
    required String videoId,
    required String title,
    required String? thumbnailUrl,
    required String facultyName,
    required int durationSeconds,
    required String? moduleName,
    required String? seriesName,
    required bool replaceExisting,
    required OfflineVideoModel? previous,
    required CancelToken cancelToken,
  }) async {
    bool cancelledEarly() {
      if (!cancelToken.isCancelled) return false;
      _tracker.cancelled(videoId);
      _cancelTokens.remove(videoId);
      notifyListeners();
      return true;
    }

    // --- Storage guard ---
    final hasSpace = await StorageHelper.hasEnoughSpace();
    if (cancelledEarly()) return DownloadOutcome.cancelled;
    if (!hasSpace) {
      final freeMb = await StorageHelper.getFreeDiskSpaceMB();
      final freeStr = StorageHelper.formatMb(freeMb);
      debugPrint('DownloadProvider: Not enough storage ($freeStr free)');
      _tracker.failedWith(videoId, 'Not enough storage');
      _cancelTokens.remove(videoId);
      notifyListeners();
      onStorageFull?.call(freeStr);
      return DownloadOutcome.failed;
    }

    // Store params for potential retry
    final ownerId = await _currentUserId();
    if (cancelledEarly()) return DownloadOutcome.cancelled;
    final params = DownloadParams(
      videoId: videoId,
      title: title,
      thumbnailUrl: thumbnailUrl,
      facultyName: facultyName,
      durationSeconds: durationSeconds,
      moduleName: moduleName,
      seriesName: seriesName,
      userId: ownerId,
      replacement: previous != null && replaceExisting,
      alternateFile: previous?.fileName == 'video_$videoId.mp4',
    );
    _downloadParams[videoId] = params;

    // Persist params so they survive app restart
    _persistPendingParams();

    debugPrint('DownloadProvider: Starting download for $videoId');

    // Request background execution time on iOS so the download can
    // continue briefly after the user switches apps (~30s).
    await _backgroundTaskService.beginBackgroundTask();

    // Show initial notification
    await _notificationService.showProgress(
      videoId: videoId,
      title: title,
      progress: 0.0,
    );

    var attempt = 0;
    var outcome = DownloadOutcome.failed;
    while (true) {
      try {
        final saved = await _downloadOnce(
          videoId: videoId,
          title: title,
          params: params,
          cancelToken: cancelToken,
          ownerId: ownerId,
          fallbackDuration: durationSeconds,
          fallbackThumbnail: thumbnailUrl,
          previous: previous,
        );
        outcome = saved ? DownloadOutcome.saved : DownloadOutcome.upToDate;
        break;
      } catch (e) {
        const cancelled = (kind: DownloadErrorKind.cancelled, message: 'Cancelled');
        var error = cancelToken.isCancelled
            ? cancelled
            : classifyDownloadError(e, appInForeground: _appInForeground);
        if (error.kind == DownloadErrorKind.network &&
            attempt < _retryDelays.length) {
          final wait = _retryDelays[attempt++];
          debugPrint('DownloadProvider: connection dropped for $videoId; retry $attempt in ${wait.inSeconds}s');
          await Future<void>.delayed(wait);
          if (!cancelToken.isCancelled) continue;
          error = cancelled;
        }
        await _handleFailure(videoId, title, e, error);
        outcome = switch (error.kind) {
          DownloadErrorKind.cancelled => DownloadOutcome.cancelled,
          DownloadErrorKind.paused => DownloadOutcome.paused,
          _ => DownloadOutcome.failed,
        };
        break;
      }
    }

    // End background task if no more active downloads
    if (_tracker.active.isEmpty) {
      _backgroundTaskService.endBackgroundTask();
    }
    return outcome;
  }

  /// True when saved; false when an update found the saved copy is the
  /// live lecture (nothing downloaded).
  Future<bool> _downloadOnce({
    required String videoId,
    required String title,
    required DownloadParams params,
    required CancelToken cancelToken,
    required String? ownerId,
    required int fallbackDuration,
    required String? fallbackThumbnail,
    required OfflineVideoModel? previous,
  }) async {
    // 1. A fresh signed URL each attempt (it is only valid for an hour).
    final data = await _downloadService.getVideoDownloadUrl(videoId);
    final url = data['download_url'] as String;
    final revision = data['file_revision'] as String?;
    final updatedAt = serverFileTime(data['file_updated_at']);
    if (cancelToken.isCancelled) {
      throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url), reason: 'User cancelled');
    }
    // An update of a copy that is already the live lecture (also one saved
    // before revisions existed, unless it was replaced since): nothing to
    // download; the copy is recorded as current.
    if (params.replacement &&
        previous != null &&
        revision != null &&
        !previous.isOlderThan(revision, fileUpdatedAt: updatedAt)) {
      final stored = await _offlineStorage.getOfflineVideo(videoId);
      if (stored != null && stored.fileName == previous.fileName) {
        await _recordCheck(stored, revision: revision, fileUpdatedAt: updatedAt);
      }
      await _downloadService.discardPartial(params.fileName);
      _finishDownload(videoId);
      await _notificationService.cancel(videoId);
      return false;
    }

    final apiThumbnail = data['thumbnail_url'] as String?;
    final apiDuration =
        (data['duration_seconds'] as num?)?.toInt() ?? fallbackDuration;

    // 2. Download (continues a saved part) with progress tracking
    int lastNotifiedPct = -1;
    final filePath = await _downloadService.downloadFile(
      url: url,
      fileName: params.fileName,
      cancelToken: cancelToken,
      resume: true,
      fileRevision: revision,
      checkSpace: (bytesToCome) async {
        final freeMb = await StorageHelper.getFreeDiskSpaceMB();
        if (freeMb < 0) return null; // unknown: let the write fail if it must
        final needMb = bytesToCome / (1024 * 1024) + 100; // + headroom
        if (freeMb >= needMb) return null;
        return 'Not enough storage: this video needs '
            '${StorageHelper.formatMb(needMb)} and '
            '${StorageHelper.formatMb(freeMb)} is free.';
      },
      onProgress: (progress) {
        if (_tracker.progress(videoId, progress, DateTime.now())) {
          notifyListeners();
        }
        // Update notification every 5% to avoid flooding
        final pct = (progress * 100).floor();
        if (pct - lastNotifiedPct >= 5 || (pct >= 100 && lastNotifiedPct < 100)) {
          lastNotifiedPct = pct;
          _notificationService.showProgress(
            videoId: videoId,
            title: title,
            progress: progress,
          );
        }
      },
    );

    // 3. Get actual file size from disk (backend file_size_mb is often 0)
    final fileSizeBytes = await File(filePath).length();
    final actualFileSizeMb = fileSizeBytes / (1024 * 1024);

    // 4. Persist metadata
    final now = DateTime.now();
    final offlineVideo = OfflineVideoModel(
      videoId: videoId,
      title: title,
      thumbnailUrl: apiThumbnail ?? fallbackThumbnail,
      facultyName: params.facultyName,
      durationSeconds: apiDuration,
      fileSizeMb: actualFileSizeMb,
      downloadedAt: now,
      filePath: filePath,
      moduleName: params.moduleName,
      seriesName: params.seriesName,
      userId: ownerId,
      verifiedAt: now,
      fileRevision: revision,
    );

    try {
      if (cancelToken.isCancelled || await _currentUserId() != ownerId) {
        throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url), reason: 'Download cancelled');
      }
      await _offlineStorage.saveOfflineVideo(offlineVideo);
    } catch (_) {
      await _downloadService.deleteDownload(offlineVideo.fileName);
      rethrow;
    }
    _downloadedVideos.removeWhere((v) => v.videoId == videoId);
    _downloadedVideos.insert(0, offlineVideo);
    _totalStorageUsedMb =
        _downloadedVideos.fold<double>(0.0, (sum, v) => sum + v.fileSizeMb);

    if (previous != null && previous.fileName != offlineVideo.fileName) {
      try {
        await _downloadService.deleteDownload(previous.fileName);
      } on FileSystemException catch (error) {
        debugPrint('Could not clean up the previous video download: $error');
      }
    }
    _finishDownload(videoId);
    // Show completion notification
    await _notificationService.showComplete(videoId: videoId, title: title);

    debugPrint(
        'DownloadProvider: Download complete for $videoId (${actualFileSizeMb.toStringAsFixed(1)} MB)');
    return true;
  }

  void _finishDownload(String videoId) {
    _tracker.completed(videoId);
    _cancelTokens.remove(videoId);
    _downloadParams.remove(videoId);
    _persistPendingParams();
    notifyListeners();
  }

  /// Replaces a saved lecture with the live one (the saved copy stays until
  /// the new one is complete). The player can ask before Downloads was
  /// opened, so the saved list is loaded first.
  Future<DownloadOutcome> updateDownload(OfflineVideoModel video) async {
    await loadDownloads();
    return startDownload(
      videoId: video.videoId,
      title: video.title,
      thumbnailUrl: video.thumbnailUrl,
      facultyName: video.facultyName,
      durationSeconds: video.durationSeconds,
      moduleName: video.moduleName,
      seriesName: video.seriesName,
      replaceExisting: true,
    );
  }

  Future<void> _handleFailure(String videoId, String title, Object e,
      ({DownloadErrorKind kind, String message}) error) async {
    _cancelTokens.remove(videoId);
    final fileName = _downloadParams[videoId]?.fileName ?? 'video_$videoId.mp4';
    switch (error.kind) {
      case DownloadErrorKind.cancelled:
        debugPrint('DownloadProvider: Download cancelled for $videoId');
        _tracker.cancelled(videoId);
        _downloadParams.remove(videoId);
        _persistPendingParams();
        notifyListeners();
        await _notificationService.cancel(videoId);
        await _downloadService.discardPartial(fileName);
      case DownloadErrorKind.paused:
        debugPrint('DownloadProvider: Download paused (app backgrounded) for $videoId');
        _tracker.pausedInBackground(videoId);
        notifyListeners();
        await _notificationService.cancel(videoId);
      case DownloadErrorKind.network:
      case DownloadErrorKind.storage:
      case DownloadErrorKind.refused:
        debugPrint('DownloadProvider: Download failed for $videoId: $e');
        _tracker.failedWith(videoId, error.message);
        notifyListeners();
        await _notificationService.showFailed(videoId: videoId, title: title);
        // A refusal cannot be continued later; the others keep their part.
        if (error.kind == DownloadErrorKind.refused) {
          await _downloadService.discardPartial(fileName);
        }
        onDownloadFailed?.call(DownloadFailureInfo(
          videoId: videoId,
          title: title,
          errorMessage: error.message,
        ));
    }
  }

  /// Cancel an active download
  Future<void> cancelDownload(String videoId) async {
    final cancelToken = _cancelTokens[videoId];
    if (cancelToken != null && !cancelToken.isCancelled) {
      cancelToken.cancel('User cancelled');
    }
    // No token (should not happen: it is made when the download is claimed)
    if (_tracker.isActive(videoId) && cancelToken == null) {
      final fileName = _downloadParams[videoId]?.fileName ?? 'video_$videoId.mp4';
      _tracker.cancelled(videoId);
      _downloadParams.remove(videoId);
      _persistPendingParams();
      notifyListeners();
      await _notificationService.cancel(videoId);
      await _downloadService.discardPartial(fileName);
    }
  }

  /// Retry a failed download (continues from what was saved).
  /// Does NOT throw — uses the same callback mechanism as [startDownload].
  Future<void> retryDownload(String videoId) async {
    final params = _downloadParams[videoId];
    if (params == null) return;

    await startDownload(
      videoId: params.videoId,
      title: params.title,
      thumbnailUrl: params.thumbnailUrl,
      facultyName: params.facultyName,
      durationSeconds: params.durationSeconds,
      moduleName: params.moduleName,
      seriesName: params.seriesName,
      replaceExisting: params.replacement,
    );
  }

  /// Clear a failed/paused download entry (dismiss)
  void clearFailure(String videoId) {
    final fileName = _downloadParams[videoId]?.fileName ?? 'video_$videoId.mp4';
    _tracker.dismissed(videoId);
    _downloadParams.remove(videoId);
    _persistPendingParams();
    notifyListeners();
    unawaited(_downloadService.discardPartial(fileName));
  }

  /// Delete a downloaded video (file + metadata). While it is downloading
  /// (an update) nothing is deleted and this answers false, unless
  /// [cancelRunning]: then the download is cancelled first.
  Future<bool> deleteDownload(String videoId, {bool cancelRunning = false}) async {
    if (isDownloading(videoId)) {
      if (!cancelRunning) return false;
      final running = _running[videoId];
      await cancelDownload(videoId);
      if (running != null) await running;
      if (isDownloading(videoId)) return false;
    }
    debugPrint('DownloadProvider: Deleting download $videoId');
    final fileName = getOfflineVideo(videoId)?.fileName ?? 'video_$videoId.mp4';
    await _downloadService.deleteDownload(fileName);
    if (_downloadParams.containsKey(videoId)) clearFailure(videoId);
    await _offlineStorage.removeOfflineVideo(videoId);
    _downloadedVideos.removeWhere((v) => v.videoId == videoId);
    _totalStorageUsedMb =
        _downloadedVideos.fold<double>(0.0, (sum, v) => sum + v.fileSizeMb);
    await _notificationService.cancel(videoId);
    notifyListeners();
    return true;
  }

  /// Delete all downloaded videos (finished ones; downloads in progress go
  /// on). The "continue where you left off" card is not affected.
  Future<void> deleteAllDownloads() async {
    debugPrint('DownloadProvider: Deleting all downloads');
    for (final video in List.of(_downloadedVideos)) {
      await deleteDownload(video.videoId);
    }
  }

  /// Get downloaded videos grouped by series
  Map<String, List<OfflineVideoModel>> get downloadsBySeriesGroup {
    final Map<String, List<OfflineVideoModel>> grouped = {};
    for (final video in _downloadedVideos) {
      final key = video.seriesName ?? 'Other';
      grouped.putIfAbsent(key, () => []);
      grouped[key]!.add(video);
    }
    return grouped;
  }
}
