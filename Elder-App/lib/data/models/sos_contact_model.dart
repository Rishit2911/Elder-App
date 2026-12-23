import 'package:flutter/material.dart';

enum EmergencyType {
  ambulance,
  police,
  family,
  doctor,
  hospital,
}

class SOSContactModel {
  final String id;
  final String name;
  final String role;
  final String phoneNumber;
  final EmergencyType type;
  final bool isPrimary;
  final IconData icon;

  const SOSContactModel({
    required this.id,
    required this.name,
    required this.role,
    required this.phoneNumber,
    required this.type,
    this.isPrimary = false,
    required this.icon,
  });

  factory SOSContactModel.fromJson(Map<String, dynamic> json) {
    final rel = (json['relationship']?.toString() ?? 'Family').toLowerCase();
    EmergencyType t = EmergencyType.family;
    IconData ic = Icons.favorite_rounded;
    if (rel.contains('doctor') || rel.contains('dr')) {
      t = EmergencyType.doctor;
      ic = Icons.medical_services_rounded;
    } else if (rel.contains('ambulance') || (json['phone']?.toString() == '108')) {
      t = EmergencyType.ambulance;
      ic = Icons.local_hospital_rounded;
    } else if (rel.contains('police') || (json['phone']?.toString() == '100')) {
      t = EmergencyType.police;
      ic = Icons.local_police_rounded;
    }
    return SOSContactModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Contact',
      role: json['relationship']?.toString() ?? 'Family Contact',
      phoneNumber: json['phone']?.toString() ?? '',
      type: t,
      isPrimary: (json['priority'] as num?)?.toInt() == 1,
      icon: ic,
    );
  }
}

class HospitalModel {
  final String id;
  final String name;
  final String address;
  final String distance;
  final String emergencyPhone;
  final double? latitude;
  final double? longitude;
  final String? sourceProvider;
  final bool? emergencyVerified;
  final bool hasIcu;
  final bool is24x7;
  final double rating;

  const HospitalModel({
    required this.id,
    required this.name,
    required this.address,
    required this.distance,
    required this.emergencyPhone,
    this.latitude,
    this.longitude,
    this.sourceProvider,
    this.emergencyVerified,
    this.hasIcu = true,
    this.is24x7 = true,
    this.rating = 4.8,
  });
}

class DoctorModel {
  final String id;
  final String name;
  final String specialty;
  final String hospital;
  final String experience;
  final String consultationFee;
  final String availableTime;
  final double rating;
  final String phone;
  final double? latitude;
  final double? longitude;
  final double? distanceKm;
  final String? sourceProvider;
  final bool canBookInApp;
  final bool isPlatformVerified;

  const DoctorModel({
    required this.id,
    required this.name,
    required this.specialty,
    required this.hospital,
    required this.experience,
    required this.consultationFee,
    required this.availableTime,
    required this.rating,
    required this.phone,
    this.latitude,
    this.longitude,
    this.distanceKm,
    this.sourceProvider,
    this.canBookInApp = true,
    this.isPlatformVerified = true,
  });
}

