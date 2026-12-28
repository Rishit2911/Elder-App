import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user_model.dart';

enum SessionRestoreStatus {
  valid,
  refreshed,
  expiredOrInvalid,
  networkError,
  noSession,
}

class SessionExpiredException implements Exception {
  final String message;
  SessionExpiredException([this.message = 'Session expired. Please sign in again.']);
  @override
  String toString() => message;
}

class AuthApiService {
  // Singleton pattern
  static final AuthApiService _instance = AuthApiService._internal();
  factory AuthApiService() => _instance;
  AuthApiService._internal();

  http.Client? _client;
  Future<bool>? _refreshInFlight;

  http.Client get httpClient => _client ??= http.Client();

  @visibleForTesting
  http.Client? get testHttpClient => _client;

  @visibleForTesting
  set testHttpClient(http.Client? client) {
    _client = client;
  }

  @visibleForTesting
  void setHttpClient(http.Client? client) {
    _client = client;
  }

  /// Platform value constrained to backend devices.platform ('android', 'ios', 'web').
  static String get currentPlatform {
    if (kIsWeb) return 'web';
    if (defaultTargetPlatform == TargetPlatform.iOS) return 'ios';
    if (defaultTargetPlatform == TargetPlatform.android) return 'android';
    return 'web';
  }

  @visibleForTesting
  static String normalizeApiBaseUrl(String rawUrl) {
    final trimmed = rawUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return trimmed;
    return trimmed.endsWith('/api/v1') ? trimmed : '$trimmed/api/v1';
  }

  /// Base API URL for FastAPI backend
  /// Supports Web, Android Emulator (10.0.2.2), iOS Simulator, and custom build flags
  static String get defaultBaseUrl {
    const envUrl = String.fromEnvironment('API_URL');
    if (envUrl.isNotEmpty) {
      return normalizeApiBaseUrl(envUrl);
    }

    if (kIsWeb) {
      if (Uri.base.scheme == 'https') {
        return '${Uri.base.origin}/api/v1';
      }
      final host = Uri.base.host;
      if (host.isNotEmpty && host != 'localhost') {
        return 'http://$host:8000/api/v1';
      }
      return 'http://localhost:8000/api/v1';
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      // 10.0.2.2 maps directly to host PC localhost on Android Emulator
      return 'http://10.0.2.2:8000/api/v1';
    }
    // iOS Simulator maps directly to localhost
    return 'http://localhost:8000/api/v1';
  }

  String baseUrl = defaultBaseUrl;

  // Active authenticated session memory
  String? _accessToken;
  String? _refreshToken;
  UserModel? _currentUser;

  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  UserModel? get currentUser => _currentUser;
  bool get isAuthenticated => _accessToken != null && _currentUser != null;

  Map<String, String> get _authHeaders => {
        'Content-Type': 'application/json',
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  /// Save session state in memory and persist across app restarts
  Future<void> setSession({
    required String accessToken,
    required String refreshToken,
    required UserModel user,
  }) async {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
    _currentUser = user;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('elderly_access_token', accessToken);
      await prefs.setString('elderly_refresh_token', refreshToken);
      await prefs.setString('elderly_user_profile', jsonEncode(user.toJson()));
    } catch (e) {
      debugPrint('Failed to persist session: $e');
    }
  }

