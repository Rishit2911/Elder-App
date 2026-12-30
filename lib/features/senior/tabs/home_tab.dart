import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/medicine_model.dart';
import '../../../data/services/api_service.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../data/services/health_api_service.dart';
import '../../../data/services/step_tracking_service.dart';
import '../medicines/medicines_screen.dart';
import '../medicines/widgets/transparent_bottle_widget.dart';
import '../doctor/doctor_consultation_screen.dart';
import '../caregiver_booking/book_caregiver_screen.dart';
import '../hospitals/nearby_hospitals_screen.dart';
import '../assistant/ai_assistant_screen.dart';
import '../profile/senior_settings_screen.dart';
import '../health_records/health_records_screen.dart';
import '../walking_history_screen.dart';
import '../../emergency/emergency_sos_screen.dart';
import '../../notifications/notifications_activity_screen.dart';

class HomeTab extends StatefulWidget {
  final ValueChanged<int>? onNavigateTab;

  const HomeTab({
    super.key,
    this.onNavigateTab,
  });

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final AuthApiService _auth = AuthApiService();
  final HealthApiService _healthApi = HealthApiService();
  final ApiService _api = ApiService();
  final StepTrackingService _stepService = StepTrackingService();
  StreamSubscription<int>? _stepSubscription;

  List<MedicineModel> medicines = [];
  int _familyCount = 0;
  int _currentSteps = 0;
  int _dailyGoal = 8000;
  String _bpValue = '--';
  String _bpStatus = 'Not recorded';
  String _sugarValue = '--';
  String _sugarStatus = 'Not recorded';
  String _heartValue = '--';
  String _heartStatus = 'Not recorded';

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
    _initSteps();
  }

  @override
  void dispose() {
    _stepSubscription?.cancel();
    super.dispose();
  }

  Future<void> _initSteps() async {
    _currentSteps = _stepService.getCurrentSteps();
    _dailyGoal = _stepService.dailyGoal;
    _stepSubscription = _stepService.stepCountStream.listen((steps) {
      if (mounted) {
        setState(() {
          _currentSteps = steps;
          _dailyGoal = _stepService.dailyGoal;
        });
      }
    });
    await _stepService.init();
    if (mounted) {
      setState(() {
        _currentSteps = _stepService.getCurrentSteps();
        _dailyGoal = _stepService.dailyGoal;
      });
    }
  }

  Future<void> _loadDashboardData() async {
    if (!_auth.isAuthenticated) return;
    try {
      final medsFuture = _healthApi.fetchMedicines().catchError((_) => <MedicineModel>[]);
      final recFuture = _api.getHealthRecords('me').catchError((_) => <String, dynamic>{});
      final famFuture = _api.getFamilyLinks().catchError((_) => <String, dynamic>{});

      final results = await Future.wait([medsFuture, recFuture, famFuture]);
      if (!mounted) return;

      final loadedMeds = results[0] as List<MedicineModel>;
      final recJson = results[1] as Map<String, dynamic>;
      final famJson = results[2] as Map<String, dynamic>;

      final items = (recJson['items'] ?? recJson['records'] ?? []) as List;
      String nextBp = '--';
      String nextBpStatus = 'Not recorded';
      String nextSugar = '--';
      String nextSugarStatus = 'Not recorded';
      String nextHeart = '--';
      String nextHeartStatus = 'Not recorded';
      if (items.isNotEmpty) {
        final latest = items.first as Map<String, dynamic>;
        final sys = latest['bp_systolic'] ?? latest['vital_bp_systolic'];
        final dia = latest['bp_diastolic'] ?? latest['vital_bp_diastolic'];
        if (sys != null && dia != null) {
          nextBp = '$sys/$dia';
          nextBpStatus = 'Recorded';
        }
        final glucose = latest['blood_glucose'] ?? latest['vital_blood_glucose'];
        if (glucose != null) {
          nextSugar = '$glucose';
          nextSugarStatus = 'Recorded';
        }
        final hr = latest['heart_rate'] ?? latest['vital_heart_rate'];
        if (hr != null) {
          nextHeart = '$hr';
          nextHeartStatus = 'Recorded';
        }
      }

      final famList = (famJson['links'] ?? famJson['relationships'] ?? famJson['data'] ?? []) as List;
      setState(() {
        medicines = loadedMeds;
        _familyCount = famList.length;
        _bpValue = nextBp;
        _bpStatus = nextBpStatus;
        _sugarValue = nextSugar;
        _sugarStatus = nextSugarStatus;
        _heartValue = nextHeart;
        _heartStatus = nextHeartStatus;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1 & 2. Personalized Greeting & Daily Information
          _buildHeader(context),

          const SizedBox(height: 18),

          // 9. Prominent Emergency SOS Banner
          _buildEmergencySOSSection(context),

          const SizedBox(height: 18),

          // 3. My Family Section (Compact Card with Call/Message shortcuts)
          _buildFamilySection(context),

          const SizedBox(height: 18),

          // 4. My Medicines Section (SHOWING THE THREE SEPARATE TRANSPARENT BOTTLES)
          _buildMedicinesSection(context),

          const SizedBox(height: 18),

          // 5. Health Status & Medical Records Section (Prescriptions, PDFs & Allergies)
          _buildHealthStatusSection(context),

          const SizedBox(height: 18),

          // 5b. Health Tracker Section (Clean consistent metrics grid)
          _buildHealthTrackerSection(context),

          const SizedBox(height: 18),

          // 6 & 7. Equal 2-Column Row: Talk to a Doctor & Book a Caregiver
          Row(
            children: [
              Expanded(
                child: _buildServiceCard(
                  context: context,
                  title: 'Doctor Directory',
                  subtitle: 'Clinic hours & direct call',
                  icon: Icons.medical_services_rounded,
                  iconColor: const Color(0xFF2563EB),
                  backgroundColor: AppColors.softLavenderBg,
                  borderColor: const Color(0xFFD6E4FF),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DoctorConsultationScreen()),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildServiceCard(
                  context: context,
                  title: 'Book a Caregiver',
                  subtitle: 'Certified nursing support',
                  icon: Icons.volunteer_activism_rounded,
                  iconColor: const Color(0xFFE65100),
                  backgroundColor: AppColors.warmAmberBg,
                  borderColor: const Color(0xFFFFE0B2),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const BookCaregiverScreen()),
                    );
                  },
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // 8. Nearby Hospitals Card (Equal horizontal alignment)
          _buildFullWidthServiceCard(
            context: context,
            title: 'Nearby Hospitals',
            subtitle: 'Find emergency trauma centers within 5 miles',
            icon: Icons.local_hospital_rounded,
            iconColor: AppColors.primaryBlue,
            backgroundColor: const Color(0xFFE6F0FF),
            borderColor: const Color(0xFFCCE0FF),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NearbyHospitalsScreen()),
              );
            },
          ),

          const SizedBox(height: 18),

          // 10. RAM AI Assistant Section
          _buildAIAssistantSection(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      children: [
        GestureDetector(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SeniorSettingsScreen()),
            );
          },
          child: Container(
            width: 72,
            height: 72,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0xFF90CAF9),
                width: 3.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.navy.withAlpha(20),
                  blurRadius: 8,
                ),
              ],
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/dadaji_profile.png',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.elderly_rounded,
                  size: 44,
                  color: AppColors.primaryBlue,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _auth.currentUser?.fullName.isNotEmpty == true
                    ? 'नमस्ते, ${_auth.currentUser!.fullName}'
                    : 'नमस्ते दादाजी',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.mintGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'SeniorCare Daily Dashboard',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsActivityScreen()),
            );
          },
          tooltip: 'Notifications & Activity',
          icon: const Icon(
            Icons.notifications_none_rounded,
            color: AppColors.primaryBlue,
            size: 28,
          ),
        ),
        IconButton(
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SeniorSettingsScreen()),
            );
          },
          icon: const Icon(
            Icons.settings_suggest_rounded,
            color: AppColors.navy,
            size: 28,
          ),
        ),
      ],
    );
  }

  Widget _buildEmergencySOSSection(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.coralRed,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: AppColors.coralRed.withAlpha(90),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const EmergencySosScreen()),
            );
          },
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: Colors.white,
                  child: Text(
                    'SOS',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: AppColors.coralRed,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'EMERGENCY HELP',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 0.5,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        '1-Tap alert to family, ambulance & doctors',
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.white,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFamilySection(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.backgroundWarm,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFF3E5C7)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () {
            widget.onNavigateTab?.call(3); // Switch to My Family tab
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    'assets/images/family_illustration.png',
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.family_restroom_rounded,
                      size: 50,
                      color: AppColors.primaryBlue,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _familyCount > 0
                            ? 'My Family ($_familyCount Linked)'
                            : 'Family Connections',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: AppColors.navy,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _familyCount > 0
                            ? 'Tap to view linked family & alerts'
                            : 'Tap to invite or pair family members',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: AppColors.primaryBlue,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMedicinesSection(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(10),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.medication_liquid_rounded, color: AppColors.primaryBlue, size: 24),
                  SizedBox(width: 8),
                  Text(
                    'My Medicines',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: AppColors.navy,
                    ),
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const MedicinesScreen()),
                  );
                  _loadDashboardData();
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text('Manage (${medicines.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ],
          ),

          const SizedBox(height: 10),

          if (medicines.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'No medicines added yet. Tap Manage to add prescriptions cleanly.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(medicines.take(3).length, (index) {
                final med = medicines[index];
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: index < medicines.take(3).length - 1 ? 8.0 : 0.0,
                    ),
                    child: TransparentBottleWidget(
                      medicine: med,
                      isSelected: false,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const MedicinesScreen()),
                        );
                        _loadDashboardData();
                      },
                    ),
                  ),
                );
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildHealthStatusSection(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(8),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.medical_services_rounded, color: AppColors.primaryBlue, size: 24),
                  SizedBox(width: 8),
                  Text(
                    'Health Status & Records',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: AppColors.navy,
                    ),
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const HealthRecordsScreen()),
                  );
                },
                icon: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                label: const Text('Open Vault', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Keep doctor prescriptions, lab test PDFs, and allergy alerts safe in one place.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.3),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _buildHealthStatusActionTile(
                  title: 'Reports & Rx',
                  subtitle: 'Date-wise bullet points',
                  icon: Icons.receipt_long_rounded,
                  iconColor: AppColors.primaryBlue,
                  bgColor: const Color(0xFFEFF6FF),
                  borderColor: const Color(0xFFD6E4FF),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const HealthRecordsScreen(initialTabIndex: 0),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildHealthStatusActionTile(
                  title: 'Allergies & Medical ID',
                  subtitle: 'Alerts & conditions',
                  icon: Icons.warning_amber_rounded,
                  iconColor: const Color(0xFFD97706),
                  bgColor: const Color(0xFFFFFBEB),
                  borderColor: const Color(0xFFFDE68A),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const HealthRecordsScreen(initialTabIndex: 1),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.primaryBlue.withAlpha(38)),
            ),
            child: Row(
              children: [
                const Icon(Icons.cloud_upload_outlined, color: AppColors.primaryBlue, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Quick Upload:',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.navy),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.camera_alt_rounded, size: 16),
                  label: const Text('Paper Slip', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.primaryBlue,
                    backgroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const HealthRecordsScreen()),
                    );
                  },
                ),
                const SizedBox(width: 6),
                TextButton.icon(
                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('PDF', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.navy,
                    backgroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const HealthRecordsScreen()),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHealthStatusActionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHealthTrackerSection(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(8),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.monitor_heart_rounded, color: AppColors.coralRed, size: 24),
                  SizedBox(width: 8),
                  Text(
                    'Health Tracker',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: AppColors.navy,
                    ),
                  ),
                ],
              ),
              TextButton(
                onPressed: () {
                  widget.onNavigateTab?.call(2); // Insights tab
                },
                child: const Text('View Insights', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildHealthTile(
                  title: 'Blood Pressure',
                  value: _bpValue,
                  unit: 'mmHg',
                  status: _bpStatus,
                  statusColor: _bpValue == '--' ? AppColors.textSecondary : AppColors.mintGreen,
                  icon: Icons.favorite_rounded,
                  iconColor: const Color(0xFFFF5D7D),
                  bgColor: const Color(0xFFFFF0F3),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildHealthTile(
                  title: 'Blood Sugar',
                  value: _sugarValue,
                  unit: 'mg/dL',
                  status: _sugarStatus,
                  statusColor: _sugarValue == '--' ? AppColors.textSecondary : AppColors.primaryBlue,
                  icon: Icons.water_drop_rounded,
                  iconColor: const Color(0xFF3B82F6),
                  bgColor: const Color(0xFFEFF6FF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildHealthTile(
                  title: 'Heart Rate',
                  value: _heartValue,
                  unit: 'bpm',
                  status: _heartStatus,
                  statusColor: _heartValue == '--' ? AppColors.textSecondary : AppColors.mintGreen,
                  icon: Icons.speed_rounded,
                  iconColor: const Color(0xFF10B981),
                  bgColor: const Color(0xFFECFDF5),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildHealthTile(
                  title: 'Medicines',
                  value: '${medicines.length}',
                  unit: 'active',
                  status: medicines.isEmpty ? 'None' : 'Tracked',
                  statusColor: AppColors.cyanAccent,
                  icon: Icons.medication_rounded,
                  iconColor: const Color(0xFF06B6D4),
                  bgColor: const Color(0xFFECFEFF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => WalkingHistoryScreen(
                    initialSteps: _currentSteps,
                    initialGoal: _dailyGoal,
                  ),
                ),
              );
            },
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F3FF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFDDD6FE)),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.white,
                    child: Icon(Icons.directions_walk_rounded, color: Color(0xFF7C3AED)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Steps Walked Today',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$_currentSteps / $_dailyGoal steps • Tap for 7-day history',
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Color(0xFF7C3AED)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHealthTile({
    required String title,
    required String value,
    required String unit,
    required String status,
    required Color statusColor,
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, size: 20, color: iconColor),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 2),
          RichText(
            text: TextSpan(
              text: value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: AppColors.navy,
              ),
              children: [
                TextSpan(
                  text: ' $unit',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildServiceCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color backgroundColor,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          height: 130,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: Colors.white,
                child: Icon(icon, size: 22, color: iconColor),
              ),
              const Spacer(),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFullWidthServiceCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color backgroundColor,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: Colors.white,
                child: Icon(icon, size: 24, color: iconColor),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.navy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, color: AppColors.primaryBlue, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAIAssistantSection(BuildContext context) {
    return Material(
      color: AppColors.mintBg,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AIAssistantScreen()),
          );
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFFB8EBC9)),
          ),
          child: const Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: AppColors.mintGreen,
                child: Icon(
                  Icons.graphic_eq_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Meet Beta',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppColors.navy,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Tap to ask about medicines, vitals or talk',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.mic_rounded,
                color: Color(0xFF1E6C47),
                size: 26,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
