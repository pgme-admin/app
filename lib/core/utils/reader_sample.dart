import 'package:flutter/foundation.dart';

/// A free sample open in a reader. The reader shows the file as usual but
/// keeps nothing of it: no saved place, bookmarks, highlights or notes, and
/// no copy in the library. It tells this when the last page is reached.
class ReaderSample extends ChangeNotifier {
  ReaderSample({required this.bookId, this.onRetry});

  final String bookId;

  /// Fetches the sample again (the file could not be opened).
  final VoidCallback? onRetry;

  /// Shown when a highlight or note is tried in a sample.
  static const annotationsMessage =
      'Highlights and notes are available in the full book.';

  bool _atEnd = false;
  bool _ended = false;
  bool _disposed = false;

  /// The last page is on screen.
  bool get atEnd => _atEnd;

  /// The reader went past the last page (or asked for what comes next).
  bool get ended => _ended;

  void setAtEnd(bool value) {
    if (_disposed || _atEnd == value) return;
    _atEnd = value;
    notifyListeners();
  }

  void goPastEnd() {
    if (_disposed || _ended) return;
    _ended = true;
    notifyListeners();
  }

  void backToSample() {
    if (_disposed || !_ended) return;
    _ended = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
