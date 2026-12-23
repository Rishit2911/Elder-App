import 'package:flutter/material.dart';

enum DoseTiming {
  morning,
  afternoon,
  evening,
  night,
}

class MedicineModel {
  final String id;
  final String name;
  final String genericName;
  final String dosage;
  final int remainingQuantity;
  final int totalCapacity;
  final DoseTiming primaryTiming;
  final String scheduleTime;
  final String instructions; // e.g. "Take after breakfast with water"
  final Color pillColor;
  final Color liquidTint;
  final bool isTakenToday;
  final bool isSkippedToday;
  final DateTime? lastTakenAt;
  final bool needsRefill;
  final List<String> history;

  const MedicineModel({
    required this.id,
    required this.name,
    required this.genericName,
    required this.dosage,
    required this.remainingQuantity,
    this.totalCapacity = 30,
    required this.primaryTiming,
    required this.scheduleTime,
    required this.instructions,
    required this.pillColor,
    required this.liquidTint,
    this.isTakenToday = false,
    this.isSkippedToday = false,
    this.lastTakenAt,
    this.needsRefill = false,
    this.history = const [],
  });

  MedicineModel copyWith({
    String? id,
    String? name,
    String? genericName,
    String? dosage,
    int? remainingQuantity,
    int? totalCapacity,
    DoseTiming? primaryTiming,
    String? scheduleTime,
    String? instructions,
    Color? pillColor,
    Color? liquidTint,
    bool? isTakenToday,
    DateTime? lastTakenAt,
    bool? needsRefill,
    List<String>? history,
  }) {
    return MedicineModel(
      id: id ?? this.id,
      name: name ?? this.name,
      genericName: genericName ?? this.genericName,
      dosage: dosage ?? this.dosage,
      remainingQuantity: remainingQuantity ?? this.remainingQuantity,
      totalCapacity: totalCapacity ?? this.totalCapacity,
      primaryTiming: primaryTiming ?? this.primaryTiming,
      scheduleTime: scheduleTime ?? this.scheduleTime,
      instructions: instructions ?? this.instructions,
      pillColor: pillColor ?? this.pillColor,
      liquidTint: liquidTint ?? this.liquidTint,
      isTakenToday: isTakenToday ?? this.isTakenToday,
      lastTakenAt: lastTakenAt ?? this.lastTakenAt,
      needsRefill: needsRefill ?? this.needsRefill,
      history: history ?? this.history,
    );
  }

  String get timingLabel {
    switch (primaryTiming) {
      case DoseTiming.morning:
        return 'Morning';
      case DoseTiming.afternoon:
        return 'Afternoon';
      case DoseTiming.evening:
        return 'Evening';
      case DoseTiming.night:
        return 'Night';
    }
  }

  IconData get timingIcon {
    switch (primaryTiming) {
      case DoseTiming.morning:
        return Icons.wb_sunny_rounded;
      case DoseTiming.afternoon:
        return Icons.wb_twilight_rounded;
      case DoseTiming.evening:
        return Icons.nights_stay_rounded;
      case DoseTiming.night:
        return Icons.bedtime_rounded;
    }
  }

  factory MedicineModel.fromJson(Map<String, dynamic> json) {
    final rem = (json['remaining_quantity'] as num?)?.toInt() ?? 30;
    final tot = (json['total_quantity'] as num?)?.toInt() ?? (json['totalCapacity'] as num?)?.toInt() ?? 30;

    String schedTime = '08:00 AM';
    DoseTiming timing = DoseTiming.morning;

    final schedules = json['schedules'] as List?;
    if (schedules != null && schedules.isNotEmpty) {
      final firstTimeStr = schedules[0]['time']?.toString() ?? '08:00:00';
      final parts = firstTimeStr.split(':');
      if (parts.isNotEmpty) {
        final hour = int.tryParse(parts[0]) ?? 8;
        final minute = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
        final period = hour >= 12 ? 'PM' : 'AM';
        final displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
        schedTime = '${displayHour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')} $period';

        if (hour < 12) {
          timing = DoseTiming.morning;
        } else if (hour < 17) {
          timing = DoseTiming.afternoon;
        } else if (hour < 21) {
          timing = DoseTiming.evening;
        } else {
          timing = DoseTiming.night;
        }
      }
    }

    Color parseColor(String? hexString, Color defaultColor) {
      if (hexString == null || hexString.isEmpty) return defaultColor;
      try {
        final buffer = StringBuffer();
        if (hexString.length == 6 || hexString.length == 7) buffer.write('ff');
        buffer.write(hexString.replaceFirst('#', ''));
        return Color(int.parse(buffer.toString(), radix: 16));
      } catch (_) {
        return defaultColor;
      }
    }

    final pColor = parseColor(json['color_code']?.toString(), const Color(0xFF2563EB));
    final lTint = pColor.withValues(alpha: 0.25);

    return MedicineModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Medicine',
      genericName: json['generic_name']?.toString() ?? json['name']?.toString() ?? '',
      dosage: json['dosage_strength']?.toString() ?? json['dosage']?.toString() ?? '1 dose',
      remainingQuantity: rem,
      totalCapacity: tot,
      primaryTiming: timing,
      scheduleTime: schedTime,
      instructions: json['instructions']?.toString() ?? 'Take as prescribed',
      pillColor: pColor,
      liquidTint: lTint,
      isTakenToday: json['is_taken_today'] == true,
      isSkippedToday: json['is_skipped_today'] == true,
      needsRefill: (json['needs_refill'] == true) || (rem <= 8),
      history: json['history'] is List
          ? List<String>.from((json['history'] as List).map((e) => e.toString()))
          : const [],
    );
  }
}

