enum RelationshipType {
  son,
  daughter,
  spouse,
  grandchild,
  sibling,
  other,
}

class FamilyMemberModel {
  final String id;
  final String name;
  final RelationshipType relationship;
  final String customRelationship;
  final String phoneNumber;
  final String email;
  final String? avatarUrl;
  final bool isPrimaryEmergencyContact;
  final String connectionStatus; // e.g. "Active now", "Visited today", "Checked in 1 hr ago"
  final DateTime? lastContacted;

  const FamilyMemberModel({
    required this.id,
    required this.name,
    required this.relationship,
    this.customRelationship = '',
    required this.phoneNumber,
    this.email = '',
    this.avatarUrl,
    this.isPrimaryEmergencyContact = false,
    this.connectionStatus = 'Active now',
    this.lastContacted,
  });

  String get relationshipDisplay {
    switch (relationship) {
      case RelationshipType.son:
        return 'Son';
      case RelationshipType.daughter:
        return 'Daughter';
      case RelationshipType.spouse:
        return 'Spouse';
      case RelationshipType.grandchild:
        return 'Grandchild';
      case RelationshipType.sibling:
        return 'Sibling';
      case RelationshipType.other:
        return customRelationship.isNotEmpty ? customRelationship : 'Family Member';
    }
  }

  FamilyMemberModel copyWith({
    String? id,
    String? name,
    RelationshipType? relationship,
    String? customRelationship,
    String? phoneNumber,
    String? email,
    String? avatarUrl,
    bool? isPrimaryEmergencyContact,
    String? connectionStatus,
    DateTime? lastContacted,
  }) {
    return FamilyMemberModel(
      id: id ?? this.id,
      name: name ?? this.name,
      relationship: relationship ?? this.relationship,
      customRelationship: customRelationship ?? this.customRelationship,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      email: email ?? this.email,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      isPrimaryEmergencyContact: isPrimaryEmergencyContact ?? this.isPrimaryEmergencyContact,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      lastContacted: lastContacted ?? this.lastContacted,
    );
  }
}

/// Model representing a Senior Citizen profile managed by family members or caregivers
class SeniorProfileModel {
  final String id;
  final String name;
  final String honorific; // e.g. "Dadaji" or "Dadi"
  final int age;
  final String bloodGroup;
  final String photoAsset;
  final String currentMood; // e.g. "Energetic & Peaceful"
  final String dailyWellbeingStatus; // e.g. "Morning Walk & Breakfast Completed"
  final String bloodPressure; // e.g. "120/80 mmHg"
  final String bloodSugar; // e.g. "110 mg/dL"
  final String heartRate; // e.g. "72 bpm"
  final String oxygenLevel; // e.g. "98%"
  final int medicinesTakenToday;
  final int totalMedicinesToday;
  final int missedMedicinesToday;
  final String nextAppointment;
  final int currentSteps;
  final int dailyStepsGoal;
  final String nextCaregiverShift;
  final String assignedCaregiverName;
  final String assignedCaregiverPhone;
  final String phoneNumber;
  final String temperature;
  final String vitalsRecordedAt;
  final List<String> recentActivities;
  final bool hasSharedHealthConsent;

  const SeniorProfileModel({
    required this.id,
    required this.name,
    this.honorific = '',
    required this.age,
    required this.bloodGroup,
    required this.photoAsset,
    required this.currentMood,
    required this.dailyWellbeingStatus,
    required this.bloodPressure,
    required this.bloodSugar,
    required this.heartRate,
    required this.oxygenLevel,
    this.temperature = '--',
    this.vitalsRecordedAt = '',
    required this.medicinesTakenToday,
    required this.totalMedicinesToday,
    this.missedMedicinesToday = 0,
    required this.nextAppointment,
    this.currentSteps = 0,
    this.dailyStepsGoal = 10000,
    this.nextCaregiverShift = 'None scheduled',
    required this.assignedCaregiverName,
    required this.assignedCaregiverPhone,
    this.phoneNumber = '',
    this.recentActivities = const [],
    this.hasSharedHealthConsent = true,
  });

