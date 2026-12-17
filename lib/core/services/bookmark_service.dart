import 'package:dio/dio.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/services/api_service.dart';

class BookmarkService {
  BookmarkService({this.readerEdition});

  final String? readerEdition;
  final ApiService _apiService = ApiService();

  /// Get all bookmarks for a document
  Future<List<Map<String, dynamic>>> getBookmarks(String documentId, {bool includeEditions = false}) async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.documentBookmarks,
        queryParameters: {
          'document_id': documentId,
          if (readerEdition != null) 'reader_edition': readerEdition,
          if (includeEditions) 'include_editions': 'true',
        },
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final bookmarks = response.data['data']['bookmarks'] as List;
        return bookmarks.cast<Map<String, dynamic>>();
      }
      return [];
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to fetch bookmarks: ${e.toString()}');
    }
  }

  /// Add bookmark to a page
  Future<Map<String, dynamic>> addBookmark({
    required String documentId,
    required int pageNumber,
    String? note,
    // Sent to servers since 27 Nov 2026 (older ones ignore them):
    String? location,
    String? clientId,
    String? chapterHref,
    String? chapterTitle,
    int? pageTotal,
    String? pageLayout,
  }) async {
    final data = {
      'document_id': documentId,
      'page_number': pageNumber,
      if (readerEdition != null) 'reader_edition': readerEdition,
      if (note != null) 'note': note,
      if (location != null) 'location': location,
      if (clientId != null) 'client_id': clientId,
      if (chapterHref != null) 'chapter_href': chapterHref,
      if (chapterTitle != null) 'chapter_title': chapterTitle,
      if (pageTotal != null) 'page_total': pageTotal,
      if (pageLayout != null) 'page_layout': pageLayout,
    };
    try {
      Response<dynamic> response;
      try {
        response =
            await _apiService.dio.post(ApiConstants.documentBookmarks, data: data);
      } on DioException catch (e) {
        // No answer (offline, timeout): the save may have reached the server.
        // With a client id, asking again returns that bookmark, not a second.
        if (e.response != null || clientId == null) rethrow;
        response =
            await _apiService.dio.post(ApiConstants.documentBookmarks, data: data);
      }

      // 200: the same client id was saved before (a retry); that bookmark.
      if ((response.statusCode == 201 || response.statusCode == 200) &&
          response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(response.data['message'] ?? 'Failed to add bookmark');
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to add bookmark: ${e.toString()}');
    }
  }

  /// Delete a bookmark
  Future<void> deleteBookmark(String bookmarkId) async {
    try {
      final response = await _apiService.dio.delete(
        ApiConstants.documentBookmark(bookmarkId),
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw Exception(
            response.data['message'] ?? 'Failed to delete bookmark');
      }
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to delete bookmark: ${e.toString()}');
    }
  }

  /// Update bookmark note
  Future<Map<String, dynamic>> updateBookmarkNote(
      String bookmarkId, String? note) async {
    try {
      final response = await _apiService.dio.put(
        ApiConstants.documentBookmarkNote(bookmarkId),
        data: {'note': note},
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }
      throw Exception(
          response.data['message'] ?? 'Failed to update bookmark note');
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to update bookmark note: ${e.toString()}');
    }
  }
}
