import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/health_record_model.dart';
import '../models/medicine_model.dart';
import '../models/sos_contact_model.dart';
import 'auth_api_service.dart';

class HealthApiService {
  static final HealthApiService _instance = HealthApiService._internal();
  factory HealthApiService() => _instance;
  HealthApiService._internal();

  final AuthApiService _authService = AuthApiService();

  String get baseUrl => _authService.baseUrl;
  String? get token => _authService.accessToken;

  Map<String, String> _headers() {
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<void> _ensureTokenLoaded() async {
    if (token == null) {
      await _authService.restoreSession();
    }
  }

  /// Upload Prescription or Lab Report (PDF or Image)
  Future<HealthDocumentModel> uploadDocument({
    required List<int> fileBytes,
    required String filename,
    String recordType = 'prescription',
  }) async {
    await _ensureTokenLoaded();
    final uri = Uri.parse('$baseUrl/healthcare/seniors/me/documents/upload');
    final request = http.MultipartRequest('POST', uri);

    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    request.fields['record_type'] = recordType;

    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        fileBytes,
        filename: filename,
      ),
    );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final json = jsonDecode(response.body);
      return HealthDocumentModel.fromJson(json['data']);
    } else {
      final error = jsonDecode(response.body);
      throw Exception(error['detail'] ?? 'Failed to upload document (${response.statusCode})');
    }
  }

  /// Fetch all historical reports and prescriptions for the current senior
  Future<List<HealthDocumentModel>> fetchDocuments({String? recordType, bool familyView = false}) async {
    await _ensureTokenLoaded();
    String url = '$baseUrl/healthcare/seniors/me/documents';
    final params = <String>[];
    if (recordType != null && recordType.isNotEmpty) {
      params.add('record_type=$recordType');
    }
    if (familyView) {
      params.add('family_view=true');
    }
    if (params.isNotEmpty) {
      url += '?${params.join('&')}';
    }

    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['data'] as List? ?? [];
      return list.map((item) => HealthDocumentModel.fromJson(item)).toList();
    } else {
      throw Exception('Failed to fetch medical documents (${response.statusCode})');
    }
  }

  /// Fetch full metadata and OCR details for a single document
  Future<HealthDocumentModel> fetchDocumentDetails(String documentId) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/documents/$documentId';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      return HealthDocumentModel.fromJson(json['data']);
    } else {
      throw Exception('Failed to fetch document details (${response.statusCode})');
    }
  }

  /// Fetch allergies and chronic conditions
  Future<Map<String, List<SeniorAllergyConditionModel>>> fetchAllergiesConditions() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/allergies-conditions';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final allergiesList = json['allergies'] as List? ?? [];
      final conditionsList = json['conditions'] as List? ?? [];

      return {
        'allergies': allergiesList.map((e) => SeniorAllergyConditionModel.fromJson(e)).toList(),
        'conditions': conditionsList.map((e) => SeniorAllergyConditionModel.fromJson(e)).toList(),
      };
    } else {
      throw Exception('Failed to fetch allergies & conditions');
    }
  }

  /// Add a new allergy or condition
  Future<SeniorAllergyConditionModel> addAllergyCondition({
    required String itemType,
    required String name,
    String? severity,
    String? notes,
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/allergies-conditions';
    final payload = {
      'item_type': itemType,
      'name': name,
      'severity': severity ?? 'Moderate',
      if (notes != null) 'notes': notes,
    };

    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode(payload),
    );

    if (response.statusCode == 201) {
      final json = jsonDecode(response.body);
      return SeniorAllergyConditionModel.fromJson(json['data']);
    } else {
      throw Exception('Failed to add $itemType');
    }
  }

  /// Delete an allergy or condition
  Future<void> deleteAllergyCondition(String itemId) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/allergies-conditions/$itemId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete item');
    }
  }

  // ===========================================================================
  // HEALTH DOCUMENTS (DELETE, SHARING, DOWNLOAD)
  // ===========================================================================

  /// Delete a medical document or prescription
  Future<void> deleteDocument(String documentId) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/documents/$documentId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete medical document (${response.statusCode})');
    }
  }

  /// Toggle family access permissions for a medical document
  Future<bool> toggleDocumentFamilySharing(String documentId, bool isShared) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/documents/$documentId/sharing';
    final response = await http.patch(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({'is_family_shared': isShared}),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data['is_family_shared'] ?? isShared;
    } else {
      throw Exception('Failed to update family sharing permission');
    }
  }

  /// Get direct download or viewing URL for a document (authenticated with token)
  String getDocumentDownloadUrl(String documentId) {
    final t = token ?? '';
    return '$baseUrl/healthcare/seniors/me/documents/$documentId/download?token=$t';
  }

  // ===========================================================================
  // MEDICINE REMINDERS (MODULE 2)
  // ===========================================================================

  /// Fetch all active senior medicines with real-time schedule & adherence status
  Future<List<MedicineModel>> fetchMedicines() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/medicines';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['medicines'] as List? ?? [];
      return list.map((item) => MedicineModel.fromJson(item)).toList();
    } else {
      throw Exception('Failed to fetch medicines (${response.statusCode})');
    }
  }

  /// Add a new medicine with schedule
  Future<MedicineModel> addMedicine({
    required String name,
    required String dosageStrength,
    required String form,
    required String scheduleTime, // e.g. "08:00:00"
    required String mealRelation,
    required String colorCode,
    required int totalQuantity,
    required int remainingQuantity,
    String? instructions,
    String? startDate,
    String? endDate,
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/medicines';
    final payload = {
      'name': name,
      'dosage_strength': dosageStrength,
      'form': form,
      'meal_relation': mealRelation,
      'color_code': colorCode,
      'total_quantity': totalQuantity,
      'remaining_quantity': remainingQuantity,
      'instructions': instructions ?? 'Take as prescribed',
      if (startDate != null) 'start_date': startDate,
      if (endDate != null) 'end_date': endDate,
      'schedules': [
        {'time': scheduleTime, 'dose': 1.0}
      ]
    };

    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode(payload),
    );

    if (response.statusCode == 201) {
      // Re-fetch or return freshly created
      final meds = await fetchMedicines();
      return meds.firstWhere(
        (m) => m.name.toLowerCase() == name.toLowerCase(),
        orElse: () => meds.first,
      );
    } else {
      final error = jsonDecode(response.body);
      throw Exception(error['detail'] ?? 'Failed to add medicine');
    }
  }

  /// Update an existing medicine
  Future<void> updateMedicine(String medicineId, Map<String, dynamic> data) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/medicines/$medicineId';
    final response = await http.put(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode(data),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to update medicine (${response.statusCode})');
    }
  }

  /// Delete a medicine
  Future<void> deleteMedicine(String medicineId) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/medicines/$medicineId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete medicine (${response.statusCode})');
    }
  }

  /// Record "Taken" for a medicine bottle
  Future<Map<String, dynamic>> takeMedicine(String medicineId, {String? notes}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/medicines/$medicineId/take';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({'notes': notes ?? 'Taken via Senior Care app'}),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to record taken status');
    }
  }

  /// Record "Skipped" for a medicine dose
  Future<Map<String, dynamic>> skipMedicine(String medicineId, {String? scheduleId, String? reason, String? notes}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/medicines/$medicineId/skip';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        if (scheduleId != null) 'schedule_id': scheduleId,
        if (reason != null) 'reason': reason,
        if (notes != null) 'notes': notes,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      final error = jsonDecode(response.body);
      throw Exception(error['detail'] ?? 'Failed to record skipped status');
    }
  }

  /// Fetch medicine adherence history
  Future<List<Map<String, dynamic>>> fetchMedicineHistory() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/healthcare/seniors/me/medicines/history';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['history'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    } else {
      throw Exception('Failed to fetch medicine history');
    }
  }

  // ===========================================================================
  // EMERGENCY SOS (MODULE 3)
  // ===========================================================================

  /// Fetch all emergency contacts configured for the senior
  Future<List<SOSContactModel>> fetchEmergencyContacts() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/contacts';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['contacts'] as List? ?? [];
      return list.map((item) => SOSContactModel.fromJson(item)).toList();
    } else {
      throw Exception('Failed to fetch emergency contacts');
    }
  }

  /// Add a new emergency contact
  Future<SOSContactModel> addEmergencyContact({
    required String name,
    required String phone,
    required String relationship,
    int priority = 1,
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/contacts';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'name': name,
        'phone': phone,
        'relationship': relationship,
        'priority': priority,
      }),
    );

    if (response.statusCode == 201) {
      final json = jsonDecode(response.body);
      return SOSContactModel.fromJson(json['contact']);
    } else {
      throw Exception('Failed to add emergency contact');
    }
  }

  /// Delete an emergency contact
  Future<void> deleteEmergencyContact(String contactId) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/contacts/$contactId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete emergency contact');
    }
  }

  /// Trigger emergency SOS broadcast with GPS coordinates
  Future<Map<String, dynamic>> triggerSOS({
    required double latitude,
    required double longitude,
    String? approximateAddress,
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/sos';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'latitude': latitude,
        'longitude': longitude,
        'approximate_address': approximateAddress ?? 'Current Senior Location',
        'trigger_source': 'in_app_button',
        'battery_level_percent': 90,
      }),
    );

    if (response.statusCode == 201) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to trigger emergency SOS');
    }
  }

  /// Fetch past SOS history
  Future<List<Map<String, dynamic>>> fetchSOSHistory() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/sos/history';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['events'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    } else {
      throw Exception('Failed to fetch SOS history');
    }
  }

  /// Resolve an active emergency SOS event
  Future<void> resolveSOS(String eventId, String status, {String? notes}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/emergency/sos/$eventId/resolve';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'resolution_status': status,
        if (notes != null) 'notes': notes,
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to resolve SOS incident (${response.statusCode})');
    }
  }

  // ===========================================================================
  // FAMILY DASHBOARD & UPDATES (MODULE 4)
  // ===========================================================================

  /// Fetch all-in-one Family Portal Overview (Senior status, active SOS, medicine adherence)
  Future<Map<String, dynamic>> fetchFamilyOverview({String seniorId = 'me'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/overview';
    final response = await http.get(Uri.parse(url), headers: _headers());
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch family overview');
    }
  }

  /// Fetch family memory photos
  Future<List<Map<String, dynamic>>> fetchFamilyPhotos({String seniorId = 'me'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/photos';
    final response = await http.get(Uri.parse(url), headers: _headers());
    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['photos'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    } else {
      throw Exception('Failed to fetch family photos');
    }
  }

  /// Upload/share a new family photo
  Future<Map<String, dynamic>> uploadFamilyPhoto({
    required String title,
    required String imageUrl,
    String? caption,
    String seniorId = 'me',
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/photos';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'title': title,
        'image_url': imageUrl,
        if (caption != null) 'caption': caption,
      }),
    );
    if (response.statusCode == 201) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to share family photo');
    }
  }

  /// Delete family photo
  Future<void> deleteFamilyPhoto(String photoId, {String seniorId = 'me'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/photos/$photoId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete photo');
    }
  }

  /// Fetch family care notes
  Future<List<Map<String, dynamic>>> fetchFamilyNotes({String seniorId = 'me'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/notes';
    final response = await http.get(Uri.parse(url), headers: _headers());
    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['notes'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    } else {
      throw Exception('Failed to fetch family notes');
    }
  }

  /// Add a family care note
  Future<Map<String, dynamic>> addFamilyNote({
    required String content,
    String authorName = 'Family Member',
    String authorRole = 'Family',
    String colorCode = '#FEF3C7',
    bool isPinned = false,
    String seniorId = 'me',
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/notes';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'content': content,
        'author_name': authorName,
        'author_role': authorRole,
        'color_code': colorCode,
        'is_pinned': isPinned,
      }),
    );
    if (response.statusCode == 201) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to post care note');
    }
  }

  /// Delete family care note
  Future<void> deleteFamilyNote(String noteId, {String seniorId = 'me'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/seniors/$seniorId/notes/$noteId';
    final response = await http.delete(Uri.parse(url), headers: _headers());
    if (response.statusCode != 200) {
      throw Exception('Failed to delete care note');
    }
  }

  /// Retrieve Senior Pairing Code (e.g. SC-849201)
  Future<String> fetchPairingCode() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/pairing-code';
    final response = await http.get(Uri.parse(url), headers: _headers());
    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      return json['pairing_code'] ?? 'SC-100001';
    } else {
      throw Exception('Failed to fetch pairing code');
    }
  }

  /// Enter pairing code from Family app to link with senior
  Future<Map<String, dynamic>> pairWithSeniorCode(String pairingCode, {String relationship = 'Daughter'}) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/family/pair-code';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'pairing_code': pairingCode,
        'relationship': relationship,
      }),
    );
    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Failed to link with senior');
    }
  }

  /// Upload binary family photo (multipart image)
  Future<Map<String, dynamic>> uploadFamilyPhotoFile({
    required List<int> fileBytes,
    required String filename,
    String title = 'Family Memory',
    String? caption,
    String? takenAt,
    String seniorId = 'me',
  }) async {
    await _ensureTokenLoaded();
    final uri = Uri.parse('$baseUrl/family/seniors/$seniorId/photos/upload');
    final request = http.MultipartRequest('POST', uri);

    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    request.fields['title'] = title;
    if (caption != null) request.fields['caption'] = caption;
    if (takenAt != null) request.fields['taken_at'] = takenAt;

    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        fileBytes,
        filename: filename,
      ),
    );

    final streamedResponse = await request.send();
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return jsonDecode(response.body);
    } else {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Failed to upload photo (${response.statusCode})');
    }
  }

  /// Fetch chronological activity feed for a senior
  Future<Map<String, dynamic>> fetchActivityFeed({
    String seniorId = 'me',
    String? eventType,
    int page = 1,
    int limit = 20,
    String? startDate,
    String? endDate,
  }) async {
    await _ensureTokenLoaded();
    final queryParams = <String>['page=$page', 'limit=$limit'];
    if (eventType != null && eventType.isNotEmpty) queryParams.add('event_type=$eventType');
    if (startDate != null && startDate.isNotEmpty) queryParams.add('start_date=$startDate');
    if (endDate != null && endDate.isNotEmpty) queryParams.add('end_date=$endDate');

    final url = '$baseUrl/activity/seniors/$seniorId?${queryParams.join('&')}';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      throw Exception('Failed to fetch activity feed (${response.statusCode})');
    }
  }

  /// Register mobile device token for FCM push alerts
  Future<Map<String, dynamic>> registerDeviceToken({
    required String fcmToken,
    String deviceType = 'android',
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/notifications/register-device';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({
        'fcm_token': fcmToken,
        'device_type': deviceType,
      }),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Failed to register device token');
    }
  }

  /// Unregister device token on logout
  Future<Map<String, dynamic>> unregisterDeviceToken({
    required String fcmToken,
  }) async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/notifications/unregister-device';
    final response = await http.post(
      Uri.parse(url),
      headers: _headers(),
      body: jsonEncode({'fcm_token': fcmToken}),
    );

    if (response.statusCode == 200) {
      return jsonDecode(response.body);
    } else {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Failed to unregister device token');
    }
  }

  /// List registered devices for current user
  Future<List<Map<String, dynamic>>> listRegisteredDevices() async {
    await _ensureTokenLoaded();
    final url = '$baseUrl/notifications/devices';
    final response = await http.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 200) {
      final json = jsonDecode(response.body);
      final list = json['devices'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    } else {
      throw Exception('Failed to list registered devices');
    }
  }
}
