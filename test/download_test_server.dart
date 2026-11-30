import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

// Shared by the download tests (not a test itself).

/// A file server for one file, as S3 serves a signed GET: Range, ETag,
/// If-Match. It can stop after [cutAfter] bytes (a dropped connection) or
/// send [contentType].
class FileServer implements HttpClientAdapter {
  FileServer(this.bytes);
  Uint8List bytes;
  String etag = '"v1"';
  String contentType = 'video/mp4';
  /// Drops the connection once after this many bytes of the file.
  int? cutAfter;
  bool ignoreRange = false;
  final requests = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final headers = {
      for (final e in options.headers.entries) e.key.toLowerCase(): '${e.value}'
    };
    requests.add(headers);
    var start = 0;
    var status = 200;
    final range = headers['range'];
    if (range != null && !ignoreRange) {
      final ifMatch = headers['if-match'];
      if (ifMatch != null && ifMatch != etag) {
        return ResponseBody.fromString('<Error>PreconditionFailed</Error>', 412,
            headers: {
              'content-type': ['application/xml']
            });
      }
      start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
      status = 206;
    }
    final body = Uint8List.sublistView(bytes, start);
    final controller = StreamController<Uint8List>();
    final cut = cutAfter;
    () async {
      const chunk = 1000;
      for (var i = 0; i < body.length; i += chunk) {
        final end = i + chunk > body.length ? body.length : i + chunk;
        if (cut != null && start + end > cut) {
          cutAfter = null; // once
          final keep = cut - start - i;
          if (keep > 0) controller.add(Uint8List.sublistView(body, i, i + keep));
          controller.addError(const SocketException('Connection reset by peer'));
          await controller.close();
          return;
        }
        controller.add(Uint8List.sublistView(body, i, end));
        await Future<void>.delayed(Duration.zero);
      }
      await controller.close();
    }();
    return ResponseBody(controller.stream, status, headers: {
      'content-type': [contentType],
      'content-length': ['${body.length}'],
      'etag': [etag],
      if (status == 206)
        'content-range': ['bytes $start-${bytes.length - 1}/${bytes.length}'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Uint8List sample(int n, [int seed = 7]) =>
    Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) % 251));