  /// Clear session state on logout
  Future<void> clearSession() async {
    _accessToken = null;
    _refreshToken = null;
    _currentUser = null;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('elderly_access_token');
      await prefs.remove('elderly_refresh_token');
      await prefs.remove('elderly_user_profile');
    } catch (e) {
      debugPrint('Failed to clear session: $e');
    }
  }

  /// Restore and validate saved session on app launch via /auth/me & /auth/refresh.
  Future<SessionRestoreStatus> restoreAndVerifySession() async {
    String? token;
    String? rToken;
    String? userJson;
    try {
      final prefs = await SharedPreferences.getInstance();
      token = prefs.getString('elderly_access_token');
      rToken = prefs.getString('elderly_refresh_token');
      userJson = prefs.getString('elderly_user_profile');
    } catch (e) {
      debugPrint('Failed to read persisted session: $e');
      return SessionRestoreStatus.noSession;
    }

    if (token == null || token.isEmpty || rToken == null || rToken.isEmpty || userJson == null) {
      return SessionRestoreStatus.noSession;
    }

    _accessToken = token;
    _refreshToken = rToken;
    try {
      _currentUser = UserModel.fromJson(jsonDecode(userJson) as Map<String, dynamic>);
    } catch (_) {
      await clearSession();
      return SessionRestoreStatus.expiredOrInvalid;
    }

    try {
      final meRes = await httpClient
          .get(
            Uri.parse('$baseUrl/auth/me'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $_accessToken',
            },
          )
          .timeout(const Duration(seconds: 25));

      if (meRes.statusCode == 200) {
        try {
          final decoded = jsonDecode(utf8.decode(meRes.bodyBytes));
          if (decoded is Map<String, dynamic> && decoded['data'] is Map<String, dynamic>) {
            _currentUser = UserModel.fromJson(decoded['data'] as Map<String, dynamic>);
            await setSession(
              accessToken: _accessToken!,
              refreshToken: _refreshToken!,
              user: _currentUser!,
            );
          }
        } catch (_) {}
        return SessionRestoreStatus.valid;
      }

      if (meRes.statusCode == 401 || meRes.statusCode == 404) {
        final refreshed = await refreshAccessToken();
        if (refreshed) {
          return SessionRestoreStatus.refreshed;
        }
        return _accessToken == null
            ? SessionRestoreStatus.expiredOrInvalid
            : SessionRestoreStatus.networkError;
      }

      if (meRes.statusCode == 403) {
        await clearSession();
        return SessionRestoreStatus.expiredOrInvalid;
      }
      return SessionRestoreStatus.networkError;
    } catch (e) {
      debugPrint('Session validation network notice: $e');
      // Network unavailable: do not wipe local tokens or falsify server authentication
      return SessionRestoreStatus.networkError;
    }
  }

  /// Backward-compatible bool session check (true ONLY when validated or refreshed).
  Future<bool> restoreSession() async {
    final status = await restoreAndVerifySession();
    return status == SessionRestoreStatus.valid || status == SessionRestoreStatus.refreshed;
  }

  /// Single-flight mutex-protected refresh rotation preventing concurrent 401 races.
  Future<bool> refreshAccessToken() async {
    if (_refreshInFlight != null) {
      return await _refreshInFlight!;
    }
    final future = _performRefresh();
    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<bool> _performRefresh() async {
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      await clearSession();
      return false;
    }
    try {
      final res = await httpClient
          .post(
            Uri.parse('$baseUrl/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'refreshToken': _refreshToken,
              'deviceUuid': 'elder-app-flutter',
              'platform': currentPlatform,
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        final data = (decoded['data'] as Map<String, dynamic>?) ?? decoded;
        final newAccess = data['access_token'] as String;
        final newRefresh = data['refresh_token'] as String;
        final userMap = data['user'];
        final user = userMap is Map<String, dynamic>
            ? UserModel.fromJson(userMap)
            : (_currentUser ??
                UserModel(
                  id: '',
                  fullName: 'User',
                  email: '',
                  phoneNumber: '',
                  role: UserRole.senior,
                ));
        await setSession(accessToken: newAccess, refreshToken: newRefresh, user: user);
        return true;
      }

      if (res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403) {
        await clearSession();
        return false;
      }
      return false;
    } catch (e) {
      debugPrint('Refresh token network error: $e');
      return false;
    }
  }

  /// Execute an authenticated HTTP call with single automatic refresh retry on 401.
  Future<http.Response> sendAuthenticatedRequest(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) async {
    if (_accessToken == null) {
      await restoreAndVerifySession();
    }
    var response = await requestFn(_authHeaders);
    if (response.statusCode == 401 && _refreshToken != null && _refreshToken!.isNotEmpty) {
      final ok = await refreshAccessToken();
      if (ok) {
        response = await requestFn(_authHeaders);
      } else if (_accessToken == null) {
        throw SessionExpiredException();
      }
    }
    return response;
  }

  // ===========================================================================
  // 1. REGISTRATION ENDPOINTS
  // ===========================================================================

  /// Senior Citizen Registration
  Future<Map<String, dynamic>> registerSenior({
    required String fullName,
    required String phoneNumber,
    required String password,
    String? preferredName,
    String? email,
    String? dateOfBirth,
    int? age,
    String? gender,
    String? bloodGroup,
    String? address,
    String? city,
    String? postalCode,
    String? primaryLanguage,
    String? emergencyNotes,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/register/senior');
    final payload = <String, dynamic>{
      'fullName': fullName,
      'phoneNumber': phoneNumber,
      'password': password,
      if (preferredName != null && preferredName.isNotEmpty) 'preferredName': preferredName,
      if (email != null && email.isNotEmpty) 'email': email,
      if (dateOfBirth != null && dateOfBirth.isNotEmpty) 'dateOfBirth': dateOfBirth,
      if (age != null) 'age': age,
      if (gender != null && gender.isNotEmpty) 'gender': gender,
      if (bloodGroup != null && bloodGroup.isNotEmpty) 'bloodGroup': bloodGroup,
      if (address != null && address.isNotEmpty) 'address': address,
      if (city != null && city.isNotEmpty) 'city': city,
      if (postalCode != null && postalCode.isNotEmpty) 'postalCode': postalCode,
      if (primaryLanguage != null && primaryLanguage.isNotEmpty) 'primaryLanguage': primaryLanguage,
      if (emergencyNotes != null && emergencyNotes.isNotEmpty) 'emergencyNotes': emergencyNotes,
    };

    final response = await httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    return _handleResponse(response);
  }

  /// Family Member Registration
  Future<Map<String, dynamic>> registerFamily({
    required String fullName,
    required String phoneNumber,
    required String password,
    String? email,
    String? relationshipType,
    String? alternatePhone,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/register/family');
    final payload = {
      'fullName': fullName,
      'phoneNumber': phoneNumber,
      'password': password,
      if (email != null && email.isNotEmpty) 'email': email,
      'relationshipType': relationshipType ?? 'other',
      if (alternatePhone != null && alternatePhone.isNotEmpty) 'alternatePhone': alternatePhone,
    };

    final response = await httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    return _handleResponse(response);
  }

  /// Caregiver / Caretaker Registration
  Future<Map<String, dynamic>> registerCaregiver({
    required String fullName,
    required String phoneNumber,
    required String password,
    String? email,
    String? serviceCity,
    double? hourlyRate,
    int? experienceYears,
    String? bio,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/register/caregiver');
    final payload = {
      'fullName': fullName,
      'phoneNumber': phoneNumber,
      'password': password,
      if (email != null && email.isNotEmpty) 'email': email,
      'serviceCity': serviceCity ?? 'Delhi NCR',
      'hourlyRate': hourlyRate ?? 250.0,
      'experienceYears': experienceYears ?? 2,
      if (bio != null && bio.isNotEmpty) 'bio': bio,
    };

    final response = await httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    return _handleResponse(response);
  }

  /// Doctor Registration
  Future<Map<String, dynamic>> registerDoctor({
    required String fullName,
    required String phoneNumber,
    required String password,
    required String medicalLicenseNumber,
    String? email,
    String specialization = 'Geriatrics',
    String qualifications = 'MBBS',
    String clinicCity = 'Delhi NCR',
    double consultationFee = 500.0,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/register/doctor');
    final payload = {
      'fullName': fullName,
      'phoneNumber': phoneNumber,
      'password': password,
      'medicalLicenseNumber': medicalLicenseNumber,
      if (email != null && email.isNotEmpty) 'email': email,
      'specialization': specialization,
      'qualifications': qualifications,
      'clinicCity': clinicCity,
      'consultationFee': consultationFee,
    };

    final response = await httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    return _handleResponse(response);
  }

  // ===========================================================================
  // 2. PASSWORD LOGIN ENDPOINTS (Family, Caregiver, Senior Fallback)
  // ===========================================================================

  /// Universal & Role-specific Login
  Future<UserModel> loginPassword({
    required String identifier,
    required String password,
    required UserRole role,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/login');
    final payload = {
      'emailOrPhone': identifier.trim(),
      'password': password,
      'role': role.name,
      'deviceUuid': 'elder-app-flutter',
      'platform': currentPlatform,
    };

    final response = await httpClient.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );

    final resData = _handleResponse(response);
    final data = resData['data'] as Map<String, dynamic>;

    final accessToken = data['access_token'] as String;
    final refreshToken = data['refresh_token'] as String;
    final userJson = data['user'] as Map<String, dynamic>;
    final user = UserModel.fromJson(userJson);

    await setSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      user: user,
    );

    return user;
  }

  // ===========================================================================
  // 3. BIOMETRIC FACE AUTHENTICATION ENDPOINTS (Senior Citizen)
  // ===========================================================================

  Future<http.StreamedResponse> _sendMultipart(http.MultipartRequest request) {
    return _client != null ? _client!.send(request) : request.send();
  }

  /// Senior Face Enrollment
  Future<Map<String, dynamic>> enrollSeniorFace({
    required String token,
    required List<int> imageBytes,
    String filename = 'face_enroll.jpg',
  }) async {
    final uri = Uri.parse('$baseUrl/auth/face/enroll');
    final request = http.MultipartRequest('POST', uri);

    request.headers['Authorization'] = 'Bearer $token';
    request.files.add(
      http.MultipartFile.fromBytes(
        'face_image',
        imageBytes,
        filename: filename,
      ),
    );

    final streamedResponse = await _sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);
    return _handleResponse(response);
  }

  /// Senior Face Verification (Login)
  Future<UserModel> verifySeniorFace({
    required String identifier,
    required List<int> imageBytes,
    String filename = 'face_verify.jpg',
  }) async {
    final uri = Uri.parse('$baseUrl/auth/face/verify');
    final request = http.MultipartRequest('POST', uri);

    request.fields['identifier'] = identifier.trim();
    request.fields['device_uuid'] = 'elder-app-flutter';

    request.files.add(
      http.MultipartFile.fromBytes(
        'face_image',
        imageBytes,
        filename: filename,
      ),
    );

    final streamedResponse = await _sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);
    final resData = _handleResponse(response);
    final data = resData['data'] as Map<String, dynamic>;

    final accessToken = data['access_token'] as String;
    final refreshToken = data['refresh_token'] as String;
    final userJson = data['user'] as Map<String, dynamic>;
    final user = UserModel.fromJson(userJson);

    await setSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      user: user,
    );

    return user;
  }

  /// Senior Face Re-Enrollment (Update face template with password verification)
  Future<UserModel> reEnrollSeniorFace({
    required String identifier,
    required String password,
    required List<int> imageBytes,
    String filename = 'face_reenroll.jpg',
  }) async {
    final uri = Uri.parse('$baseUrl/auth/face/re-enroll');
    final request = http.MultipartRequest('POST', uri);

    request.fields['identifier'] = identifier.trim();
    request.fields['password'] = password;
    request.fields['device_uuid'] = 'elder-app-flutter';

    request.files.add(
      http.MultipartFile.fromBytes(
        'face_image',
        imageBytes,
        filename: filename,
      ),
    );

    final streamedResponse = await _sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);
    final resData = _handleResponse(response);
    final data = resData['data'] as Map<String, dynamic>;

    final accessToken = data['access_token'] as String;
    final refreshToken = data['refresh_token'] as String;
    final userJson = data['user'] as Map<String, dynamic>;
    final user = UserModel.fromJson(userJson);

    await setSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      user: user,
    );

    return user;
  }

  /// Record User Biometric Consent
  Future<void> recordConsent({
    required String consentType,
    bool isGranted = true,
    String? token,
  }) async {
    final activeToken = token ?? _accessToken;
    if (activeToken == null) return;
    final uri = Uri.parse('$baseUrl/auth/consent');
    final response = await httpClient.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $activeToken',
      },
      body: jsonEncode({
        'consentType': consentType,
        'consentVersion': '1.0',
        'isGranted': isGranted,
      }),
    );
    _handleResponse(response);
  }

  /// Request Password Reset Code
  Future<Map<String, dynamic>> requestPasswordReset(String emailOrPhone) async {
    final uri = Uri.parse('$baseUrl/auth/forgot-password');
    final response = await httpClient.post(
      uri,
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({'emailOrPhone': emailOrPhone.trim()}),
    );
    return _handleResponse(response);
  }

  /// Confirm Password Reset with Code & New Password
  Future<Map<String, dynamic>> confirmPasswordReset({
    required String emailOrPhone,
    required String resetToken,
    required String newPassword,
  }) async {
    final uri = Uri.parse('$baseUrl/auth/reset-password');
    final response = await httpClient.post(
      uri,
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'emailOrPhone': emailOrPhone.trim(),
        'resetToken': resetToken.trim(),
        'newPassword': newPassword,
      }),
    );
    return _handleResponse(response);
  }

  /// Logout
  Future<void> logout() async {
    if (_accessToken != null && _refreshToken != null) {
      try {
        final uri = Uri.parse('$baseUrl/auth/logout');
        await httpClient.post(
          uri,
          headers: _authHeaders,
          body: jsonEncode({'refreshToken': _refreshToken}),
        );
      } catch (_) {}
    }
    await clearSession();
  }

  // ===========================================================================
  // INTERNAL RESPONSE PARSING
  // ===========================================================================

  Map<String, dynamic> _handleResponse(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (e) {
      throw Exception('Server returned an invalid response (Status ${response.statusCode})');
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'data': decoded};
    }

    // Extract backend error message
    String errorMsg = 'An unexpected error occurred';
    if (decoded is Map<String, dynamic>) {
      if (decoded['detail'] != null) {
        errorMsg = decoded['detail'].toString();
      } else if (decoded['message'] != null) {
        errorMsg = decoded['message'].toString();
      }
    }
    throw Exception(errorMsg);
  }
}
