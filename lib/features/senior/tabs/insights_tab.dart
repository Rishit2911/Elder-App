import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/medicine_model.dart';
import '../../../data/services/api_service.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../data/services/health_api_service.dart';
import '../../../data/services/step_tracking_service.dart';
import '../walking_history_screen.dart';

class InsightsTab extends StatefulWidget {
  const InsightsTab({super.key});

  @override
  State<InsightsTab> createState() => _InsightsTabState();
}

class _InsightsTabState extends State<InsightsTab> {
  final AuthApiService _auth = AuthApiService();
  final ApiService _api = ApiService();
  final HealthApiService _healthApi = HealthApiService();
  final StepTrackingService _stepService = StepTrackingService();

  bool _isLoading = false;
  List<Map<String, dynamic>> _vitalRecords = [];
  List<MedicineModel> _medicines = [];
  int _currentSteps = 0;
  int _dailyGoal = 8000;
  StreamSubscription<int>? _stepSub;
  String? _error;

  @override
  void initState() {
    super.initState();
    _currentSteps = _stepService.getCurrentSteps();
    _dailyGoal = _stepService.dailyGoal;
    _stepSub = _stepService.stepCountStream.listen((steps) {
      if (mounted) {
        setState(() {
          _currentSteps = steps;
          _dailyGoal = _stepService.dailyGoal;
        });
      }
    });
    _stepService.init();
    _loadInsights();
  }

  @override
  void dispose() {
    _stepSub?.cancel();
    super.dispose();
  }

  Future<void> _loadInsights() async {
    if (!_auth.isAuthenticated) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final recJson = await _api.getHealthRecords('me');
      final meds = await _healthApi.fetchMedicines().catchError((_) => <MedicineModel>[]);
      if (!mounted) return;
      final items = (recJson['items'] ?? recJson['records'] ?? []) as List;
      setState(() {
        _vitalRecords = items.whereType<Map<String, dynamic>>().toList();
        _medicines = meds;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final latest = _vitalRecords.isNotEmpty ? _vitalRecords.first : null;
    final sys = latest?['bp_systolic'] ?? latest?['vital_bp_systolic'];
    final dia = latest?['bp_diastolic'] ?? latest?['vital_bp_diastolic'];
    final bpDisplay = (sys != null && dia != null) ? '$sys/$dia mmHg' : 'Not recorded';

    final glucose = latest?['blood_glucose'] ?? latest?['vital_blood_glucose'];
    final sugarDisplay = glucose != null ? '$glucose mg/dL' : 'Not recorded';

    final hr = latest?['heart_rate'] ?? latest?['vital_heart_rate'];
    final pulseDisplay = hr != null ? '$hr bpm' : 'Not recorded';

    final takenCount = _medicines.where((m) => m.isTakenToday).length;
    final adherencePct = _medicines.isEmpty ? 0 : ((takenCount / _medicines.length) * 100).round();

    return RefreshIndicator(
      onRefresh: _loadInsights,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 110),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Health Insights',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          color: AppColors.navy,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Live metrics from your PostgreSQL health records',
                        style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
                  onPressed: _loadInsights,
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (_isLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.coralLight,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.coralRed),
                ),
                child: Text(_error!, style: const TextStyle(color: AppColors.navy)),
              ),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.mintBg,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0xFFB8EBC9)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: AppColors.mintGreen,
                        child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 20),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Grounded Health Summary',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppColors.navy,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _vitalRecords.isEmpty && _medicines.isEmpty
                        ? 'No vital readings or medicines recorded yet. Add records in Health Vault or Medicines to track live trends.'
                        : 'Latest vitals recorded: BP $bpDisplay, Glucose $sugarDisplay, Pulse $pulseDisplay. Today\'s medicine adherence: $takenCount of ${_medicines.length} ($adherencePct%).',
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.45,
                      color: Color(0xFF134E2C),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _buildMetricCard(
              title: 'Blood Pressure',
              currentValue: bpDisplay,
              status: latest != null && sys != null ? 'From Latest Record' : 'No vitals logged',
              statusColor: latest != null && sys != null ? AppColors.mintGreen : AppColors.textSecondary,
              icon: Icons.favorite_rounded,
              color: const Color(0xFFFF5D7D),
            ),
            const SizedBox(height: 14),
            _buildMetricCard(
              title: 'Blood Glucose',
              currentValue: sugarDisplay,
              status: latest != null && glucose != null ? 'From Latest Record' : 'No vitals logged',
              statusColor: latest != null && glucose != null ? AppColors.primaryBlue : AppColors.textSecondary,
              icon: Icons.water_drop_rounded,
              color: AppColors.primaryBlue,
            ),
            const SizedBox(height: 14),
            _buildMetricCard(
              title: 'Heart Rate',
              currentValue: pulseDisplay,
              status: latest != null && hr != null ? 'From Latest Record' : 'No vitals logged',
              statusColor: latest != null && hr != null ? AppColors.mintGreen : AppColors.textSecondary,
              icon: Icons.monitor_heart_rounded,
              color: AppColors.mintGreen,
            ),
            const SizedBox(height: 14),
            GestureDetector(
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
              child: _buildMetricCard(
                title: 'Steps Walked',
                currentValue: '$_currentSteps / $_dailyGoal',
                status: 'Tap to view 7-day walking history',
                statusColor: AppColors.primaryBlue,
                icon: Icons.directions_walk_rounded,
                color: const Color(0xFF7C3AED),
              ),
            ),
            const SizedBox(height: 14),
            _buildMetricCard(
              title: 'Today\'s Medicine Adherence',
              currentValue: _medicines.isEmpty ? 'No Medicines' : '$adherencePct%',
              status: _medicines.isEmpty ? 'Add prescriptions in Medicines' : '$takenCount / ${_medicines.length} doses taken',
              statusColor: _medicines.isEmpty ? AppColors.textSecondary : AppColors.mintGreen,
              icon: Icons.medication_rounded,
              color: AppColors.warmAmber,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String currentValue,
    required String status,
    required Color statusColor,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(8),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: color.withAlpha(30),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                Text(
                  status,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: statusColor),
                ),
              ],
            ),
          ),
          Text(
            currentValue,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppColors.navy),
          ),
        ],
      ),
    );
  }
}
