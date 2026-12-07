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
        }
      };
    } else {
      body = {
        'success': true,
        'data': {'video': {
          'video_url': 'https://cdn.example/x.m3u8',
          if (revision != null) 'file_revision': revision,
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
}
