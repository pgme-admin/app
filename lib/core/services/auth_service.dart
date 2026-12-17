import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/auth_response_model.dart';
import 'package:pgme/core/models/device_limit.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/storage_service.dart';

class AuthService {
  final ApiService _apiService = ApiService();
  final StorageService _storageService = StorageService();

  /// Names of the devices the server signed out to make room for this sign-in
  /// (device limit set to "sign out the oldest"), from the last sign-in.
  List<String> lastSignedOutDevices = const [];

  /// Verify MSG91 token with backend and get JWT tokens
  Future<AuthResponseModel> verifyMSG91Token(
    String msg91AccessToken,
  ) async {
    try {
      // Get device information
      final deviceInfo = await _getDeviceInfo();

      debugPrint('=== Calling Backend Verify Widget ===');
      debugPrint('URL: ${ApiConstants.baseUrl}${ApiConstants.verifyWidget}');
      debugPrint('MSG91 Token: ${msg91AccessToken.substring(0, min(20, msg91AccessToken.length))}...');
      debugPrint('Device Info: $deviceInfo');

      final response = await _apiService.dio.post(
        ApiConstants.verifyWidget,
        data: {
          'access_token': msg91AccessToken,
          'device_id': deviceInfo['device_id'],
          'device_name': deviceInfo['device_name'],
          'device_type': deviceInfo['device_type'],
        },
      );

      debugPrint('Backend Response Status: ${response.statusCode}');
      debugPrint('Backend Response: ${response.data}');
      debugPrint('Backend Response Type: ${response.data.runtimeType}');

      // Handle case where response.data might be a String instead of Map
      final responseData = _parseResponseData(response.data);

      if (response.statusCode == 200 && responseData['success'] == true) {
        return await _saveSignIn(responseData['data'] as Map<String, dynamic>);
      } else {
        throw Exception(responseData['message'] ?? 'Authentication failed');
      }
    } on DioException catch (e) {
      debugPrint('=== DioException in verifyMSG91Token ===');
      debugPrint('Type: ${e.type}');
      debugPrint('Message: ${e.message}');
      debugPrint('Response status: ${e.response?.statusCode}');
      debugPrint('Response data: ${e.response?.data}');
      // At the device limit: the server lists the devices and gives a
      // one-time ticket, so the student can continue without a new OTP.
      final limit = e.response?.statusCode == 409
          ? DeviceLimitException.fromResponse(e.response?.data)
          : null;
      if (limit != null) throw limit;
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      debugPrint('=== General exception in verifyMSG91Token ===');
      debugPrint('Error: $e');
      debugPrint('Error type: ${e.runtimeType}');
      throw Exception('Authentication failed: ${e.toString()}');
    }
  }

  /// Store a successful sign-in answer and return it.
  Future<AuthResponseModel> _saveSignIn(Map<String, dynamic> data) async {
    final authData = AuthResponseModel.fromJson(data);

    // Store tokens in secure storage
    await _storageService.saveAuthTokens(
      accessToken: authData.accessToken,
      refreshToken: authData.refreshToken,
      sessionId: authData.sessionId,
      userId: authData.user.userId,
      onboardingCompleted: authData.user.onboardingCompleted,
    );

    final signedOut = data['signed_out_devices'];
    lastSignedOutDevices = signedOut is List
        ? signedOut
            .map(DeviceLimitDevice.fromJson)
            .whereType<DeviceLimitDevice>()
            .map((d) => d.deviceName)
            .toList()
        : const [];

    return authData;
  }

