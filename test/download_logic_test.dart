import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgme/core/models/offline_video_model.dart';
import 'package:pgme/core/services/download_service.dart';
import 'package:pgme/features/courses/providers/download_provider.dart';

import 'download_test_server.dart';

// Round 6 downloads audit (Aviraj, 28 Nov: "there are some download
// issues"): the state transitions, the error rules, the offline/expiry rule
// and the resumable transfer.

void main() {
  late Directory dir;
  late FileServer server;
  late Dio dio;
  final payload = sample(25000);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pgme_download_test');
    server = FileServer(payload);
    dio = Dio()..httpClientAdapter = server;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ResumableDownload transfer({CancelToken? cancel, Duration? idle}) =>
      ResumableDownload(
        dio: dio,
        url: 'https://files.example/video.mp4',
        partPath: '${dir.path}/video_v1.mp4.part',
        onProgress: (_, __) {},
        cancelToken: cancel,
        idleTimeout: idle ?? const Duration(seconds: 60),
      );

  group('resumable transfer', () {
    test('downloads the whole file', () async {
      await transfer().run();
      expect(File('${dir.path}/video_v1.mp4.part').readAsBytesSync(), payload);
    });

    test('a dropped connection keeps what arrived; the next run continues '
        'with Range and If-Match and ends with the same bytes', () async {
      server.cutAfter = 12000;
      await expectLater(transfer().run(), throwsA(isA<SocketException>()));
      final part = File('${dir.path}/video_v1.mp4.part');
      expect(part.lengthSync(), 12000);
      server.cutAfter = null;
      await transfer().run();
      expect(server.requests.last['range'], 'bytes=12000-');
      expect(server.requests.last['if-match'], '"v1"');
      expect(part.readAsBytesSync(), payload);
    });

    test('the file changed on the server (ETag): starts again, no mixing',
        () async {
      server.cutAfter = 9000;
      await expectLater(transfer().run(), throwsA(isA<SocketException>()));
      server
        ..cutAfter = null
        ..bytes = sample(25000, 99)
        ..etag = '"v2"';
      await transfer().run();
      expect(File('${dir.path}/video_v1.mp4.part').readAsBytesSync(),
          server.bytes);
      expect(server.requests.last.containsKey('range'), isFalse);
    });

    test('a server that ignores Range sends it all again: written from the '
        'start, not appended', () async {
      server.cutAfter = 7000;
      await expectLater(transfer().run(), throwsA(isA<SocketException>()));
      server
        ..cutAfter = null
        ..ignoreRange = true;
      await transfer().run();
      expect(File('${dir.path}/video_v1.mp4.part').readAsBytesSync(), payload);
    });

    test('a Wi-Fi sign-in page is refused, not saved as the video', () async {
      server.contentType = 'text/html; charset=utf-8';
      await expectLater(
          transfer().run(), throwsA(isA<DownloadContentException>()));
    });

    test('not enough room for the rest: stops before writing', () async {
      final t = ResumableDownload(
        dio: dio,
        url: 'https://files.example/video.mp4',
        partPath: '${dir.path}/video_v1.mp4.part',
        onProgress: (_, __) {},
        checkSpace: (bytes) async => 'Not enough storage ($bytes)',
      );
      await expectLater(t.run(), throwsA(isA<DownloadStorageException>()));
      expect(File('${dir.path}/video_v1.mp4.part').existsSync(), isFalse);
    });

    test('cancel stops it with a cancel error', () async {
      final cancel = CancelToken();
      server.cutAfter = null;
      final run = transfer(cancel: cancel).run();
      cancel.cancel('User cancelled');
      await expectLater(
          run,
          throwsA(isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.cancel)));
    });

    test('Content-Range parsing', () {
      expect(ResumableDownload.parseContentRange('bytes 100-999/1000'),
          (start: 100, total: 1000));
      expect(ResumableDownload.parseContentRange('nonsense'), isNull);
    });
  });

  group('download states', () {
    test('a second tap while one is starting does not start another', () {
      final t = DownloadTracker();
      expect(t.tryReserve('v1', downloaded: false), isTrue);
      expect(t.tryReserve('v1', downloaded: false), isFalse);
      expect(t.isActive('v1'), isTrue);
      // Already downloaded: never again.
      expect(t.tryReserve('v2', downloaded: true), isFalse);
    });

    test('downloading -> failed -> retry -> done', () {
      final t = DownloadTracker();
      t.tryReserve('v1', downloaded: false);
      t.failedWith('v1', 'Connection lost');
      expect(t.hasFailed('v1'), isTrue);
      expect(t.isActive('v1'), isFalse);
      expect(t.tryReserve('v1', downloaded: false), isTrue);
      expect(t.hasFailed('v1'), isFalse);
      t.completed('v1');
      expect(t.isActive('v1'), isFalse);
      expect(t.failed, isEmpty);
    });

    test('paused in the background is not a failure; resuming clears it', () {
      final t = DownloadTracker();
      t.tryReserve('v1', downloaded: false);
      t.pausedInBackground('v1');
      expect(t.isPaused('v1'), isTrue);
      expect(t.hasFailed('v1'), isFalse);
      expect(t.tryReserve('v1', downloaded: false), isTrue);
      expect(t.isPaused('v1'), isFalse);
    });

    test('progress repaints at most every 250 ms, always at start and end',
        () {
      final t = DownloadTracker();
      final t0 = DateTime(2026, 11, 28, 10);
      t.tryReserve('v1', downloaded: false);
      expect(t.progress('v1', 0.01, t0), isTrue);
      expect(t.progress('v1', 0.02, t0.add(const Duration(milliseconds: 50))),
          isFalse);
      expect(t.progress('v1', 0.03, t0.add(const Duration(milliseconds: 300))),
          isTrue);
      expect(t.progress('v1', 1.0, t0.add(const Duration(milliseconds: 310))),
          isTrue);
      expect(t.active['v1'], 1.0);
      // Not downloading: ignored.
      expect(t.progress('other', 0.5, t0), isFalse);
    });
  });

  group('download errors', () {
    final req = RequestOptions(path: '/x');
    test('a dropped connection: retried in the foreground, paused in the '
        'background', () {
      final drop =
          DioException(requestOptions: req, type: DioExceptionType.connectionError);
      expect(classifyDownloadError(drop, appInForeground: true).kind,
          DownloadErrorKind.network);
      expect(classifyDownloadError(drop, appInForeground: false).kind,
          DownloadErrorKind.paused);
      expect(
          classifyDownloadError(const SocketException('reset'),
                  appInForeground: true)
              .kind,
          DownloadErrorKind.network);
      expect(
          classifyDownloadError(const DownloadStalledException(),
                  appInForeground: true)
              .kind,
          DownloadErrorKind.network);
    });

    test('cancel, storage and refusals', () {
      expect(
          classifyDownloadError(
                  DioException(
                      requestOptions: req, type: DioExceptionType.cancel),
                  appInForeground: true)
              .kind,
          DownloadErrorKind.cancelled);
      expect(
          classifyDownloadError(
                  const FileSystemException(
                      'write failed', '/x', OSError('No space left on device', 28)),
                  appInForeground: true)
              .kind,
          DownloadErrorKind.storage);
      final refused = classifyDownloadError(
          DioException(
              requestOptions: req,
              type: DioExceptionType.badResponse,
              response: Response(requestOptions: req, statusCode: 400)),
          appInForeground: true);
      expect(refused.kind, DownloadErrorKind.refused);
      expect(refused.message, contains('400'));
      expect(
          classifyDownloadError(Exception('You do not have access'),
                  appInForeground: true)
              .message,
          'You do not have access');
    });
  });

  group('playing a download (expiry and accounts)', () {
    final downloaded = DateTime(2026, 11, 1, 10);
    OfflineVideoModel video({String? owner = 'u1', DateTime? verified}) =>
        OfflineVideoModel(
          videoId: 'v1',
          title: 'Lecture',
          downloadedAt: downloaded,
          filePath: '/x/video_v1.mp4',
          userId: owner,
          verifiedAt: verified,
        );

    test('same account, recently confirmed: plays without internet', () {
      expect(
          OfflinePlaybackPolicy.withoutServer(video(),
              currentUserId: 'u1', now: downloaded.add(const Duration(days: 3))),
          OfflinePlay.allowed);
    });

    test('after 30 days without a check it needs the internet; a check '
        'renews it', () {
      final later = downloaded.add(const Duration(days: 31));
      expect(
          OfflinePlaybackPolicy.withoutServer(video(),
              currentUserId: 'u1', now: later),
          OfflinePlay.needsOnlineCheck);
      expect(
          OfflinePlaybackPolicy.withoutServer(
              video(verified: later.subtract(const Duration(days: 1))),
              currentUserId: 'u1',
              now: later),
          OfflinePlay.allowed);
    });

    test('a clock set back past the last check needs the internet', () {
      expect(
          OfflinePlaybackPolicy.withoutServer(video(),
              currentUserId: 'u1',
              now: downloaded.subtract(const Duration(days: 2))),
          OfflinePlay.needsOnlineCheck);
    });

    test('another account, or signed out: never plays', () {
      expect(
          OfflinePlaybackPolicy.withoutServer(video(),
              currentUserId: 'u2', now: downloaded),
          OfflinePlay.otherAccount);
      expect(
          OfflinePlaybackPolicy.withoutServer(video(),
              currentUserId: null, now: downloaded),
          OfflinePlay.otherAccount);
      // Older downloads have no owner: the signed-in account may play them.
      expect(
          OfflinePlaybackPolicy.withoutServer(video(owner: null),
              currentUserId: 'u2', now: downloaded),
          OfflinePlay.allowed);
    });

    test('the server decides when it answers: expired or revoked stops it '
        'even inside the 30 days', () {
      expect(OfflinePlaybackPolicy.mayPlay(
              OfflinePlay.allowed, OfflineAccessCheck.denied),
          isFalse);
      expect(OfflinePlaybackPolicy.mayPlay(
              OfflinePlay.allowed, OfflineAccessCheck.unknown),
          isTrue);
      expect(OfflinePlaybackPolicy.mayPlay(
              OfflinePlay.needsOnlineCheck, OfflineAccessCheck.unknown),
          isFalse);
      expect(OfflinePlaybackPolicy.mayPlay(
              OfflinePlay.needsOnlineCheck, OfflineAccessCheck.allowed),
          isTrue);
      expect(OfflinePlaybackPolicy.mayPlay(
              OfflinePlay.otherAccount, OfflineAccessCheck.allowed),
          isFalse);
    });

    test('saved entries from older builds still load (no owner, no check)',
        () {
      final old = OfflineVideoModel.fromJson({
        'videoId': 'v9',
        'title': 'Old',
        'downloadedAt': '2026-10-01T10:00:00.000',
        'filePath': '/x/video_v9.mp4',
      });
      expect(old.userId, isNull);
      expect(old.verifiedAt, isNull);
      expect(old.lastConfirmedAt, DateTime(2026, 10, 1, 10));
      final again = OfflineVideoModel.fromJson(
          old.copyWith(userId: 'u1', verifiedAt: DateTime(2026, 11, 2)).toJson());
      expect(again.userId, 'u1');
      expect(again.verifiedAt, DateTime(2026, 11, 2));
    });
  });
}
