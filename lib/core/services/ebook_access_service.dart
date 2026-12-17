import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/ebook_access_model.dart';
import 'package:pgme/core/models/gateway_models.dart';
import 'package:pgme/core/services/api_service.dart';

class EbookAccessService {
  final ApiService _apiService = ApiService();

  /// Create a gateway session for ebook access
  Future<GatewaySession> initSession(
    String bookId, {
    Map<String, dynamic>? billingAddress,
    String? couponCode,
    bool? termsAccepted,
  }) async {
    try {
      debugPrint('=== EbookAccessService: Creating gateway session for book $bookId ===');

      final response = await _apiService.dio.post(
        ApiConstants.activeInitUserRead,
        data: {
          'book_id': bookId,
          if (billingAddress != null) 'billing_address': billingAddress,
          if (couponCode != null) 'coupon_code': couponCode,
          if (termsAccepted != null) 'terms_accepted': termsAccepted,
        },
      );

      if (response.statusCode == 201 && response.data['success'] == true) {
        final data = response.data['data'] as Map<String, dynamic>;
        return GatewaySession.fromJson(data);
      }

      throw Exception('Failed to create gateway session');
    } on DioException catch (e) {
      debugPrint('DioException creating ebook gateway session: ${e.message}');
      if (e.response?.data != null && e.response?.data['message'] != null) {
        throw Exception(e.response?.data['message']);
      }
      throw Exception('Network error: ${e.message}');
    } catch (e) {
      debugPrint('Error creating ebook gateway session: $e');
      rethrow;
    }
  }

  /// Confirm ebook access after gateway checkout
  Future<GatewayVerificationResponse> confirmSession({
    required String paymentSessionId,
    required String paymentId,
    String? signature,
  }) async {
    try {
      debugPrint('=== EbookAccessService: Confirming gateway session ===');

      final response = await _apiService.dio.post(
        ApiConstants.activeConfirmUserRead,
        data: {
          'payment_session_id': paymentSessionId,
          'payment_id': paymentId,
          if (signature != null) 'signature': signature,
        },
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final data = response.data['data'] as Map<String, dynamic>;
        return GatewayVerificationResponse.fromJson(data);
      }

      throw Exception('Gateway session confirmation failed');
    } on DioException catch (e) {
      debugPrint('DioException confirming ebook gateway session: ${e.message}');
      if (e.response?.data != null && e.response?.data['message'] != null) {
        throw Exception(e.response?.data['message']);
      }
      throw Exception('Network error: ${e.message}');
    } catch (e) {
      debugPrint('Error confirming ebook gateway session: $e');
      rethrow;
    }
  }

  /// Free e-book (Aviraj, 29 Nov 2026): puts it in the student's library
  /// with no payment. Already in the library also counts as done.
  Future<void> claimFree(String bookId) async {
    try {
      final response = await _apiService.dio.post(
        ApiConstants.activeClaimFreeRead,
        data: {'book_id': bookId},
      );
      final ok = (response.statusCode == 200 || response.statusCode == 201) &&
          response.data['success'] == true;
      if (!ok) throw Exception('The e-book could not be added to your library');
    } on DioException catch (e) {
      debugPrint('DioException claiming free ebook: ${e.message}');
      if (isNoConnectionError(e)) throw const NoConnectionException();
      if (e.response?.data is Map && e.response?.data['message'] != null) {
        throw Exception(e.response?.data['message']);
      }
      throw Exception("Couldn't reach the server. Please try again.");
    }
  }

  /// Get user's accessible ebooks
  Future<List<EbookAccessModel>> getUserAccessibleEbooks() async {
    try {
      debugPrint('=== EbookAccessService: Getting accessible ebooks ===');

      final response = await _apiService.dio.get(ApiConstants.activeUserReads);

      if (response.statusCode == 200 && response.data['success'] == true) {
        final data = response.data['data'] as Map<String, dynamic>;
        final ebooksList = data['ebooks'] as List;
        return ebooksList
            .map((json) => EbookAccessModel.fromJson(json as Map<String, dynamic>))
            .toList();
      }

      throw Exception('Failed to load accessible ebooks');
    } on DioException catch (e) {
      debugPrint('DioException getting accessible ebooks: ${e.message}');
      if (e.response?.data != null && e.response?.data['message'] != null) {
        throw Exception(e.response?.data['message']);
      }
      throw Exception('Network error: ${e.message}');
    } catch (e) {
      debugPrint('Error getting accessible ebooks: $e');
      rethrow;
    }
  }

  /// Get ebook view URL (presigned URL for reading)
  Future<Map<String, dynamic>> getEbookViewUrl(String bookId) async {
    try {
      debugPrint('=== EbookAccessService: Getting view URL for book $bookId ===');

      final response = await _apiService.dio.get(
        ApiConstants.activeReadViewUrl(bookId),
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['data'] as Map<String, dynamic>;
      }

      throw Exception('Failed to get ebook URL');
    } on DioException catch (e) {
      debugPrint('DioException getting ebook view URL: ${e.message}');
      if (isNoConnectionError(e)) throw const NoConnectionException();
      if (e.response?.data != null && e.response?.data['message'] != null) {
        throw Exception(e.response?.data['message']);
      }
      throw Exception("Couldn't reach the server. Please try again.");
    } catch (e) {
      debugPrint('Error getting ebook view URL: $e');
      rethrow;
    }
  }
}

/// A request could not reach the server at all (offline, DNS failure,
/// timeout), as opposed to the server refusing it. Callers can fall back to
/// a copy already on the device.
class NoConnectionException implements Exception {
  const NoConnectionException();

  @override
  String toString() =>
      'No internet connection. Check your connection and try again.';
}

/// True for [NoConnectionException] and Dio errors that never got a
/// response from the server.
bool isNoConnectionError(Object error) {
  if (error is NoConnectionException) return true;
  if (error is! DioException) return false;
  if (error.error is SocketException) return true;
  switch (error.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return true;
    default:
      return false;
  }
}
