import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'auth_api_service.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  final AuthApiService _auth = AuthApiService();

  @visibleForTesting
  http.Client? testHttpClient;

  http.Client get _client => testHttpClient ?? _auth.httpClient;

  Map<String, String> get _testHeaders => {
        'Content-Type': 'application/json',
        if (_auth.accessToken != null && _auth.accessToken!.isNotEmpty)
          'Authorization': 'Bearer ${_auth.accessToken}',
      };

  Future<http.Response> _send(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) {
    if (testHttpClient != null) {
      return requestFn(_testHeaders);
    }
    return _auth.sendAuthenticatedRequest(requestFn);
  }

  String get baseUrl => _auth.baseUrl;

  // ---------------------------------------------------------------------------
  // 1. HEALTHCARE & MEDICINES
  // ---------------------------------------------------------------------------

  /// GET /api/v1/healthcare/seniors/{seniorId}/dashboard-summary
  Future<Map<String, dynamic>> getDashboardSummary(String seniorId) async {
    try {
      final uri = Uri.parse('$baseUrl/healthcare/seniors/$seniorId/dashboard-summary');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getDashboardSummary error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/healthcare/seniors/{seniorId}/medicines
  Future<Map<String, dynamic>> getSeniorMedicines(String seniorId) async {
    try {
      final uri = Uri.parse('$baseUrl/healthcare/seniors/$seniorId/medicines');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getSeniorMedicines error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/healthcare/medicines/logs
  Future<Map<String, dynamic>> logMedicineAdherence({
    required String scheduleId,
    required String status, // taken, missed, snoozed
    String? seniorId,
    String? reason,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/healthcare/medicines/logs');
      final body = jsonEncode({
        'schedule_id': scheduleId,
        'senior_id': seniorId ?? _auth.currentUser?.id ?? 'me',
        'scheduled_timestamp': DateTime.now().toUtc().toIso8601String(),
        'status': status,
        if (reason != null) 'notes': reason,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] logMedicineAdherence error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/healthcare/seniors/{seniorId}/records
  Future<Map<String, dynamic>> getHealthRecords(String seniorId, {String recordType = 'vitals'}) async {
    try {
      final uri = Uri.parse('$baseUrl/healthcare/seniors/$seniorId/records?record_type=$recordType');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getHealthRecords error: $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 2. EMERGENCY SOS
  // ---------------------------------------------------------------------------

  /// POST /api/v1/emergency/sos
  Future<Map<String, dynamic>> triggerSOS({
    double latitude = 26.9124,
    double longitude = 75.7873,
    String triggerSource = 'in_app_button',
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/emergency/sos');
      final body = jsonEncode({
        'latitude': latitude,
        'longitude': longitude,
        'trigger_source': triggerSource,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] triggerSOS error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/emergency/sos/{eventId}/resolve
  Future<Map<String, dynamic>> resolveSOS({
    required String eventId,
    required String resolutionStatus, // resolved, false_alarm
    String? notes,
    String? resolutionNotes,
  }) async {
    try {
      final resolvedNotes = notes ?? resolutionNotes;
      final uri = Uri.parse('$baseUrl/emergency/sos/$eventId/resolve');
      final body = jsonEncode({
        'resolution_status': resolutionStatus,
        if (resolvedNotes != null) 'notes': resolvedNotes,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] resolveSOS error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/emergency/contacts
  Future<Map<String, dynamic>> getEmergencyContacts() async {
    try {
      final uri = Uri.parse('$baseUrl/emergency/contacts');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getEmergencyContacts error: $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 3. CAREGIVERS & BOOKINGS (PHASE 4 MARKETPLACE)
  // ---------------------------------------------------------------------------

  /// GET /api/v1/caregivers/search
  Future<Map<String, dynamic>> searchCaregivers({String? city}) async {
    try {
      final query = (city != null && city.isNotEmpty) ? '?city=${Uri.encodeComponent(city)}' : '';
      final uri = Uri.parse('$baseUrl/caregivers/search$query');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] searchCaregivers error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/services
  Future<List<dynamic>> getServices() async {
    try {
      final uri = Uri.parse('$baseUrl/services');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      final parsed = _parseResponse(res);
      if (parsed['data'] is List) return parsed['data'] as List<dynamic>;
      return [];
    } catch (e) {
      debugPrint('[ApiService] getServices error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/bookings
  Future<Map<String, dynamic>> createCaregiverBooking({
    required String seniorId,
    required String caregiverId,
    required String serviceId,
    required String startDatetime,
    required String endDatetime,
    String bookingType = 'hourly',
    String? serviceAddress,
    String? specialInstructions,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/bookings');
      final body = jsonEncode({
        'senior_id': seniorId,
        'caregiver_id': caregiverId,
        'service_id': serviceId,
        'booking_type': bookingType,
        'start_datetime': startDatetime,
        'end_datetime': endDatetime,
        if (serviceAddress != null && serviceAddress.isNotEmpty) 'service_address': serviceAddress,
        if (specialInstructions != null && specialInstructions.isNotEmpty) 'special_instructions': specialInstructions,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] createCaregiverBooking error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/bookings/my
  Future<Map<String, dynamic>> getMyBookings() async {
    try {
      final uri = Uri.parse('$baseUrl/bookings/my');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getMyBookings error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/bookings/{bookingId}/cancel
  Future<Map<String, dynamic>> cancelBooking(String bookingId, {String? reason}) async {
    try {
      final uri = Uri.parse('$baseUrl/bookings/$bookingId/cancel');
      final body = jsonEncode({if (reason != null && reason.isNotEmpty) 'reason': reason});
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] cancelBooking error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/bookings/{bookingId}/reschedule
  Future<Map<String, dynamic>> rescheduleBooking({
    required String bookingId,
    required String newStartDatetime,
    required String newEndDatetime,
    String? reason,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/bookings/$bookingId/reschedule');
      final body = jsonEncode({
        'new_start_datetime': newStartDatetime,
        'new_end_datetime': newEndDatetime,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] rescheduleBooking error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/bookings/{bookingId}/visit-report
  Future<Map<String, dynamic>> submitVisitReport({
    required String bookingId,
    required List<String> activitiesPerformed,
    required String moodObservation,
    required String caregiverNotes,
    String? vitalBloodPressure,
    int? vitalPulse,
    double? vitalSugar,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/bookings/$bookingId/visit-report');
      final body = jsonEncode({
        'activities_performed': activitiesPerformed,
        'mood_observation': moodObservation,
        'caregiver_notes': caregiverNotes,
        if (vitalBloodPressure != null) 'vital_blood_pressure': vitalBloodPressure,
        if (vitalPulse != null) 'vital_pulse': vitalPulse,
        if (vitalSugar != null) 'vital_sugar': vitalSugar,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] submitVisitReport error: $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 4. AI ASSISTANT & CHAT
  // ---------------------------------------------------------------------------

  /// POST /api/v1/assistant/chat
  Future<Map<String, dynamic>> chatWithAssistant({
    required String message,
    String? seniorId,
    String? conversationId,
    String language = 'auto',
    bool includeAudio = false,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/assistant/chat');
      final body = jsonEncode({
        'message': message,
        'language_preference': language,
        'language': language,
        'include_audio': includeAudio,
        if (seniorId != null) 'senior_id': seniorId,
        if (conversationId != null) 'conversation_id': conversationId,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] chatWithAssistant error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/assistant/actions/{actionId}/confirm
  Future<Map<String, dynamic>> confirmAssistantAction({
    required String actionId,
    required String confirmationToken,
    required String decision, // 'confirm' or 'cancel'
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/assistant/actions/$actionId/confirm');
      final body = jsonEncode({
        'confirmation_token': confirmationToken,
        'decision': decision,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] confirmAssistantAction error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/assistant/history
  /// Fetches persistent conversation history from the backend if available.
  Future<Map<String, dynamic>> getChatHistory({String? seniorId, String? sessionId}) async {
    try {
      final queryParams = <String, String>{
        if (seniorId != null) 'senior_id': seniorId,
        if (sessionId != null) 'session_id': sessionId,
      };
      final uri = Uri.parse('$baseUrl/assistant/history').replace(queryParameters: queryParams.isEmpty ? null : queryParams);
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getChatHistory error (may be pending backend implementation): $e');
      rethrow;
    }
  }

  /// DELETE /api/v1/assistant/history
  /// Clears conversation history for the current session or senior.
  Future<Map<String, dynamic>> clearChatHistory({String? seniorId, String? sessionId}) async {
    try {
      final uri = Uri.parse('$baseUrl/assistant/history');
      final body = jsonEncode({
        if (seniorId != null) 'senior_id': seniorId,
        if (sessionId != null) 'session_id': sessionId,
      });
      final res = await _send((h) => _client.delete(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] clearChatHistory error (may be pending backend implementation): $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 5. CONSULTATIONS & HOSPITALS
  // ---------------------------------------------------------------------------

  /// GET /api/v1/consultations/nearby-hospitals
  Future<Map<String, dynamic>> getNearbyHospitals({
    double? latitude,
    double? longitude,
    String? locationQuery,
    double radiusKm = 10.0,
  }) async {
    try {
      final params = <String, String>{
        'radius_km': radiusKm.toString(),
      };
      if (latitude != null && longitude != null) {
        params['latitude'] = latitude.toString();
        params['longitude'] = longitude.toString();
      } else if (locationQuery != null && locationQuery.trim().isNotEmpty) {
        params['location_query'] = locationQuery.trim();
      } else {
        throw Exception('GPS coordinates or manual location required to search nearby hospitals.');
      }
      final uri = Uri.parse('$baseUrl/consultations/nearby-hospitals')
          .replace(queryParameters: params);
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getNearbyHospitals error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/consultations/detect-location
  Future<Map<String, dynamic>> detectApproximateLocation() async {
    try {
      final uri = Uri.parse('$baseUrl/consultations/detect-location');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] detectApproximateLocation error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/consultations/my-location
  Future<Map<String, dynamic>> getSavedLocation() async {
    try {
      final uri = Uri.parse('$baseUrl/consultations/my-location');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getSavedLocation error: $e');
      rethrow;
    }
  }

  /// PUT /api/v1/consultations/my-location
  Future<Map<String, dynamic>> saveUserLocation({
    double? latitude,
    double? longitude,
    String? locationQuery,
    String? city,
    String? postalCode,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/consultations/my-location');
      final body = jsonEncode({
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (locationQuery != null && locationQuery.trim().isNotEmpty)
          'location_query': locationQuery.trim(),
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (postalCode != null && postalCode.trim().isNotEmpty) 'postal_code': postalCode.trim(),
      });
      final res = await _send((h) => _client.put(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] saveUserLocation error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/consultations/doctors
  Future<Map<String, dynamic>> getDoctors({
    String? specialization,
    double? latitude,
    double? longitude,
    String? locationQuery,
    double radiusKm = 10.0,
  }) async {
    try {
      final params = <String, String>{};
      if (specialization != null && specialization.trim().isNotEmpty) {
        params['specialization'] = specialization.trim();
      }
      if (latitude != null && longitude != null) {
        params['latitude'] = latitude.toString();
        params['longitude'] = longitude.toString();
        params['radius_km'] = radiusKm.toString();
      } else if (locationQuery != null && locationQuery.trim().isNotEmpty) {
        params['location_query'] = locationQuery.trim();
        params['radius_km'] = radiusKm.toString();
      }
      final uri = Uri.parse('$baseUrl/consultations/doctors')
          .replace(queryParameters: params.isEmpty ? null : params);
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getDoctors error: $e');
      rethrow;
    }
  }

  /// GET /api/v1/consultations/family-doctor
  Future<Map<String, dynamic>> getFamilyDoctor({String? seniorId}) async {
    try {
      final param = seniorId != null ? '?senior_id=$seniorId' : '';
      final uri = Uri.parse('$baseUrl/consultations/family-doctor$param');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getFamilyDoctor error: $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 6. FAMILY LINKING & INVITATIONS
  // ---------------------------------------------------------------------------

  /// GET /api/v1/family/links
  Future<Map<String, dynamic>> getFamilyLinks() async {
    try {
      final uri = Uri.parse('$baseUrl/family/links');
      final res = await _send((h) => _client.get(uri, headers: h))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] getFamilyLinks error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/family/invite
  Future<Map<String, dynamic>> inviteFamilyMember({
    required String targetPhone,
    required String relationship,
    String? inviteeEmail,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/family/invite');
      final body = jsonEncode({
        'targetPhone': targetPhone,
        'relationship': relationship,
        if (inviteeEmail != null) 'inviteeEmail': inviteeEmail,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] inviteFamilyMember error: $e');
      rethrow;
    }
  }

  /// POST /api/v1/family/link/approve
  Future<Map<String, dynamic>> approveFamilyLink({
    required String invitationId,
    bool approved = true,
    bool canManageMedications = true,
    bool canViewRecords = true,
    bool canBookServices = true,
    int emergencyPriority = 1,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/family/link/approve');
      final body = jsonEncode({
        'invitationId': invitationId,
        'approved': approved,
        'canManageMedications': canManageMedications,
        'canViewRecords': canViewRecords,
        'canBookServices': canBookServices,
        'emergencyPriority': emergencyPriority,
      });
      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      return _parseResponse(res);
    } catch (e) {
      debugPrint('[ApiService] approveFamilyLink error: $e');
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // 7. CAREGIVER PORTAL & SHIFT ACTIONS (FIX 6)
  // ---------------------------------------------------------------------------

  /// GET /api/v1/caregivers/me
  Future<Map<String, dynamic>> getMyCaregiverProfile() async {
    final uri = Uri.parse('$baseUrl/caregivers/me');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// PUT /api/v1/caregivers/me
  Future<Map<String, dynamic>> updateMyCaregiverProfile({
    bool? isAvailableForHire,
    String? bio,
    double? hourlyRate,
  }) async {
    final uri = Uri.parse('$baseUrl/caregivers/me');
    final body = jsonEncode({
      if (isAvailableForHire != null) 'is_available_for_hire': isAvailableForHire,
      if (bio != null) 'bio': bio,
      if (hourlyRate != null) 'hourly_rate': hourlyRate,
    });
    final res = await _send((h) => _client.put(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/caregivers/me/availability
  Future<List<dynamic>> getMyCaregiverAvailability() async {
    final uri = Uri.parse('$baseUrl/caregivers/me/availability');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    final parsed = _parseResponse(res);
    return (parsed['data'] as List?) ?? [];
  }

  /// POST /api/v1/caregivers/me/availability
  Future<Map<String, dynamic>> addCaregiverAvailabilitySlot({
    required int dayOfWeek,
    required String startTime,
    required String endTime,
  }) async {
    final uri = Uri.parse('$baseUrl/caregivers/me/availability');
    final body = jsonEncode({
      'day_of_week': dayOfWeek,
      'start_time': startTime,
      'end_time': endTime,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// PUT /api/v1/caregivers/me/availability/{slotId}
  Future<Map<String, dynamic>> updateCaregiverAvailabilitySlot(
    String slotId, {
    required int dayOfWeek,
    required String startTime,
    required String endTime,
  }) async {
    final uri = Uri.parse('$baseUrl/caregivers/me/availability/$slotId');
    final body = jsonEncode({
      'day_of_week': dayOfWeek,
      'start_time': startTime,
      'end_time': endTime,
    });
    final res = await _send((h) => _client.put(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// DELETE /api/v1/caregivers/me/availability/{slotId}
  Future<Map<String, dynamic>> deleteCaregiverAvailabilitySlot(String slotId) async {
    final uri = Uri.parse('$baseUrl/caregivers/me/availability/$slotId');
    final res = await _send((h) => _client.delete(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/caregivers/me/verification-documents
  Future<List<dynamic>> getMyCaregiverVerificationDocuments() async {
    final uri = Uri.parse('$baseUrl/caregivers/me/verification-documents');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    final parsed = _parseResponse(res);
    return (parsed['data'] as List?) ?? [];
  }

  /// POST /api/v1/caregivers/me/verification-documents
  Future<Map<String, dynamic>> uploadCaregiverVerificationDocument({
    required String documentType,
    required String documentNumber,
    required List<int> fileBytes,
    required String filename,
  }) async {
    final uri = Uri.parse('$baseUrl/caregivers/me/verification-documents');
    final res = await _auth.sendAuthenticatedRequest((headers) async {
      final request = http.MultipartRequest('POST', uri);
      if (headers.containsKey('Authorization')) {
        request.headers['Authorization'] = headers['Authorization']!;
      }
      request.fields['document_type'] = documentType;
      request.fields['document_number'] = documentNumber;
      request.files.add(
        http.MultipartFile.fromBytes('file', fileBytes, filename: filename),
      );
      final streamed = await request.send().timeout(const Duration(seconds: 25));
      return await http.Response.fromStream(streamed);
    });
    return _parseResponse(res);
  }

  /// GET /api/v1/bookings/{bookingId}/visit-report
  Future<Map<String, dynamic>> getBookingVisitReport(String bookingId) async {
    final uri = Uri.parse('$baseUrl/bookings/$bookingId/visit-report');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/caregivers/me/bookings
  Future<Map<String, dynamic>> getMyCaregiverBookings({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/caregivers/me/bookings$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/bookings/{bookingId}/accept
  Future<Map<String, dynamic>> acceptBooking(String bookingId) async {
    final uri = Uri.parse('$baseUrl/bookings/$bookingId/accept');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/bookings/{bookingId}/reject
  Future<Map<String, dynamic>> rejectBooking(String bookingId, {String? reason}) async {
    final uri = Uri.parse('$baseUrl/bookings/$bookingId/reject');
    final body = jsonEncode({if (reason != null) 'reason': reason});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/bookings/{bookingId}/check-in
  Future<Map<String, dynamic>> checkInBooking(String bookingId, {double? latitude, double? longitude}) async {
    final uri = Uri.parse('$baseUrl/bookings/$bookingId/check-in');
    final body = jsonEncode({
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  // ---------------------------------------------------------------------------
  // 8. ADMIN PORTAL ENDPOINTS (FIX 7)
  // ---------------------------------------------------------------------------

  /// GET /api/v1/admin/overview
  Future<Map<String, dynamic>> getAdminOverview() async {
    final uri = Uri.parse('$baseUrl/admin/overview');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/caregivers/pending
  Future<Map<String, dynamic>> getPendingCaregivers() async {
    final uri = Uri.parse('$baseUrl/admin/caregivers/pending');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/caregivers/{caregiverId}/approve
  Future<Map<String, dynamic>> approveCaregiver(String caregiverId) async {
    final uri = Uri.parse('$baseUrl/admin/caregivers/$caregiverId/approve');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/caregivers/{caregiverId}/reject
  Future<Map<String, dynamic>> rejectCaregiver(String caregiverId, {String? reason}) async {
    final uri = Uri.parse('$baseUrl/admin/caregivers/$caregiverId/reject');
    final body = jsonEncode({'decision': 'reject', if (reason != null) 'reason': reason});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/bookings
  Future<Map<String, dynamic>> getAdminBookings({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/admin/bookings$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/disputes
  Future<List<dynamic>> getAdminDisputes({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/admin/disputes$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    final parsed = _parseResponse(res);
    return (parsed['data'] as List?) ?? [];
  }

  /// POST /api/v1/admin/disputes/{disputeId}/resolve
  Future<Map<String, dynamic>> resolveAdminDispute(String disputeId, {required String resolutionNotes, String status = 'resolved'}) async {
    final uri = Uri.parse('$baseUrl/admin/disputes/$disputeId/resolve');
    final body = jsonEncode({'status': status, 'resolution_notes': resolutionNotes});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/payments
  Future<Map<String, dynamic>> getAdminPayments({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/admin/payments$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/sos-alerts
  Future<Map<String, dynamic>> getAdminSosAlerts({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/admin/sos-alerts$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/sos-alerts/{sosId}/resolve
  Future<Map<String, dynamic>> resolveAdminSosAlert(String sosId, {String? notes}) async {
    final uri = Uri.parse('$baseUrl/admin/sos-alerts/$sosId/resolve');
    final body = jsonEncode({'resolution_status': 'resolved', if (notes != null) 'notes': notes});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/users
  Future<Map<String, dynamic>> getAdminUsers({String? role}) async {
    final query = role != null ? '?role=$role' : '';
    final uri = Uri.parse('$baseUrl/admin/users$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/caregivers
  Future<Map<String, dynamic>> getAllCaregiversAdmin({String? statusFilter}) async {
    final query = statusFilter != null ? '?status_filter=$statusFilter' : '';
    final uri = Uri.parse('$baseUrl/admin/caregivers$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/caregivers/{caregiverId}/suspend
  Future<Map<String, dynamic>> suspendCaregiver(String caregiverId, {String? reason}) async {
    final uri = Uri.parse('$baseUrl/admin/caregivers/$caregiverId/suspend');
    final body = jsonEncode({'decision': 'suspend', if (reason != null) 'reason': reason});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/caregivers/{caregiverId}/reinstate
  Future<Map<String, dynamic>> reinstateCaregiver(String caregiverId, {String? reason}) async {
    final uri = Uri.parse('$baseUrl/admin/caregivers/$caregiverId/reinstate');
    final body = jsonEncode({'decision': 'approve', if (reason != null) 'reason': reason});
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/doctors
  Future<Map<String, dynamic>> getAllDoctorsAdmin() async {
    final uri = Uri.parse('$baseUrl/admin/doctors');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/doctors/{doctorId}/verify
  Future<Map<String, dynamic>> verifyDoctorAdmin(String doctorId, {bool isVerified = true}) async {
    final uri = Uri.parse('$baseUrl/admin/doctors/$doctorId/verify?is_verified=$isVerified');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/doctors/{doctorId}/toggle-active
  Future<Map<String, dynamic>> toggleDoctorActiveAdmin(String doctorId, {required bool isActive}) async {
    final uri = Uri.parse('$baseUrl/admin/doctors/$doctorId/toggle-active?is_active=$isActive');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/admin/services
  Future<List<dynamic>> getAdminServices() async {
    final uri = Uri.parse('$baseUrl/admin/services');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    final parsed = _parseResponse(res);
    return (parsed['data'] as List?) ?? [];
  }

  /// POST /api/v1/admin/services
  Future<Map<String, dynamic>> createAdminService({
    required String title,
    required String category,
    required String description,
    required double baseHourlyRate,
    int minimumHours = 2,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/services');
    final body = jsonEncode({
      'title': title,
      'category': category,
      'description': description,
      'base_hourly_rate': baseHourlyRate,
      'minimum_hours': minimumHours,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/admin/users/{userId}/toggle-active
  Future<Map<String, dynamic>> toggleUserActiveAdmin(String userId, {required bool isActive}) async {
    final uri = Uri.parse('$baseUrl/admin/users/$userId/toggle-active?is_active=$isActive');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// GET /api/v1/consultations/doctors/me
  Future<Map<String, dynamic>> getMyDoctorProfile() async {
    final uri = Uri.parse('$baseUrl/consultations/doctors/me');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// PUT /api/v1/consultations/doctors/me
  Future<Map<String, dynamic>> updateMyDoctorProfile({
    String? specialization,
    String? clinicAddress,
    String? contactPhone,
    double? consultationFee,
    String? availableDays,
    String? availableHours,
  }) async {
    final uri = Uri.parse('$baseUrl/consultations/doctors/me');
    final body = jsonEncode({
      if (specialization != null) 'specialization': specialization,
      if (clinicAddress != null) 'clinic_address': clinicAddress,
      if (contactPhone != null) 'contact_phone': contactPhone,
      if (consultationFee != null) 'consultation_fee': consultationFee,
      if (availableDays != null) 'available_days': availableDays,
      if (availableHours != null) 'available_hours': availableHours,
    });
    final res = await _send((h) => _client.put(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/consultations/appointments/{appointmentId}/vitals
  Future<Map<String, dynamic>> recordAppointmentVitals(
    String appointmentId, {
    int? bpSystolic,
    int? bpDiastolic,
    int? heartRate,
    double? glucose,
    double? spo2,
    double? temperature,
    String? notes,
  }) async {
    final uri = Uri.parse('$baseUrl/consultations/appointments/$appointmentId/vitals');
    final body = jsonEncode({
      if (bpSystolic != null) 'vital_bp_systolic': bpSystolic,
      if (bpDiastolic != null) 'vital_bp_diastolic': bpDiastolic,
      if (heartRate != null) 'vital_heart_rate': heartRate,
      if (glucose != null) 'vital_blood_glucose': glucose,
      if (spo2 != null) 'vital_oxygen_saturation': spo2,
      if (temperature != null) 'vital_temperature': temperature,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  // ---------------------------------------------------------------------------
  // CLINIC CONSULTATION APPOINTMENTS (NO VIDEO TELECONSULTATION)
  // ---------------------------------------------------------------------------

  /// GET /api/v1/consultations/appointments
  Future<Map<String, dynamic>> getClinicAppointments({String? seniorId}) async {
    final query = (seniorId != null && seniorId.isNotEmpty) ? '?senior_id=$seniorId' : '';
    final uri = Uri.parse('$baseUrl/consultations/appointments$query');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/consultations/appointments
  Future<Map<String, dynamic>> createClinicAppointment({
    required String doctorId,
    required DateTime scheduledTime,
    required String reason,
    String appointmentType = 'clinic_visit',
    String? seniorId,
  }) async {
    final uri = Uri.parse('$baseUrl/consultations/appointments');
    final body = jsonEncode({
      'doctor_id': doctorId,
      if (seniorId != null && seniorId.isNotEmpty) 'senior_id': seniorId,
      'scheduled_time': scheduledTime.toUtc().toIso8601String(),
      'appointment_type': appointmentType,
      'reason_for_consultation': reason,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// PATCH /api/v1/consultations/appointments/{appointmentId}/status
  Future<Map<String, dynamic>> updateClinicAppointmentStatus(
    String appointmentId, {
    required String status,
    DateTime? scheduledTime,
    String? doctorNotes,
  }) async {
    final uri = Uri.parse('$baseUrl/consultations/appointments/$appointmentId/status');
    final body = jsonEncode({
      'status': status,
      if (scheduledTime != null) 'scheduled_time': scheduledTime.toUtc().toIso8601String(),
      if (doctorNotes != null) 'doctor_notes': doctorNotes,
    });
    final res = await _send((h) => _client.patch(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  /// POST /api/v1/family/links/{relationshipId}/revoke
  Future<Map<String, dynamic>> revokeFamilyLink(String relationshipId) async {
    final uri = Uri.parse('$baseUrl/family/links/$relationshipId/revoke');
    final res = await _send((h) => _client.post(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    return _parseResponse(res);
  }

  // ---------------------------------------------------------------------------
  // RESPONSE HANDLER
  // ---------------------------------------------------------------------------
  Map<String, dynamic> _parseResponse(http.Response response) {
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (e) {
      throw Exception('Server returned an invalid JSON response (${response.statusCode})');
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'data': decoded};
    }

    String errorMsg = 'HTTP ${response.statusCode}';
    if (decoded is Map<String, dynamic>) {
      final detail = decoded['detail'];
      if (detail is List && detail.isNotEmpty) {
        final first = detail.first;
        errorMsg = first is Map && first['msg'] != null
            ? first['msg'].toString()
            : detail.map((e) => e.toString()).join('; ');
      } else if (detail != null) {
        errorMsg = detail.toString();
      } else if (decoded['message'] != null) {
        errorMsg = decoded['message'].toString();
      }
    }
    throw Exception(errorMsg);
  }
}
