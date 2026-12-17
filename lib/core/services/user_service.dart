import 'package:dio/dio.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/models/user_model.dart';
import 'package:pgme/core/services/api_service.dart';
import 'package:pgme/core/services/storage_service.dart';

class UserService {
  final ApiService _apiService = ApiService();
  final StorageService _storageService = StorageService();

  /// Get user profile
  Future<UserModel> getProfile() async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.profile,
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return UserModel.fromJson(response.data['data']['user']);
      } else {
        throw Exception(response.data['message'] ?? 'Failed to fetch profile');
      }
    } on DioException catch (e) {
      // Keep "couldn't reach the server" distinguishable from "the server
      // said no": the splash signs the user out only for the latter.
      final status = e.response?.statusCode;
      if (isNetworkFailure(e) || (status != null && status >= 500)) {
        throw ServerUnreachableException(_apiService.getErrorMessage(e));
      }
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to fetch profile: ${e.toString()}');
    }
  }

  /// Update user profile
  Future<UserModel> updateProfile(Map<String, dynamic> data) async {
    try {
      final response = await _apiService.dio.put(
        ApiConstants.profile,
        data: data,
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return UserModel.fromJson(response.data['data']['user']);
      } else {
        throw Exception(response.data['message'] ?? 'Failed to update profile');
      }
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to update profile: ${e.toString()}');
    }
  }

  /// Complete onboarding process
  Future<void> completeOnboarding() async {
    try {
      final response = await _apiService.dio.put(
        ApiConstants.onboardingComplete,
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw Exception(
            response.data['message'] ?? 'Failed to complete onboarding');
      }
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to complete onboarding: ${e.toString()}');
    }
  }

  /// Update subject selection
  Future<void> updateSubjectSelection({
    required String subjectId,
    bool isPrimary = true,
  }) async {
    try {
      final response = await _apiService.dio.put(
        ApiConstants.subjectSelection,
        data: {
          'subject_id': subjectId,
          'is_primary': isPrimary,
        },
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw Exception(
            response.data['message'] ?? 'Failed to update subject selection');
      }
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to update subject selection: ${e.toString()}');
    }
  }

  /// Get available subjects
  Future<List<Map<String, dynamic>>> getSubjects() async {
    try {
      final response = await _apiService.dio.get(
        ApiConstants.subjects,
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final subjects = response.data['data']['subjects'] as List;
        return subjects.cast<Map<String, dynamic>>();
      }

      return [];
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to fetch subjects: ${e.toString()}');
    }
  }

  /// Update FCM token for push notifications
  Future<void> updateFCMToken(String fcmToken) async {
    try {
      final deviceId = await _getDeviceId();

      final response = await _apiService.dio.post(
        ApiConstants.fcmToken,
        data: {
          'fcm_token': fcmToken,
          'device_id': deviceId,
        },
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw Exception(
            response.data['message'] ?? 'Failed to update FCM token');
      }
    } on DioException catch (e) {
      throw Exception(_apiService.getErrorMessage(e));
    } catch (e) {
      throw Exception('Failed to update FCM token: ${e.toString()}');
    }
  }

  /// Get device ID — must match ApiService/AuthService (StorageService.getOrCreateDeviceId).
  /// This used to independently recompute Build.ID (androidInfo.id), which changes on every
  /// Android OS/security update: the FCM-token endpoint uses device_id to find-or-update the
  /// caller's DeviceSession row, so sending a different, stale id here than the one used for
  /// auth reactivated old sessions on every app startup, causing spurious
  /// "multiple devices detected" warnings.
  Future<String> _getDeviceId() async {
    return _storageService.getOrCreateDeviceId();
  }
}
