import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/family_member_model.dart';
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
  http.Client get _client => _authService.httpClient;

  static const Duration _timeout = Duration(seconds: 15);

  Future<http.Response> _sendAuth(
    Future<http.Response> Function(Map<String, String> headers) fn,
  ) {
    return _authService.sendAuthenticatedRequest(fn);
  }

  String _extractError(http.Response response, String fallback) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map && first['msg'] != null) {
            return first['msg'].toString();
          }
          return detail.map((e) => e.toString()).join('; ');
        }
        if (detail != null) return detail.toString();
        if (decoded['message'] != null) return decoded['message'].toString();
      }
    } catch (_) {}
    return '$fallback (${response.statusCode})';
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
    String seniorId = 'me',
  }) async {
    await _ensureTokenLoaded();
    Future<http.Response> sendMultipart() async {
      final uri = Uri.parse('$baseUrl/healthcare/seniors/$seniorId/documents/upload');
      final request = http.MultipartRequest('POST', uri);
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.fields['record_type'] = recordType;
      request.files.add(
        http.MultipartFile.fromBytes('file', fileBytes, filename: filename),
      );
      final streamed = await request.send().timeout(_timeout);
      return http.Response.fromStream(streamed);
    }

    var response = await sendMultipart();
    if (response.statusCode == 401) {
      final ok = await _authService.refreshAccessToken();
      if (ok) {
        response = await sendMultipart();
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return HealthDocumentModel.fromJson(json['data']);
    }
    throw Exception(_extractError(response, 'Failed to upload document'));
  }

  /// Fetch all historical reports and prescriptions for the current or selected senior
  Future<List<HealthDocumentModel>> fetchDocuments({
    String? recordType,
    bool familyView = false,
    String seniorId = 'me',
  }) async {
    String url = '$baseUrl/healthcare/seniors/$seniorId/documents';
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

    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['data'] as List? ?? [];
      return list.map((item) => HealthDocumentModel.fromJson(item)).toList();
    }
    throw Exception(_extractError(response, 'Failed to fetch medical documents'));
  }

  /// Fetch full metadata and OCR details for a single document
  Future<HealthDocumentModel> fetchDocumentDetails(String documentId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/documents/$documentId';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return HealthDocumentModel.fromJson(json['data']);
    }
    throw Exception(_extractError(response, 'Failed to fetch document details'));
  }

  /// Fetch allergies and chronic conditions
  Future<Map<String, List<SeniorAllergyConditionModel>>> fetchAllergiesConditions({
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/allergies-conditions';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final allergiesList = json['allergies'] as List? ?? [];
      final conditionsList = json['conditions'] as List? ?? [];
      return {
        'allergies': allergiesList.map((e) => SeniorAllergyConditionModel.fromJson(e)).toList(),
        'conditions': conditionsList.map((e) => SeniorAllergyConditionModel.fromJson(e)).toList(),
      };
    }
    throw Exception(_extractError(response, 'Failed to fetch allergies & conditions'));
  }

  /// Add a new allergy or condition
  Future<SeniorAllergyConditionModel> addAllergyCondition({
    required String itemType,
    required String name,
    String? severity,
    String? notes,
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/allergies-conditions';
    final payload = {
      'item_type': itemType,
      'name': name,
      'severity': severity ?? 'Moderate',
      if (notes != null) 'notes': notes,
    };

    final response = await _sendAuth(
      (h) => _client.post(Uri.parse(url), headers: h, body: jsonEncode(payload)).timeout(_timeout),
    );
    if (response.statusCode == 201) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return SeniorAllergyConditionModel.fromJson(json['data']);
    }
    throw Exception(_extractError(response, 'Failed to add $itemType'));
  }

  /// Delete an allergy or condition
  Future<void> deleteAllergyCondition(String itemId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/allergies-conditions/$itemId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete item'));
    }
  }

  // ===========================================================================
  // HEALTH DOCUMENTS (DELETE, SHARING, DOWNLOAD)
  // ===========================================================================

  /// Delete a medical document or prescription
  Future<void> deleteDocument(String documentId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/documents/$documentId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete medical document'));
    }
  }

  /// Toggle family access permissions for a medical document
  Future<bool> toggleDocumentFamilySharing(
    String documentId,
    bool isShared, {
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/documents/$documentId/sharing';
    final response = await _sendAuth(
      (h) => _client
          .patch(Uri.parse(url), headers: h, body: jsonEncode({'is_family_shared': isShared}))
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data['is_family_shared'] ?? isShared;
    }
    throw Exception(_extractError(response, 'Failed to update family sharing permission'));
  }

  /// Get direct download or viewing URL for a document (authenticated with token)
  String getDocumentDownloadUrl(String documentId, {String seniorId = 'me'}) {
    final t = token ?? '';
    return '$baseUrl/healthcare/seniors/$seniorId/documents/$documentId/download?token=$t';
  }

  // ===========================================================================
  // MEDICINE REMINDERS (MODULE 2)
  // ===========================================================================

  /// Fetch all active senior medicines with real-time schedule & adherence status
  Future<List<MedicineModel>> fetchMedicines({String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/medicines';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['medicines'] as List? ?? [];
      return list.map((item) => MedicineModel.fromJson(item)).toList();
    }
    throw Exception(_extractError(response, 'Failed to fetch medicines'));
  }

  /// Add a new medicine with schedule
  Future<MedicineModel> addMedicine({
    required String name,
    required String dosageStrength,
    required String form,
    required String scheduleTime,
    required String mealRelation,
    required String colorCode,
    required int totalQuantity,
    required int remainingQuantity,
    String? instructions,
    String? startDate,
    String? endDate,
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/medicines';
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

    final response = await _sendAuth(
      (h) => _client.post(Uri.parse(url), headers: h, body: jsonEncode(payload)).timeout(_timeout),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final data = decoded is Map<String, dynamic> ? decoded['data'] : null;
      if (data is Map<String, dynamic> && data['schedules'] != null) {
        return MedicineModel.fromJson(data);
      }
      final meds = await fetchMedicines(seniorId: seniorId);
      if (meds.isNotEmpty) {
        return meds.lastWhere(
          (m) => m.name.toLowerCase() == name.toLowerCase(),
          orElse: () => meds.last,
        );
      }
      if (data is Map<String, dynamic>) {
        return MedicineModel.fromJson(data);
      }
    }
    throw Exception(_extractError(response, 'Failed to add medicine'));
  }

  /// Update an existing medicine
  Future<void> updateMedicine(
    String medicineId,
    Map<String, dynamic> data, {
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/medicines/$medicineId';
    final response = await _sendAuth(
      (h) => _client.put(Uri.parse(url), headers: h, body: jsonEncode(data)).timeout(_timeout),
    );
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to update medicine'));
    }
  }

  /// Delete a medicine
  Future<void> deleteMedicine(String medicineId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/medicines/$medicineId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete medicine'));
    }
  }

  /// Record "Taken" for a medicine bottle
  Future<Map<String, dynamic>> takeMedicine(
    String medicineId, {
    String? scheduleId,
    String? notes,
  }) async {
    final url = '$baseUrl/healthcare/medicines/$medicineId/take';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              if (scheduleId != null) 'schedule_id': scheduleId,
              'notes': notes ?? 'Taken via Senior Care app',
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to record taken status'));
  }

  /// Record "Skipped" for a medicine dose
  Future<Map<String, dynamic>> skipMedicine(
    String medicineId, {
    String? scheduleId,
    String? reason,
    String? notes,
  }) async {
    final url = '$baseUrl/healthcare/medicines/$medicineId/skip';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              if (scheduleId != null) 'schedule_id': scheduleId,
              if (reason != null) 'reason': reason,
              if (notes != null) 'notes': notes,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to record skipped status'));
  }

  /// Fetch medicine adherence history
  Future<List<Map<String, dynamic>>> fetchMedicineHistory({String seniorId = 'me'}) async {
    final url = '$baseUrl/healthcare/seniors/$seniorId/medicines/history';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['history'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception(_extractError(response, 'Failed to fetch medicine history'));
  }

  // ===========================================================================
  // EMERGENCY SOS (MODULE 3)
  // ===========================================================================

  /// Fetch all emergency contacts configured for the senior
  Future<List<SOSContactModel>> fetchEmergencyContacts({String seniorId = 'me'}) async {
    final url = '$baseUrl/emergency/contacts?senior_id=$seniorId';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['contacts'] as List? ?? [];
      return list.map((item) => SOSContactModel.fromJson(item)).toList();
    }
    throw Exception(_extractError(response, 'Failed to fetch emergency contacts'));
  }

  /// Add a new emergency contact
  Future<SOSContactModel> addEmergencyContact({
    required String name,
    required String phone,
    required String relationship,
    int priority = 1,
  }) async {
    final url = '$baseUrl/emergency/contacts';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'name': name,
              'phone': phone,
              'relationship': relationship,
              'priority': priority,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 201) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return SOSContactModel.fromJson(json['contact']);
    }
    throw Exception(_extractError(response, 'Failed to add emergency contact'));
  }

  /// Update an existing emergency contact
  Future<SOSContactModel> updateEmergencyContact({
    required String contactId,
    String? name,
    String? phone,
    String? relationship,
    int? priority,
  }) async {
    final url = '$baseUrl/emergency/contacts/$contactId';
    final payload = <String, dynamic>{};
    if (name != null) payload['name'] = name;
    if (phone != null) payload['phone'] = phone;
    if (relationship != null) payload['relationship'] = relationship;
    if (priority != null) payload['priority'] = priority;

    final response = await _sendAuth(
      (h) => _client.put(Uri.parse(url), headers: h, body: jsonEncode(payload)).timeout(_timeout),
    );
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      return SOSContactModel.fromJson(json['contact']);
    }
    throw Exception(_extractError(response, 'Failed to update emergency contact'));
  }

  /// Delete an emergency contact
  Future<void> deleteEmergencyContact(String contactId) async {
    final url = '$baseUrl/emergency/contacts/$contactId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete emergency contact'));
    }
  }

  /// Trigger emergency SOS broadcast with GPS coordinates
  Future<Map<String, dynamic>> triggerSOS({
    required double latitude,
    required double longitude,
    String? approximateAddress,
  }) async {
    final url = '$baseUrl/emergency/sos';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              'approximate_address': approximateAddress ?? 'Current Senior Location',
              'trigger_source': 'in_app_button',
              'battery_level_percent': 90,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 201) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to trigger emergency SOS'));
  }

  /// Fetch past SOS history
  Future<List<Map<String, dynamic>>> fetchSOSHistory({String seniorId = 'me'}) async {
    final url = '$baseUrl/emergency/sos/history?senior_id=$seniorId';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['events'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception(_extractError(response, 'Failed to fetch SOS history'));
  }

  /// Resolve an active emergency SOS event
  Future<void> resolveSOS(String eventId, String status, {String? notes}) async {
    final url = '$baseUrl/emergency/sos/$eventId/resolve';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'resolution_status': status,
              if (notes != null) 'notes': notes,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to resolve SOS incident'));
    }
  }

  // ===========================================================================
  // FAMILY DASHBOARD & UPDATES (MODULE 4)
  // ===========================================================================

  /// Fetch all-in-one Family Portal Overview (Senior status, active SOS, medicine adherence)
  Future<Map<String, dynamic>> fetchFamilyOverview({String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/overview';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to fetch family overview'));
  }

  /// Fetch family memory photos
  Future<List<Map<String, dynamic>>> fetchFamilyPhotos({String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/photos';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['photos'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception(_extractError(response, 'Failed to fetch family photos'));
  }

  /// Upload/share a new family photo
  Future<Map<String, dynamic>> uploadFamilyPhoto({
    required String title,
    required String imageUrl,
    String? caption,
    String seniorId = 'me',
  }) async {
    final url = '$baseUrl/family/seniors/$seniorId/photos';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'title': title,
              'image_url': imageUrl,
              if (caption != null) 'caption': caption,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 201) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to share family photo'));
  }

  /// Delete family photo
  Future<void> deleteFamilyPhoto(String photoId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/photos/$photoId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete photo'));
    }
  }

  /// Fetch family care notes
  Future<List<Map<String, dynamic>>> fetchFamilyNotes({String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/notes';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['notes'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception(_extractError(response, 'Failed to fetch family notes'));
  }

  /// Add a family care note or planned visit
  Future<Map<String, dynamic>> addFamilyNote({
    required String content,
    String authorName = 'Family Member',
    String authorRole = 'Family',
    String colorCode = '#FEF3C7',
    bool isPinned = false,
    String seniorId = 'me',
    bool notifyFamily = false,
    String? eventType,
    String? visitDate,
    String? startTime,
    String? endTime,
  }) async {
    final url = '$baseUrl/family/seniors/$seniorId/notes';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'content': content,
              'author_name': authorName,
              'author_role': authorRole,
              'color_code': colorCode,
              'is_pinned': isPinned,
              if (notifyFamily) 'notify_family': true,
              if (eventType != null && eventType.isNotEmpty) 'event_type': eventType,
              if (visitDate != null && visitDate.isNotEmpty) 'visit_date': visitDate,
              if (startTime != null && startTime.isNotEmpty) 'start_time': startTime,
              if (endTime != null && endTime.isNotEmpty) 'end_time': endTime,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 201) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to post care note'));
  }

  /// Delete family care note
  Future<void> deleteFamilyNote(String noteId, {String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/notes/$noteId';
    final response = await _sendAuth((h) => _client.delete(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to delete care note'));
    }
  }

  /// Retrieve Senior Pairing Code
  Future<String> fetchPairingCode() async {
    final url = '$baseUrl/family/pairing-code';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final code = json['pairing_code']?.toString();
      if (code != null && code.isNotEmpty) return code;
    }
    throw Exception(_extractError(response, 'Failed to fetch pairing code'));
  }

  /// Enter pairing code from Family app to link with senior
  Future<Map<String, dynamic>> pairWithSeniorCode(
    String pairingCode, {
    String relationship = 'Daughter',
  }) async {
    final url = '$baseUrl/family/pair-code';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({
              'pairing_code': pairingCode,
              'relationship': relationship,
            }),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to link with senior'));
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
    Future<http.Response> sendMultipart() async {
      final uri = Uri.parse('$baseUrl/family/seniors/$seniorId/photos/upload');
      final request = http.MultipartRequest('POST', uri);
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.fields['title'] = title;
      if (caption != null) request.fields['caption'] = caption;
      if (takenAt != null) request.fields['taken_at'] = takenAt;
      request.files.add(
        http.MultipartFile.fromBytes('file', fileBytes, filename: filename),
      );
      final streamed = await request.send().timeout(_timeout);
      return http.Response.fromStream(streamed);
    }

    var response = await sendMultipart();
    if (response.statusCode == 401) {
      final ok = await _authService.refreshAccessToken();
      if (ok) {
        response = await sendMultipart();
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to upload photo'));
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
    final queryParams = <String>['page=$page', 'limit=$limit'];
    if (eventType != null && eventType.isNotEmpty) queryParams.add('event_type=$eventType');
    if (startDate != null && startDate.isNotEmpty) queryParams.add('start_date=$startDate');
    if (endDate != null && endDate.isNotEmpty) queryParams.add('end_date=$endDate');

    final url = '$baseUrl/activity/seniors/$seniorId?${queryParams.join('&')}';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to fetch activity feed'));
  }

  /// Register mobile device token for FCM push alerts
  Future<Map<String, dynamic>> registerDeviceToken({
    required String fcmToken,
    String deviceType = 'android',
  }) async {
    final url = '$baseUrl/notifications/register-device';
    final response = await _sendAuth(
      (h) => _client
          .post(
            Uri.parse(url),
            headers: h,
            body: jsonEncode({'fcm_token': fcmToken, 'device_type': deviceType}),
          )
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to register device token'));
  }

  /// Unregister device token on logout
  Future<Map<String, dynamic>> unregisterDeviceToken({required String fcmToken}) async {
    final url = '$baseUrl/notifications/unregister-device';
    final response = await _sendAuth(
      (h) => _client
          .post(Uri.parse(url), headers: h, body: jsonEncode({'fcm_token': fcmToken}))
          .timeout(_timeout),
    );
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to unregister device token'));
  }

  /// List registered devices for current user
  Future<List<Map<String, dynamic>>> listRegisteredDevices() async {
    final url = '$baseUrl/notifications/devices';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final list = json['devices'] as List? ?? [];
      return List<Map<String, dynamic>>.from(list);
    }
    throw Exception(_extractError(response, 'Failed to list registered devices'));
  }

  /// Resolve authenticated photo stream URL when photo uses protected storage path
  String getAuthenticatedPhotoUrl(Map<String, dynamic> photo, {String seniorId = 'me'}) {
    final photoId = photo['id']?.toString() ?? '';
    final filePath = photo['file_path']?.toString() ?? '';
    final imageUrl = photo['image_url']?.toString() ?? '';
    if (filePath.isNotEmpty && photoId.isNotEmpty && (token != null && token!.isNotEmpty)) {
      return '$baseUrl/family/seniors/$seniorId/photos/$photoId/file?token=$token';
    }
    if (imageUrl.startsWith('/uploads/') && photoId.isNotEmpty && (token != null && token!.isNotEmpty)) {
      return '$baseUrl/family/seniors/$seniorId/photos/$photoId/file?token=$token';
    }
    return imageUrl;
  }

  /// Fetch persisted notifications inbox (GET /api/v1/notifications)
  Future<Map<String, dynamic>> fetchNotifications({bool unreadOnly = false, int page = 1}) async {
    final url = '$baseUrl/notifications?unread_only=$unreadOnly&page=$page&limit=25';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    }
    throw Exception(_extractError(response, 'Failed to load notifications'));
  }

  /// Mark a single notification as read (PATCH /api/v1/notifications/{id}/read)
  Future<void> markNotificationRead(String notificationId) async {
    final url = '$baseUrl/notifications/$notificationId/read';
    final response = await _sendAuth((h) => _client.patch(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to mark notification read'));
    }
  }

  /// Mark all notifications as read (POST /api/v1/notifications/read-all)
  Future<void> markAllNotificationsRead() async {
    final url = '$baseUrl/notifications/read-all';
    final response = await _sendAuth((h) => _client.post(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode != 200) {
      throw Exception(_extractError(response, 'Failed to mark notifications read'));
    }
  }

  /// Fetch senior profile including step count data
  Future<SeniorProfileModel> getSeniorProfile({String seniorId = 'me'}) async {
    final url = '$baseUrl/family/seniors/$seniorId/profile';
    final response = await _sendAuth((h) => _client.get(Uri.parse(url), headers: h).timeout(_timeout));
    if (response.statusCode == 200) {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      final data = json['data'] as Map<String, dynamic>? ?? json;
      return SeniorProfileModel(
        id: data['id']?.toString() ?? seniorId,
        name: data['name']?.toString() ?? 'Unknown',
        honorific: data['honorific']?.toString() ?? '',
        age: data['age'] is int ? data['age'] : int.tryParse(data['age']?.toString() ?? '0') ?? 0,
        bloodGroup: data['blood_group']?.toString() ?? data['bloodGroup']?.toString() ?? '--',
        photoAsset: data['photo_asset']?.toString() ?? data['photoAsset']?.toString() ?? 'assets/images/dadaji_profile.png',
        currentMood: data['current_mood']?.toString() ?? data['currentMood']?.toString() ?? 'Good',
        dailyWellbeingStatus: data['daily_wellbeing_status']?.toString() ?? data['dailyWellbeingStatus']?.toString() ?? '',
        bloodPressure: data['blood_pressure']?.toString() ?? data['bloodPressure']?.toString() ?? '--',
        bloodSugar: data['blood_sugar']?.toString() ?? data['bloodSugar']?.toString() ?? '--',
        heartRate: data['heart_rate']?.toString() ?? data['heartRate']?.toString() ?? '--',
        oxygenLevel: data['oxygen_level']?.toString() ?? data['oxygenLevel']?.toString() ?? '--',
        temperature: data['temperature']?.toString() ?? '--',
        vitalsRecordedAt: data['vitals_recorded_at']?.toString() ?? data['vitalsRecordedAt']?.toString() ?? '',
        medicinesTakenToday: data['medicines_taken_today'] is int ? data['medicines_taken_today'] : int.tryParse(data['medicines_taken_today']?.toString() ?? '0') ?? 0,
        totalMedicinesToday: data['total_medicines_today'] is int ? data['total_medicines_today'] : int.tryParse(data['total_medicines_today']?.toString() ?? '0') ?? 0,
        missedMedicinesToday: data['missed_medicines_today'] is int ? data['missed_medicines_today'] : int.tryParse(data['missed_medicines_today']?.toString() ?? '0') ?? 0,
        nextAppointment: data['next_appointment']?.toString() ?? data['nextAppointment']?.toString() ?? 'None scheduled',
        currentSteps: data['current_steps'] is int ? data['current_steps'] : int.tryParse(data['current_steps']?.toString() ?? data['currentSteps']?.toString() ?? '0') ?? 0,
        dailyStepsGoal: data['daily_steps_goal'] is int ? data['daily_steps_goal'] : int.tryParse(data['daily_steps_goal']?.toString() ?? data['dailyStepsGoal']?.toString() ?? '10000') ?? 10000,
        nextCaregiverShift: data['next_caregiver_shift']?.toString() ?? data['nextCaregiverShift']?.toString() ?? 'None scheduled',
        assignedCaregiverName: data['assigned_caregiver_name']?.toString() ?? data['assignedCaregiverName']?.toString() ?? 'Not assigned',
        assignedCaregiverPhone: data['assigned_caregiver_phone']?.toString() ?? data['assignedCaregiverPhone']?.toString() ?? '--',
        phoneNumber: data['phone_number']?.toString() ?? data['phoneNumber']?.toString() ?? '',
        recentActivities: (data['recent_activities'] as List?)?.map((e) => e.toString()).toList() ?? (data['recentActivities'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        hasSharedHealthConsent: data['has_shared_health_consent'] == true || data['hasSharedHealthConsent'] == true,
      );
    }
    throw Exception(_extractError(response, 'Failed to fetch senior profile'));
  }
}
