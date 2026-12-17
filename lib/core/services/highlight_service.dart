import 'package:dio/dio.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/services/api_service.dart';

/// A highlight/note request that failed. [toString] matches the plain
/// exceptions thrown before, so existing messages are unchanged.
class HighlightRequestException implements Exception {
  const HighlightRequestException(this.message, {this.statusCode});

  final String message;

  /// Null when the server gave no answer (offline, timeout).
  final int? statusCode;

  /// The row does not exist (any more).
  bool get isGone => statusCode == 404;

  /// The server looked at the request and refused it.
  bool get isRefused =>
      statusCode != null &&
      statusCode! >= 400 &&
      statusCode! < 500 &&
      statusCode != 401 &&
      statusCode != 408 &&
      statusCode != 429;

  @override
  String toString() => 'Exception: $message';
}

class HighlightService {
  HighlightService({this.readerEdition});

  final String? readerEdition;
  final ApiService _apiService = ApiService();

  HighlightRequestException _failure(DioException e) =>
      HighlightRequestException(_apiService.getErrorMessage(e),
          statusCode: e.response?.statusCode);

  /// Get all highlights for a document
  Future<List<Map<String, dynamic>>> getHighlights(String documentId, {bool includeEditions = false}) async =>
      (await getHighlightsPage(documentId, includeEditions: includeEditions)).highlights;

  /// The highlights of a document and what the server accepts (`sync`, null
  /// for servers before 27 Nov 2026).
  Future<({List<Map<String, dynamic>> highlights, Map<String, dynamic>? sync})>
      getHighlightsPage(String documentId, {bool includeEditions = false}) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.documentHighlights,
        queryParameters: {
          'document_id': documentId,
          if (readerEdition != null) 'reader_edition': readerEdition,
          if (includeEditions) 'include_editions': 'true',
        },
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final data = response.data['data'];
        final highlights = data['highlights'] as List;
        final sync = data['sync'];
        return (
          highlights: highlights.cast<Map<String, dynamic>>(),
          sync: sync is Map ? Map<String, dynamic>.from(sync) : null,
        );
      }
      return (highlights: <Map<String, dynamic>>[], sync: null);
    } on DioException catch (e) {
      throw _failure(e);
    } catch (e) {
      throw Exception('Failed to fetch highlights: ${e.toString()}');
    }
  }

  /// Add a highlight to a document
  Future<Map<String, dynamic>> addHighlight({
    required String documentId,
    required int pageNumber,
    required int startOffset,
    required int endOffset,
    required String highlightedText,
    String color = 'yellow',
    String? note,
    List<Map<String, dynamic>>? boundsData,
    String annotationType = 'highlight',
    // Sent to servers since 27 Nov 2026 (older ones ignore them):
    String? location,
    String? clientId,
    String? chapterHref,
    String? chapterTitle,
    int? pageTotal,
    String? pageLayout,
  }) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.documentHighlights,
        data: {
          'document_id': documentId,
          'page_number': pageNumber,
          if (readerEdition != null) 'reader_edition': readerEdition,
          'start_offset': startOffset,
          'end_offset': endOffset,
          'highlighted_text': highlightedText,
          'color': color,
          'annotation_type': annotationType,
          if (note != null) 'note': note,
          if (boundsData != null) 'bounds_data': boundsData,
          if (location != null) 'location': location,
          if (clientId != null) 'client_id': clientId,
          if (chapterHref != null) 'chapter_href': chapterHref,
          if (chapterTitle != null) 'chapter_title': chapterTitle,
          if (pageTotal != null) 'page_total': pageTotal,
          if (pageLayout != null) 'page_layout': pageLayout,
        },
      );

      // 200: the same client id was saved before (a retry); that row.
      if ((response.statusCode == 201 || response.statusCode == 200) &&
          response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(response.data['message'] ?? 'Failed to add highlight');
    } on DioException catch (e) {
      throw _failure(e);
    } catch (e) {
      throw Exception('Failed to add highlight: ${e.toString()}');
    }
  }

  /// Update a highlight's note
  Future<Map<String, dynamic>> updateHighlightNote(
      String highlightId, String? note) async {
    try {
      final response = await _apiService.dio.put(
        ApiConstants.documentHighlightNote(highlightId),
        data: {'note': note},
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(response.data['message'] ?? 'Failed to update note');
    } on DioException catch (e) {
      throw _failure(e);
    } catch (e) {
      throw Exception('Failed to update note: ${e.toString()}');
    }
  }

  /// Change a highlight's colour (or highlight / underline) in place.
  /// Servers since 27 Nov 2026 only: check `sync.style_update` first.
  Future<Map<String, dynamic>> updateHighlightStyle(String highlightId,
      {String? color, String? annotationType}) async {
    try {
      final response = await _apiService.dio.patch(
        ApiConstants.documentHighlightStyle(highlightId),
        data: {
          if (color != null) 'color': color,
          if (annotationType != null) 'annotation_type': annotationType,
        },
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(response.data['message'] ?? 'Failed to update highlight');
    } on DioException catch (e) {
      throw _failure(e);
    } catch (e) {
      throw Exception('Failed to update highlight: ${e.toString()}');
    }
  }

  /// Delete a highlight
  Future<void> deleteHighlight(String highlightId) async {
    try {
      final response = await _apiService.dio.delete(
        ApiConstants.documentHighlight(highlightId),
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw Exception(response.data['message'] ?? 'Failed to delete highlight');
      }
    } on DioException catch (e) {
      throw _failure(e);
    } catch (e) {
      throw Exception('Failed to delete highlight: ${e.toString()}');
    }
  }
}