  /// Finish a sign-in refused at the device limit: sign out the chosen
  /// devices and sign this one in, with the ticket from the refusal (no new
  /// OTP). Throws [DeviceLimitException] when there is still no room and
  /// [DeviceLimitTicketExpiredException] when the ticket is no longer valid.
  Future<AuthResponseModel> resolveDeviceLimit(
    String resolveToken,
    List<String> signOutSessionIds,
  ) async {
    // A bare client: no stored token, no session interceptor (this is a
    // sign-in, not a signed-in request).
    final dio = Dio(BaseOptions(
      baseUrl: ApiConstants.baseUrl,
      connectTimeout: const Duration(milliseconds: ApiConstants.connectTimeout),
      receiveTimeout: const Duration(milliseconds: ApiConstants.receiveTimeout),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
    ));
    try {
      final response = await dio.post(
        ApiConstants.resolveDeviceLimit,
        data: {
          'resolve_token': resolveToken,
          'sign_out_session_ids': signOutSessionIds,
        },
      );
      final responseData = _parseResponseData(response.data);
      if (response.statusCode == 200 && responseData['success'] == true) {
        return await _saveSignIn(responseData['data'] as Map<String, dynamic>);
      }
      throw Exception(responseData['message'] ?? 'Authentication failed');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 409) {
        final limit = DeviceLimitException.fromResponse(e.response?.data);
        if (limit != null) throw limit;
      }
      if (status == 401) {
        throw DeviceLimitTicketExpiredException();
      }
      throw Exception(_apiService.getErrorMessage(e));
    }
  }

  /// Refresh access token using refresh token
  Future<bool> refreshToken() async {
    try {
      final refreshToken = await _storageService.getRefreshToken();
      if (refreshToken == null) {
        return false;
      }

      final response = await _apiService.dio.post(
        ApiConstants.refreshToken,
        data: {'refresh_token': refreshToken},
      );

      // Handle case where response.data might be a String instead of Map
      final responseData = _parseResponseData(response.data);

      if (response.statusCode == 200 && responseData['success'] == true) {
        final data = responseData['data'] as Map<String, dynamic>;
        await _storageService.saveAccessToken(data['access_token']);
        await _storageService.saveRefreshToken(data['refresh_token']);
        return true;
      }

      return false;
    } catch (e) {
      return false;
    }
  }

  /// Logout user and clear session
  Future<void> logout() async {
    try {
      final sessionId = await _storageService.getSessionId();

      await _apiService.dio.post(
        ApiConstants.logout,
        data: sessionId != null ? {'session_id': sessionId} : null,
      );
    } catch (e) {
      // Ignore errors during logout, still clear local storage
    } finally {
      await _storageService.clearAll();
    }
  }

  /// Get active sessions for the user
  Future<List<Map<String, dynamic>>> getActiveSessions() async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.activeSessions,
      );

      // Handle case where response.data might be a String instead of Map
      final responseData = _parseResponseData(response.data);

      if (response.statusCode == 200 && responseData['success'] == true) {
        final data = responseData['data'] as Map<String, dynamic>;
        final sessions = data['sessions'] as List;
        return sessions.cast<Map<String, dynamic>>();
      }

      return [];
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to fetch sessions: ${e.toString()}');
    }
  }

  /// Logout a specific device session
  Future<void> logoutDeviceSession(String sessionId) async {
    try {
      await _apiService.dio.delete(
        ApiConstants.deviceSession(sessionId),
      );
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to logout device: ${e.toString()}');
    }
  }

  /// Get device information for session tracking
  Future<Map<String, String>> _getDeviceInfo() async {
    final deviceInfo = DeviceInfoPlugin();
    String deviceName = 'Unknown Device';
    String deviceType = 'Unknown';

    try {
      if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo;
        deviceName = '${androidInfo.brand} ${androidInfo.model}';
        deviceType = 'Android';
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo;
        deviceName = '${iosInfo.name} ${iosInfo.model}';
        deviceType = 'iOS';
      }
    } catch (e) {
      // Use defaults if device info fetch fails
    }

    // Must match ApiService._getDeviceId — both go through the same stable,
    // persisted identifier (StorageService.getOrCreateDeviceId) instead of
    // computing OS device info independently, which could drift/mismatch
    // (Build.ID changes on Android OS updates; identifierForVendor can be null).
    final deviceId = await _storageService.getOrCreateDeviceId();

    return {
      'device_id': deviceId,
      'device_name': deviceName,
      'device_type': deviceType,
    };
  }

  /// Helper to parse response data that might be String or Map
  Map<String, dynamic> _parseResponseData(dynamic data) {
    if (data is String) {
      return jsonDecode(data) as Map<String, dynamic>;
    } else if (data is Map<String, dynamic>) {
      return data;
    } else if (data is Map) {
      return Map<String, dynamic>.from(data);
    } else {
      throw Exception('Unexpected response format: ${data.runtimeType}');
    }
  }
}
