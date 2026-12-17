import 'package:dio/dio.dart';
import 'package:pgme/core/services/ebook_access_service.dart'
    show isNoConnectionError;
import 'package:pgme/core/utils/epub_file.dart';

/// What the EPUB reader says when a book cannot be opened, in the full
/// screen reader and in the pane beside a video. Every message is followed by
/// a Retry button.
String epubLoadErrorMessage(Object error, {bool sample = false}) {
  if (sample) return 'This sample could not be opened.';
  if (error is FormatException) {
    return 'This e-book file could not be read. Please contact support.';
  }
  if (isNoConnectionError(error) || isLegacyEbookNetworkError(error)) {
    return 'You are offline. Connect to the internet and tap Retry. '
        'Books you download open without internet.';
  }
  final refused = _refusal(error);
  if (refused != null) return refused;
  return 'Could not download this e-book. Please try again.';
}

/// The server's own words when it refused the book (not bought, access
/// ended, removed). Null for anything else.
String? _refusal(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    final data = error.response?.data;
    final message = data is Map ? data['message'] : null;
    if (status == 403) {
      return _notBought(message) ??
          (message is String && message.trim().isNotEmpty
              ? message.trim()
              : 'You do not have access to this book.');
    }
    if (status == 404) return 'This book is no longer available.';
    return null;
  }
  // The e-book services turn a refusal into Exception('<server message>').
  final text = error.toString().replaceFirst('Exception: ', '').trim();
  final notBought = _notBought(text);
  if (notBought != null) return notBought;
  final lower = text.toLowerCase();
  if (lower.contains('book not found') || lower.contains('not available')) {
    return 'This book is no longer available.';
  }
  if (lower.contains('access') &&
      (lower.contains('revoked') || lower.contains('do not have'))) {
    return text;
  }
  return null;
}

/// A sample-only e-book: the reader can not open the full book.
String? _notBought(Object? message) {
  if (message is! String) return null;
  final lower = message.toLowerCase();
  if (lower.contains('not purchased') || lower.contains('not bought')) {
    return 'You have not bought this e-book yet. Its free sample is in the '
        'e-book store.';
  }
  return null;
}
