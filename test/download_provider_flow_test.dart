import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/offline_video_model.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/core/services/offline_storage_service.dart';
import 'package:pgme/features/courses/providers/download_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download_test_server.dart';

// Round 6 downloads, end to end through DownloadProvider with a stand-in
// API and file server: one download per double tap, resume after a dropped
// connection (foreground and background), per-account downloads, the access
// check, delete all.

/// The backend's /videos/:id/download-url and /videos/:id/playback.
class FakeApi implements HttpClientAdapter {
  final log = <String>[];
  bool accessAllowed = true;
  String? revision;

  /// `file_updated_at`: when the live lecture replaced an earlier one.
  DateTime? updatedAt;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.path;
    log.add(path);
    Map<String, dynamic> body;
    var status = 200;
    if (!accessAllowed) {
      status = 403;
      body = {
        'success': false,
        'message': 'Your access to this content has been revoked. Please '
            'contact support.'
      };
    } else if (path.endsWith('/download-url')) {
      final id = path.split('/')[2];
      body = {
        'success': true,
        'data': {
          'download_url': 'https://files.example/$id.mp4?X-Amz-Signature=x',
          'thumbnail_url': null,
          'duration_seconds': 600,
          if (revision != null) 'file_revision': revision,
          'file_updated_at': updatedAt?.toUtc().toIso8601String(),
        }
      };
    } else {
      body = {
        'success': true,
        'data': {'video': {
          'video_url': 'https://cdn.example/x.m3u8',
          if (revision != null) 'file_revision': revision,
          'file_updated_at': updatedAt?.toUtc().toIso8601String(),
        }}
      };
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json']
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FileServer files;
  late FakeApi api;
  late DownloadProvider dp;
  var userId = 'u1';
  final payload = sample(30000);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OfflineStorageService.resetForTest();
    userId = 'u1';
    dir = Directory.systemTemp.createTempSync('pgme_download_flow_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
      if (call.method != 'read') return <String, String>{};
      return (call.arguments as Map)['key'] == 'user_id' ? userId : null;
    });
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.pgme.app/storage_info'),
        (call) async => 50000.0);
    api = FakeApi();
    ApiService().dio.httpClientAdapter = api;
    files = FileServer(payload);
    DownloadService().downloadDio.httpClientAdapter = files;
    dp = DownloadProvider();
  });
  tearDown(() {
    dp.dispose();
    dir.deleteSync(recursive: true);
  });

  File videoFile(String id) => File('${dir.path}/pgme_downloads/video_$id.mp4');

  test('a lecture update uses the new revision and preserves the offline file on failure', () async {
    api.revision = 'first';
    await dp.loadDownloads();
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    final old = dp.getOfflineVideo('v1')!;
    expect(old.fileRevision, 'first');
    api.revision = 'second';
    expect(old.isOlderThan((await dp.confirmAccess('v1')).fileRevision), isTrue);
    api.accessAllowed = false;
    await dp.updateDownload(old);
    expect(dp.getOfflineVideo('v1')!.fileRevision, 'first');
    expect(videoFile('v1').readAsBytesSync(), payload);

    api.accessAllowed = true;
    final replacement = sample(45000);
    DownloadService().downloadDio.httpClientAdapter = FileServer(replacement);
    await dp.retryDownload('v1');
    final saved = dp.getOfflineVideo('v1')!;
    expect(saved.fileRevision, 'second');
    expect(File(saved.filePath).readAsBytesSync(), replacement);
    expect(videoFile('v1').existsSync(), isFalse);
  });
  test('a double tap downloads once; the file and its owner are saved',
      () async {
    await dp.loadDownloads();
    await Future.wait([
      dp.startDownload(videoId: 'v1', title: 'Lecture 1'),
      dp.startDownload(videoId: 'v1', title: 'Lecture 1'),
    ]);
    expect(api.log.where((p) => p.endsWith('/download-url')), hasLength(1));
    expect(files.requests, hasLength(1));
    expect(dp.isDownloaded('v1'), isTrue);
    expect(dp.isDownloading('v1'), isFalse);
    expect(videoFile('v1').readAsBytesSync(), payload);
    final saved = await OfflineStorageService().getOfflineVideo('v1');
    expect(saved!.userId, 'u1');
    expect(saved.verifiedAt, isNotNull);
    expect(dp.downloadedVideos.single.videoId, 'v1');
  });

  test('a connection dropped in the foreground is retried by itself and '
      'continues from where it stopped (fresh link, Range)', () async {
    await dp.loadDownloads();
    files.cutAfter = 12000;
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    expect(dp.isDownloaded('v1'), isTrue);
    expect(files.requests, hasLength(2));
    expect(files.requests[1]['range'], 'bytes=12000-');
    expect(api.log.where((p) => p.endsWith('/download-url')), hasLength(2));
    expect(videoFile('v1').readAsBytesSync(), payload);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('dropped while the app is in the background: Paused, kept, and '
      'resumed from the saved part when the app returns', () async {
    await dp.loadDownloads();
    dp.didChangeAppLifecycleState(AppLifecycleState.paused);
    files.cutAfter = 9000;
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    expect(dp.isPaused('v1'), isTrue);
    expect(dp.hasFailed('v1'), isFalse);
    expect(await DownloadService().partialBytes('video_v1.mp4'), 9000);

    dp.didChangeAppLifecycleState(AppLifecycleState.resumed);
    for (var i = 0; i < 100 && !dp.isDownloaded('v1'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(dp.isDownloaded('v1'), isTrue);
    expect(files.requests.last['range'], 'bytes=9000-');
    expect(videoFile('v1').readAsBytesSync(), payload);
  });

  test('cancel leaves nothing behind and is not a failure', () async {
    await dp.loadDownloads();
    final run = dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    await dp.cancelDownload('v1');
    await run;
    expect(dp.isDownloaded('v1'), isFalse);
    expect(dp.isDownloading('v1'), isFalse);
    expect(dp.hasFailed('v1'), isFalse);
    expect(videoFile('v1').existsSync(), isFalse);
    expect(await DownloadService().partialBytes('video_v1.mp4'), 0);
  });

  test('no access: a clear failure, nothing saved', () async {
    await dp.loadDownloads();
    api.accessAllowed = false;
    String? shown;
    dp.onDownloadFailed = (f) => shown = f.errorMessage;
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    expect(dp.hasFailed('v1'), isTrue);
    expect(shown, contains('revoked'));
    expect(files.requests, isEmpty);
  });

  test('downloads belong to one account: another account signing in '
      'removes them; older ones are adopted', () async {
    await dp.loadDownloads();
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    expect(videoFile('v1').existsSync(), isTrue);

    // An entry from an older build (no owner) is adopted by the account.
    final legacy = OfflineVideoModel(
        videoId: 'v2',
        title: 'Old',
        downloadedAt: DateTime.now(),
        filePath: videoFile('v2').path);
    videoFile('v2').writeAsBytesSync([1, 2, 3]);
    await OfflineStorageService().saveOfflineVideo(legacy);
    await dp.refresh();
    expect(dp.downloadedVideos.map((v) => v.videoId).toSet(), {'v1', 'v2'});
    expect((await OfflineStorageService().getOfflineVideo('v2'))!.userId, 'u1');

    // Another account on the same phone.
    userId = 'u2';
    await dp.loadDownloads();
    expect(dp.downloadedVideos, isEmpty);
    expect(videoFile('v1').existsSync(), isFalse);
    expect(videoFile('v2').existsSync(), isFalse);
    expect(await OfflineStorageService().getOfflineVideos(), isEmpty);
  });

  test('the access check renews the offline allowance, and a revoked '
      'purchase is a "no" with the server reason', () async {
    await dp.loadDownloads();
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    final before = (await OfflineStorageService().getOfflineVideo('v1'))!;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final yes = await dp.confirmAccess('v1');
    expect(yes.result, OfflineAccessCheck.allowed);
    final after = (await OfflineStorageService().getOfflineVideo('v1'))!;
    expect(after.verifiedAt!.isAfter(before.verifiedAt!), isTrue);

    api.accessAllowed = false;
    final no = await dp.confirmAccess('v1');
    expect(no.result, OfflineAccessCheck.denied);
    expect(no.message, contains('revoked'));
  });

  test('delete all removes the videos only (the "continue" card stays)',
      () async {
    await dp.loadDownloads();
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    await OfflineStorageService().saveLastWatchedVideo({'videoId': 'v1'});
    await dp.deleteAllDownloads();
    expect(dp.downloadedVideos, isEmpty);
    expect(videoFile('v1').existsSync(), isFalse);
    expect(await OfflineStorageService().getLastWatchedVideo(), isNotNull);
  });

  /// A lecture saved by app 2.0.8: no revision, downloaded [age] ago.
  Future<OfflineVideoModel> savedBy208(String id, Duration age) async {
    final file = videoFile(id)..parent.createSync(recursive: true);
    file.writeAsBytesSync(payload);
    final legacy = OfflineVideoModel(
        videoId: id,
        title: 'Old lecture',
        downloadedAt: DateTime.now().subtract(age),
        filePath: file.path,
        userId: 'u1');
    await OfflineStorageService().saveOfflineVideo(legacy);
    await dp.refresh();
    return legacy;
  }

  test(
      'a lecture saved by 2.0.8 is current unless replaced after it was '
      'downloaded; a current one takes the live revision', () async {
    await dp.loadDownloads();
    final legacy = await savedBy208('v2', const Duration(days: 5));
    api.revision = 'live';
    api.updatedAt = DateTime.now().subtract(const Duration(days: 9));
    expect(legacy.isOlderThan('live', fileUpdatedAt: api.updatedAt), isFalse);
    expect(legacy.isOlderThan('live'), isFalse);
    await dp.confirmAccess('v2');
    final adopted = dp.getOfflineVideo('v2')!;
    expect(adopted.fileRevision, 'live');
    expect(adopted.updateAvailable, isFalse);
    expect((await OfflineStorageService().getOfflineVideo('v2'))!.fileRevision,
        'live');

    // From now on a replacement is a new revision.
    api.revision = 'newer';
    await dp.confirmAccess('v2');
    expect(dp.getOfflineVideo('v2')!.updateAvailable, isTrue);
  });

  test(
      'a 2.0.8 lecture replaced later shows "Update available" (checked from '
      'Downloads, never downloaded by itself) and updates with one tap',
      () async {
    await dp.loadDownloads();
    final legacy = await savedBy208('v2', const Duration(days: 5));
    api.revision = 'live';
    api.updatedAt = DateTime.now().subtract(const Duration(days: 1));
    await dp.checkForUpdates();
    final flagged = dp.getOfflineVideo('v2')!;
    expect(flagged.updateAvailable, isTrue);
    expect(flagged.fileRevision, isNull);
    expect(files.requests, isEmpty);
    // Checked recently: not asked again.
    api.log.clear();
    await dp.checkForUpdates();
    expect(api.log, isEmpty);

    final replacement = sample(41000);
    DownloadService().downloadDio.httpClientAdapter = FileServer(replacement);
    expect(await dp.updateDownload(legacy), DownloadOutcome.saved);
    final saved = dp.getOfflineVideo('v2')!;
    expect(saved.fileRevision, 'live');
    expect(saved.updateAvailable, isFalse);
    expect(File(saved.filePath).readAsBytesSync(), replacement);
    expect(videoFile('v2').existsSync(), isFalse);
  });

  test('updating a 2.0.8 lecture that is still live downloads nothing',
      () async {
    await dp.loadDownloads();
    final legacy = await savedBy208('v2', const Duration(days: 5));
    api.revision = 'live';
    expect(await dp.updateDownload(legacy), DownloadOutcome.upToDate);
    expect(files.requests, isEmpty);
    expect(dp.getOfflineVideo('v2')!.fileRevision, 'live');
    expect(videoFile('v2').readAsBytesSync(), payload);
  });

  test(
      'deleting during an update waits, or cancels the update first; the '
      'answer says which', () async {
    api.revision = 'first';
    await dp.loadDownloads();
    await dp.startDownload(videoId: 'v1', title: 'Lecture 1');
    final old = dp.getOfflineVideo('v1')!;
    api.revision = 'second';
    final held = _HeldFiles(FileServer(sample(45000)));
    DownloadService().downloadDio.httpClientAdapter = held;
    final update = dp.updateDownload(old);
    await held.started.future;
    expect(await dp.updateDownload(old), DownloadOutcome.busy);
    expect(await dp.deleteDownload('v1'), isFalse);
    expect(videoFile('v1').existsSync(), isTrue);

    final deleting = dp.deleteDownload('v1', cancelRunning: true);
    held.release.complete();
    expect(await deleting, isTrue);
    expect(await update, DownloadOutcome.cancelled);
    expect(dp.getOfflineVideo('v1'), isNull);
    expect(videoFile('v1').existsSync(), isFalse);
    expect(await DownloadService().partialBytes('video_v1_update.mp4'), 0);
  });

  test('a saved lecture already playing: a no stops it, a newer one is offered',
      () {
    final saved = OfflineVideoModel(
        videoId: 'v1',
        title: 'Lecture',
        downloadedAt: DateTime(2026, 11, 1),
        filePath: '/x/video_v1.mp4',
        fileRevision: 'first');
    expect(
        OfflinePlaybackPolicy.afterCheck(saved,
            result: OfflineAccessCheck.denied),
        SavedLectureCheck.stop);
    expect(
        OfflinePlaybackPolicy.afterCheck(saved,
            result: OfflineAccessCheck.unknown),
        SavedLectureCheck.keepPlaying);
    expect(
        OfflinePlaybackPolicy.afterCheck(saved,
            result: OfflineAccessCheck.allowed, fileRevision: 'first'),
        SavedLectureCheck.keepPlaying);
    expect(
        OfflinePlaybackPolicy.afterCheck(saved,
            result: OfflineAccessCheck.allowed, fileRevision: 'second'),
        SavedLectureCheck.offerUpdate);
    final legacy = OfflineVideoModel(
        videoId: 'v2',
        title: 'Old',
        downloadedAt: DateTime(2026, 11, 1),
        filePath: '/x/video_v2.mp4');
    expect(
        OfflinePlaybackPolicy.afterCheck(legacy,
            result: OfflineAccessCheck.allowed, fileRevision: 'live'),
        SavedLectureCheck.keepPlaying);
    expect(
        OfflinePlaybackPolicy.afterCheck(legacy,
            result: OfflineAccessCheck.allowed,
            fileRevision: 'live',
            fileUpdatedAt: DateTime(2026, 11, 3)),
        SavedLectureCheck.offerUpdate);
    // Within the offline allowance a saved lecture plays before any answer.
    expect(
        OfflinePlaybackPolicy.withoutServer(
            saved.copyWith(userId: 'u1', verifiedAt: DateTime.now()),
            currentUserId: 'u1',
            now: DateTime.now()),
        OfflinePlay.allowed);
  });
}

/// Holds the file download until [release] completes.
class _HeldFiles implements HttpClientAdapter {
  _HeldFiles(this.inner);
  final HttpClientAdapter inner;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
