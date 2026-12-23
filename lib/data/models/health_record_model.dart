import 'package:flutter/material.dart';

class HealthMetric {
  final String label;
  final String value;
  final String unit;
  final String status; // Normal, Optimal, Attention
  final Color statusColor;
  final IconData icon;
  final List<double> weeklyTrend;

  const HealthMetric({
    required this.label,
    required this.value,
    required this.unit,
    required this.status,
    required this.statusColor,
    required this.icon,
    required this.weeklyTrend,
  });
}

class HealthRecordModel {
  final String seniorId;
  final String lastUpdated;
  final HealthMetric bloodPressure;
  final HealthMetric bloodSugar;
  final HealthMetric heartRate;
  final HealthMetric oxygenLevel;
  final HealthMetric weight;
  final String aiSummary;

  const HealthRecordModel({
    required this.seniorId,
    required this.lastUpdated,
    required this.bloodPressure,
    required this.bloodSugar,
    required this.heartRate,
    required this.oxygenLevel,
    required this.weight,
    required this.aiSummary,
  });
}

class HealthDocumentModel {
  final String id;
  final String title;
  final String recordType;
  final String documentDate;
  final String? doctorOrHospital;
  final String? diagnosis;
  final List<String> keyPoints;
  final String filePath;
  final String fileMimeType;
  final bool isFamilyShared;
  final String createdAt;

  String get suggestedFilename {
    final cleanTitle = title
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = cleanTitle.isNotEmpty ? cleanTitle : 'medical_document';
    final mime = fileMimeType.toLowerCase();
    final pathLower = filePath.toLowerCase();
    if (mime.contains('png') || pathLower.endsWith('.png')) return '$base.png';
    if (mime.contains('webp') || pathLower.endsWith('.webp')) return '$base.webp';
    if (mime.contains('jpeg') || mime.contains('jpg') || pathLower.endsWith('.jpg') || pathLower.endsWith('.jpeg')) {
      return '$base.jpg';
    }
    if (mime.contains('text/plain') || pathLower.endsWith('.txt')) return '$base.txt';
    return '$base.pdf';
  }

  HealthDocumentModel({
    required this.id,
    required this.title,
    required this.recordType,
    required this.documentDate,
    this.doctorOrHospital,
    this.diagnosis,
    required this.keyPoints,
    required this.filePath,
    required this.fileMimeType,
    this.isFamilyShared = true,
    required this.createdAt,
  });

  HealthDocumentModel copyWith({
    String? id,
    String? title,
    String? recordType,
    String? documentDate,
    String? doctorOrHospital,
    String? diagnosis,
    List<String>? keyPoints,
    String? filePath,
    String? fileMimeType,
    bool? isFamilyShared,
    String? createdAt,
  }) {
    return HealthDocumentModel(
      id: id ?? this.id,
      title: title ?? this.title,
      recordType: recordType ?? this.recordType,
      documentDate: documentDate ?? this.documentDate,
      doctorOrHospital: doctorOrHospital ?? this.doctorOrHospital,
      diagnosis: diagnosis ?? this.diagnosis,
      keyPoints: keyPoints ?? this.keyPoints,
      filePath: filePath ?? this.filePath,
      fileMimeType: fileMimeType ?? this.fileMimeType,
      isFamilyShared: isFamilyShared ?? this.isFamilyShared,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory HealthDocumentModel.fromJson(Map<String, dynamic> json) {
    return HealthDocumentModel(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Medical Record',
      recordType: json['record_type']?.toString() ?? 'prescription',
      documentDate: json['document_date']?.toString() ?? '',
      doctorOrHospital: json['doctor_or_hospital']?.toString(),
      diagnosis: json['diagnosis']?.toString(),
      keyPoints: json['key_points'] is List
          ? List<String>.from((json['key_points'] as List).map((e) => e.toString()))
          : [json['key_points']?.toString() ?? ''],
      filePath: json['file_path']?.toString() ?? '',
      fileMimeType: json['file_mime_type']?.toString() ?? '',
      isFamilyShared: json['is_family_shared'] ?? true,
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}

class SeniorAllergyConditionModel {
  final String id;
  final String itemType; // 'allergy' or 'condition'
  final String name;
  final String severity;
  final String? notes;

  SeniorAllergyConditionModel({
    required this.id,
    required this.itemType,
    required this.name,
    required this.severity,
    this.notes,
  });

  factory SeniorAllergyConditionModel.fromJson(Map<String, dynamic> json) {
    return SeniorAllergyConditionModel(
      id: json['id']?.toString() ?? '',
      itemType: json['item_type']?.toString() ?? 'allergy',
      name: json['name']?.toString() ?? '',
      severity: json['severity']?.toString() ?? 'Recorded',
      notes: json['notes']?.toString(),
    );
  }
}


