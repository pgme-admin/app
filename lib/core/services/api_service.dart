import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pgme/core/constants/api_constants.dart';
import 'package:pgme/core/services/storage_service.dart';
import 'package:pgme/core/services/session_manager.dart';

/// Result of trying to refresh the access token.
enum RefreshOutcome {
  refreshed,

  /// The server rejected the refresh token: the session is over.
  rejected,

  /// The server could not be reached or failed: the session may be fine.
  unreachable,
}

/// Whether [e] means the request never got a usable answer from the server
/// (offline, DNS failure, timeout) as opposed to the server answering with
/// an error.
bool isNetworkFailure(Object e) {
  if (e is! DioException) return false;
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.connectionError:
      return true;
    case DioExceptionType.unknown:
      return e.response == null;
    default:
      return false;
  }
}

/// Thrown instead of a plain [Exception] when the server could not be reached
/// or failed (5xx), so callers can tell "offline" from "signed out".
/// [toString] matches the plain exception so existing error text is unchanged.
class ServerUnreachableException implements Exception {
  final String message;
  ServerUnreachableException(this.message);

  @override
  String toString() => 'Exception: $message';
}

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal() {
    _initializeDio();
  }

  late Dio _dio;
  final StorageService _storageService = StorageService();
  String? _cachedDeviceId;

  Dio get dio => _dio;

  void _initializeDio() {
    _dio = Dio(
      BaseOptions(
        baseUrl: ApiConstants.baseUrl,
        connectTimeout: const Duration(milliseconds: ApiConstants.connectTimeout),
        receiveTimeout: const Duration(milliseconds: ApiConstants.receiveTimeout),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    // Add request interceptor to inject access token and device ID
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          // Add access token to headers if available
          final token = await _storageService.getAccessToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }

          // Add device ID header for session validation
          final sessionId = await _storageService.getSessionId();
          if (sessionId != null && sessionId.isNotEmpty) {
            // Extract device_id from storage or use a stored device identifier
            // For now, we'll add the session tracking via a custom method
            try {
              final deviceInfo = await _getDeviceId();
              options.headers['x-device-id'] = deviceInfo;
            } catch (e) {
              // Device ID not available, continue without it
            }
          }
          return handler.next(options);
        },
        onError: (error, handler) async {
          // Handle 401 Unauthorized (token expired or session terminated)
          if (error.response?.statusCode == 401) {
            // Only a request that carried a session can end one. Sign-in and
            // OTP endpoints are called without a token and answer a wrong
            // code with 401; that is an ordinary error for the login screen,
            // not a "session ended" for the whole app.
            final auth = error.requestOptions.headers['Authorization']?.toString();
            if (auth == null || !auth.startsWith('Bearer ')) {
              return handler.next(error);
            }

            // A 401 from the refresh endpoint itself must NEVER trigger another
            // refresh — doing so re-hits this endpoint, gets another 401, and
            // recurses forever, freezing the app on the splash screen. Treat it
            // as a terminal session invalidation and propagate.
            if (error.requestOptions.path.contains(ApiConstants.refreshToken)) {
              SessionManager().markSessionInvalidated(SessionEndReason.fromServer(
                terminationReasonOf(error.response?.data),
                fallback: SessionEndReason.expired,
              ));
              await _storageService.clearAll();
              return handler.next(error);
            }

            // SESSION_TERMINATED: the server has no active session for this
            // device (signed out by an admin or from another device, the
            // device limit, idle-pruned, or the device id changed). Terminal;
            // refreshing cannot fix it. Newer backends say which in
            // details.reason; without one the wording stays neutral.
            final errorCode = _getErrorCodeFromResponse(error.response?.data);

            if (errorCode == 'SESSION_TERMINATED') {
              SessionManager().markSessionInvalidated(
                SessionEndReason.fromServer(terminationReasonOf(error.response?.data)),
              );
              await _storageService.clearAll();
              return handler.next(error);
            }

            // Normal token expiration - try to refresh
            final outcome = await _refreshToken();
            switch (outcome) {
              case RefreshOutcome.refreshed:
                // Retry the original request
                final options = error.requestOptions;
                final token = await _storageService.getAccessToken();
                options.headers['Authorization'] = 'Bearer $token';

                try {
                  final response = await _dio.fetch(options);
                  return handler.resolve(response);
                } catch (e) {
                  return handler.next(error);
                }
              case RefreshOutcome.rejected:
                // The server looked at the refresh token and said no: the
                // session really is over. Say why when the server did.
                SessionManager().markSessionInvalidated(SessionEndReason.fromServer(
                  _lastRefreshRejectReason,
                  fallback: SessionEndReason.expired,
                ));
                await _storageService.clearAll();
                return handler.next(error);
              case RefreshOutcome.unreachable:
                // Offline, timed out, or the server errored. Nothing says the
                // session is over, so keep the tokens (and the user signed
                // in); the next request will try again.
                SessionManager().reportConnectivityProblem();
                return handler.next(DioException(
                  requestOptions: error.requestOptions,
                  type: DioExceptionType.connectionError,
                  error: error.error,
                  message: 'Could not refresh the session: server unreachable',
                ));
            }
          }

          // Handle 403 Forbidden (onboarding incomplete)
          if (error.response?.statusCode == 403) {
            final message = _getMessageFromResponse(error.response?.data);
            if (message?.contains('onboarding') ?? false) {
              // Navigation will be handled by the UI layer
            }
          }

          return handler.next(error);
        },
      ),
    );

    // Add logging interceptor for debugging (remove in production)
    _dio.interceptors.add(
      LogInterceptor(
        requestBody: true,
        responseBody: true,
        error: true,
        logPrint: (obj) {
          // Only log in debug mode
          // print(obj);
        },
      ),
    );
  }

  Future<RefreshOutcome>? _refreshInFlight;

  /// `details.reason` of the last refresh the server rejected, if it sent one.
  String? _lastRefreshRejectReason;

  // Multiple requests can 401 at the same moment (e.g. several dashboard
  // calls firing together). Without de-duplication each one independently
  // calls /refresh and overwrites the other's freshly-saved tokens. Share
  // one in-flight refresh across all of them instead.
  Future<RefreshOutcome> _refreshToken() {
    return _refreshInFlight ??= _performTokenRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<RefreshOutcome> _performTokenRefresh() async {
    _lastRefreshRejectReason = null;
    try {
      final refreshToken = await _storageService.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        return RefreshOutcome.rejected;
      }

      // Use a bare Dio with NO interceptors so a 401 on the refresh call can
      // never re-enter onError and recurse into another refresh attempt.
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: ApiConstants.baseUrl,
          connectTimeout:
              const Duration(milliseconds: ApiConstants.connectTimeout),
          receiveTimeout:
              const Duration(milliseconds: ApiConstants.receiveTimeout),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
        ),
      );

      // The device id lets a backend from Phase 3 on bind a refresh token
      // issued before it (no device) to this device's session. Older
      // backends ignore the header.
      final headers = <String, dynamic>{};
      try {
        headers['x-device-id'] = await _getDeviceId();
      } catch (_) {
        // No device id: refresh without it, as before.
      }

      final response = await refreshDio.post(
        ApiConstants.refreshToken,
        data: {'refresh_token': refreshToken},
        options: Options(headers: headers),
      );

      final responseData = _parseResponseData(response.data);
      if (response.statusCode == 200 && responseData['success'] == true) {
        final data = responseData['data'] as Map<String, dynamic>;
        await _storageService.saveAccessToken(data['access_token']);
        await _storageService.saveRefreshToken(data['refresh_token']);
        return RefreshOutcome.refreshed;
      }

      return RefreshOutcome.rejected;
    } on DioException catch (e) {
      final outcome = classifyRefreshFailure(e);
      if (outcome == RefreshOutcome.rejected) {
        _lastRefreshRejectReason = terminationReasonOf(e.response?.data);
      }
      return outcome;
    } catch (e) {
      // Our own parsing failed; nothing says the session is over.
      return RefreshOutcome.unreachable;
    }
  }

  /// A refresh that failed with [e]: rejected when the server answered with
  /// a client error (the refresh token itself is bad), unreachable when there
  /// was no answer (offline, DNS, timeout) or the server failed (5xx, 429).
  /// Only "rejected" may sign the user out.
  @visibleForTesting
  static RefreshOutcome classifyRefreshFailure(DioException e) {
    final status = e.response?.statusCode;
    if (status != null && status >= 400 && status < 500 && status != 408 && status != 429) {
      return RefreshOutcome.rejected;
    }
    return RefreshOutcome.unreachable;
  }

  // Error handling helper
  String getErrorMessage(dynamic error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Connection timeout. Please check your internet connection.';
        case DioExceptionType.badResponse:
          final statusCode = error.response?.statusCode;
          final message = _getMessageFromResponse(error.response?.data);

          if (statusCode == 400) {
            return message ?? 'Invalid request. Please check your input.';
          } else if (statusCode == 401) {
            return message ?? 'Session expired. Please login again.';
          } else if (statusCode == 403) {
            return message ?? 'Access denied.';
          } else if (statusCode == 404) {
            return 'Resource not found.';
          } else if (statusCode == 500) {
            return 'Server error. Please try again later.';
          }
          return message ?? 'An error occurred. Please try again.';
        case DioExceptionType.cancel:
          return 'Request was cancelled.';
        case DioExceptionType.connectionError:
          return "You're offline or we couldn't reach the server. Please check your connection and try again.";
        default:
          return 'An unexpected error occurred. Please try again.';
      }
    }
    return 'An error occurred. Please try again.';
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
      return {};
    }
  }

  /// Helper to safely extract message from response data
  String? _getMessageFromResponse(dynamic data) {
    if (data == null) return null;
    if (data is String) {
      try {
        final parsed = jsonDecode(data) as Map<String, dynamic>;
        return parsed['message'] as String?;
      } catch (_) {
        return null;
      }
    } else if (data is Map) {
      return data['message'] as String?;
    }
    return null;
  }

  /// `details.reason` of a `SESSION_TERMINATED` answer (Phase 3 backends),
  /// e.g. `signed_out_by_admin`, `device_limit`, `signed_out_elsewhere`,
  /// `expired`. Null when the answer has none.
  @visibleForTesting
  static String? terminationReasonOf(dynamic data) {
    dynamic parsed = data;
    if (data is String) {
      try {
        parsed = jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    if (parsed is! Map) return null;
    final details = parsed['details'];
    if (details is! Map) return null;
    final reason = details['reason'];
    return reason is String && reason.isNotEmpty ? reason : null;
  }

  /// Helper to extract error code from response data
  String? _getErrorCodeFromResponse(dynamic data) {
    if (data == null) return null;
    if (data is String) {
      try {
        final parsed = jsonDecode(data) as Map<String, dynamic>;
        return parsed['error_code'] as String?;
      } catch (_) {
        return null;
      }
    } else if (data is Map) {
      return data['error_code'] as String?;
    }
    return null;
  }

  /// Get device ID for session validation
  Future<String> _getDeviceId() async {
    if (_cachedDeviceId != null) {
      return _cachedDeviceId!;
    }

    // Must match what AuthService sends at login (StorageService.getOrCreateDeviceId) —
    // previously this used OS-provided IDs (Build.ID on Android, which changes on every
    // OS/security update) which caused spurious "session terminated" logouts.
    final deviceId = await _storageService.getOrCreateDeviceId();
    _cachedDeviceId = deviceId;
    return deviceId;
  }
}
