import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/ebook_access_service.dart'
    show NoConnectionException, isNoConnectionError;
import 'package:pgme/core/utils/json_fields.dart';

/// A short-lived link to an e-book's free sample.
class EbookSample {
  const EbookSample({
    required this.url,
    this.format,
    this.title,
    this.expiresAt,
    this.sizeBytes,
  });

  final String url;

  /// 'epub' or 'pdf' as the server says; the file itself decides.
  final String? format;
  final String? title;
  final DateTime? expiresAt;
  final int? sizeBytes;

  /// Null when there is nothing to open.
  static EbookSample? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = jsonText(raw['url']);
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
      return null;
    }
    return EbookSample(
      url: url!,
      format: jsonText(raw['format'])?.toLowerCase(),
      title: jsonText(raw['title']),
      expiresAt: DateTime.tryParse('${raw['expires_at'] ?? ''}')?.toUtc(),
      sizeBytes:
          raw['size_bytes'] is num ? (raw['size_bytes'] as num).toInt() : null,
    );
  }

  bool isExpired(DateTime now) =>
      expiresAt != null &&
      !expiresAt!.isAfter(now.toUtc().add(const Duration(seconds: 5)));
}

/// The sample cannot be had; the message is for the reader.
class SampleException implements Exception {
  const SampleException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The link stopped working: a new one has to be asked for.
class SampleLinkExpired implements Exception {
  const SampleLinkExpired();
}

/// Free samples: opened from a temporary file that is deleted afterwards.
/// Never part of the library or the offline downloads.
class EbookSampleService {
  Future<EbookSample> fetch(String bookId) async {
    try {
      final response =
          await ApiService().dio.get(ApiConstants.bookSample(bookId));
      final data = response.data is Map ? response.data['data'] : null;
      final sample = EbookSample.fromJson(data);
      if (sample == null) {
        throw const SampleException('This sample is not available right now.');
      }
      return sample;
    } on DioException catch (e) {
      throw failureOf(e);
    }
  }

  /// What a failed request means for the reader.
  @visibleForTesting
  static Exception failureOf(DioException e) {
    if (isNoConnectionError(e)) return const NoConnectionException();
    final status = e.response?.statusCode;
    if (status == 404) {
      return const SampleException('This book has no free sample any more.');
    }
    final message =
        e.response?.data is Map ? jsonText(e.response!.data['message']) : null;
    if (status != null && status < 500 && message != null) {
      return SampleException(message);
    }
    return const SampleException(
        "Couldn't open this sample. Please try again.");
  }

  /// Downloads the file to a temporary folder. The caller deletes it.
  Future<File> download(
    EbookSample sample, {
    required String bookId,
    CancelToken? cancelToken,
    void Function(double progress)? onProgress,
  }) async {
    final dir = await folder();
    final safeId = bookId.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    final file = File('${dir.path}/'
        '${safeId}_${DateTime.now().microsecondsSinceEpoch}.sample');
    try {
      await Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 2),
      )).download(
        sample.url,
        file.path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          final size = total > 0 ? total : (sample.sizeBytes ?? 0);
          if (size > 0) onProgress?.call((received / size).clamp(0.0, 1.0));
        },
      );
      return file;
    } on DioException catch (e) {
      await deleteQuietly(file);
      if (CancelToken.isCancel(e)) rethrow;
      // Storage answers an expired link with 403 (or 400).
      final status = e.response?.statusCode;
      if (status == 400 || status == 403 || status == 410) {
        throw const SampleLinkExpired();
      }
      if (status == 404) {
        throw const SampleException('This sample is not available right now.');
      }
      if (isNoConnectionError(e)) throw const NoConnectionException();
      throw const SampleException(
          "Couldn't download this sample. Please try again.");
    } on FileSystemException {
      await deleteQuietly(file);
      throw const SampleException(
          'Not enough storage space to open this sample.');
    }
  }

  /// 'epub' or 'pdf' from the file's own first bytes, or null.
  static Future<String?> formatOf(File file) async {
    if (!await file.exists()) return null;
    final input = await file.open();
    try {
      final head = await input.read(1024);
      if (head.length >= 4 &&
          head[0] == 0x50 &&
          head[1] == 0x4b &&
          head[2] == 0x03 &&
          head[3] == 0x04) {
        return 'epub';
      }
      // A PDF may have a few bytes before its header.
      if (String.fromCharCodes(head).contains('%PDF-')) return 'pdf';
      return null;
    } finally {
      await input.close();
    }
  }

  static Future<Directory> folder() async {
    final dir =
        Directory('${(await getTemporaryDirectory()).path}/pgme_samples');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Files left behind by a crash.
  static Future<void> sweep() async {
    try {
      final old = DateTime.now().subtract(const Duration(hours: 1));
      await for (final entry in (await folder()).list()) {
        if (entry is! File) continue;
        if ((await entry.lastModified()).isBefore(old)) {
          await deleteQuietly(entry);
        }
      }
    } catch (e) {
      debugPrint('[SAMPLE] sweep failed: $e');
    }
  }

  static Future<void> deleteQuietly(File? file) async {
    try {
      if (file != null && await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[SAMPLE] file not deleted: $e');
    }
  }
}