  factory SeniorProfileModel.empty({
    String id = '',
    String name = 'No Linked Senior Yet',
    String phoneNumber = '',
  }) {
    return SeniorProfileModel(
      id: id,
      name: name,
      age: 0,
      bloodGroup: '--',
      photoAsset: 'assets/images/dadaji_profile.png',
      currentMood: 'Awaiting Live Sync',
      dailyWellbeingStatus: 'Pull to refresh live health status',
      bloodPressure: '--',
      bloodSugar: '--',
      heartRate: '--',
      oxygenLevel: '--',
      temperature: '--',
      vitalsRecordedAt: '',
      medicinesTakenToday: 0,
      totalMedicinesToday: 0,
      missedMedicinesToday: 0,
      nextAppointment: 'None scheduled',
      currentSteps: 0,
      dailyStepsGoal: 10000,
      nextCaregiverShift: 'None scheduled',
      assignedCaregiverName: 'Not assigned',
      assignedCaregiverPhone: '--',
      phoneNumber: phoneNumber,
      recentActivities: const [],
      hasSharedHealthConsent: true,
    );
  }

  SeniorProfileModel copyWith({
    String? id,
    String? name,
    String? honorific,
    int? age,
    String? bloodGroup,
    String? photoAsset,
    String? currentMood,
    String? dailyWellbeingStatus,
    String? bloodPressure,
    String? bloodSugar,
    String? heartRate,
    String? oxygenLevel,
    String? temperature,
    String? vitalsRecordedAt,
    int? medicinesTakenToday,
    int? totalMedicinesToday,
    int? missedMedicinesToday,
    String? nextAppointment,
    int? currentSteps,
    int? dailyStepsGoal,
    String? nextCaregiverShift,
    String? assignedCaregiverName,
    String? assignedCaregiverPhone,
    String? phoneNumber,
    List<String>? recentActivities,
    bool? hasSharedHealthConsent,
  }) {
    return SeniorProfileModel(
      id: id ?? this.id,
      name: name ?? this.name,
      honorific: honorific ?? this.honorific,
      age: age ?? this.age,
      bloodGroup: bloodGroup ?? this.bloodGroup,
      photoAsset: photoAsset ?? this.photoAsset,
      currentMood: currentMood ?? this.currentMood,
      dailyWellbeingStatus: dailyWellbeingStatus ?? this.dailyWellbeingStatus,
      bloodPressure: bloodPressure ?? this.bloodPressure,
      bloodSugar: bloodSugar ?? this.bloodSugar,
      heartRate: heartRate ?? this.heartRate,
      oxygenLevel: oxygenLevel ?? this.oxygenLevel,
      temperature: temperature ?? this.temperature,
      vitalsRecordedAt: vitalsRecordedAt ?? this.vitalsRecordedAt,
      medicinesTakenToday: medicinesTakenToday ?? this.medicinesTakenToday,
      totalMedicinesToday: totalMedicinesToday ?? this.totalMedicinesToday,
      missedMedicinesToday: missedMedicinesToday ?? this.missedMedicinesToday,
      nextAppointment: nextAppointment ?? this.nextAppointment,
      currentSteps: currentSteps ?? this.currentSteps,
      dailyStepsGoal: dailyStepsGoal ?? this.dailyStepsGoal,
      nextCaregiverShift: nextCaregiverShift ?? this.nextCaregiverShift,
      assignedCaregiverName: assignedCaregiverName ?? this.assignedCaregiverName,
      assignedCaregiverPhone: assignedCaregiverPhone ?? this.assignedCaregiverPhone,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      recentActivities: recentActivities ?? this.recentActivities,
      hasSharedHealthConsent: hasSharedHealthConsent ?? this.hasSharedHealthConsent,
    );
  }
}

