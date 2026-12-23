import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/auth_navigation_helper.dart';
import '../../core/utils/external_action_helper.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import '../notifications/notifications_activity_screen.dart';

class DoctorDashboardScreen extends StatefulWidget {
  final ApiService? apiService;

  const DoctorDashboardScreen({super.key, this.apiService});

  @override
  State<DoctorDashboardScreen> createState() => _DoctorDashboardScreenState();
}

class _DoctorDashboardScreenState extends State<DoctorDashboardScreen> {
  late final ApiService _api;
  final AuthApiService _auth = AuthApiService();

  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _doctorProfile;
  List<Map<String, dynamic>> _appointments = [];

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _loadPortal();
  }

  Future<void> _loadPortal() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      Map<String, dynamic>? profile;
      try {
        profile = await _api.getMyDoctorProfile();
      } catch (_) {}

      final res = await _api.getClinicAppointments();
      final list = (res['appointments'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (mounted) {
        setState(() {
          _doctorProfile = profile;
          _appointments = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openEditProfileDialog() async {
    final specCtrl = TextEditingController(text: _doctorProfile?['specialization']?.toString() ?? '');
    final addrCtrl = TextEditingController(text: _doctorProfile?['clinic_address']?.toString() ?? '');
    final phoneCtrl = TextEditingController(text: _doctorProfile?['contact_phone']?.toString() ?? '');
    final feeCtrl = TextEditingController(text: '${_doctorProfile?['consultation_fee'] ?? 500}');
    final daysCtrl = TextEditingController(text: _doctorProfile?['available_days']?.toString() ?? 'Mon-Sat');
    final hoursCtrl = TextEditingController(text: _doctorProfile?['available_hours']?.toString() ?? '10:00 AM - 6:00 PM');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Update Clinic Profile', style: TextStyle(fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: specCtrl, decoration: const InputDecoration(labelText: 'Specialization')),
              const SizedBox(height: 10),
              TextField(controller: addrCtrl, decoration: const InputDecoration(labelText: 'Clinic Address')),
              const SizedBox(height: 10),
              TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Contact Phone')),
              const SizedBox(height: 10),
              TextField(
                controller: feeCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Consultation Fee (INR)'),
              ),
              const SizedBox(height: 10),
              TextField(controller: daysCtrl, decoration: const InputDecoration(labelText: 'Available Days')),
              const SizedBox(height: 10),
              TextField(controller: hoursCtrl, decoration: const InputDecoration(labelText: 'Clinic Hours')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _api.updateMyDoctorProfile(
                  specialization: specCtrl.text.trim(),
                  clinicAddress: addrCtrl.text.trim(),
                  contactPhone: phoneCtrl.text.trim(),
                  consultationFee: double.tryParse(feeCtrl.text.trim()),
                  availableDays: daysCtrl.text.trim(),
                  availableHours: hoursCtrl.text.trim(),
                );
                await _loadPortal();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Clinic profile updated.'), backgroundColor: AppColors.mintGreen),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                );
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _openUpdateDialog(Map<String, dynamic> appt) async {
    final notesCtrl = TextEditingController(text: appt['doctor_notes']?.toString() ?? '');
    String statusVal = appt['status']?.toString() ?? 'scheduled';
    if (!['scheduled', 'completed', 'cancelled', 'no_show', 'rescheduled'].contains(statusVal)) {
      statusVal = 'scheduled';
    }
    int followUpDays = 7;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Update Clinic Consultation', style: TextStyle(fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: statusVal,
                decoration: const InputDecoration(labelText: 'Appointment Status'),
                items: const [
                  DropdownMenuItem(value: 'scheduled', child: Text('Scheduled')),
                  DropdownMenuItem(value: 'rescheduled', child: Text('Reschedule Follow-up')),
                  DropdownMenuItem(value: 'completed', child: Text('Completed')),
                  DropdownMenuItem(value: 'cancelled', child: Text('Cancelled')),
                  DropdownMenuItem(value: 'no_show', child: Text('No Show')),
                ],
                onChanged: (val) => setModalState(() => statusVal = val ?? statusVal),
              ),
              if (statusVal == 'rescheduled') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: followUpDays,
                  decoration: const InputDecoration(labelText: 'Follow-up Offset'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('Tomorrow')),
                    DropdownMenuItem(value: 3, child: Text('In 3 Days')),
                    DropdownMenuItem(value: 7, child: Text('In 1 Week')),
                    DropdownMenuItem(value: 14, child: Text('In 2 Weeks')),
                  ],
                  onChanged: (val) => setModalState(() => followUpDays = val ?? 7),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Clinical Notes & Follow-up',
                  hintText: 'Enter visit summary or clinic follow-up advice...',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                try {
                  await _api.updateClinicAppointmentStatus(
                    appt['id'].toString(),
                    status: statusVal,
                    scheduledTime: statusVal == 'rescheduled'
                        ? DateTime.now().toUtc().add(Duration(days: followUpDays))
                        : null,
                    doctorNotes: notesCtrl.text.trim().isNotEmpty ? notesCtrl.text.trim() : null,
                  );
                  await _loadPortal();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Appointment updated.'), backgroundColor: AppColors.mintGreen),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openRecordVitalsDialog(Map<String, dynamic> appt) async {
    final sysCtrl = TextEditingController();
    final diaCtrl = TextEditingController();
    final hrCtrl = TextEditingController();
    final gluCtrl = TextEditingController();
    final spo2Ctrl = TextEditingController();
    final tempCtrl = TextEditingController();
    final notesCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Log Vitals: ${appt['senior_name'] ?? 'Patient'}', style: const TextStyle(fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: sysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'BP Systolic', hintText: '120'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: diaCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'BP Diastolic', hintText: '80'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: hrCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Heart Rate', hintText: '72 bpm'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: gluCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Glucose', hintText: '105 mg/dL'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: spo2Ctrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'SpO2 (%)', hintText: '98'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: tempCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Temp (°F)', hintText: '98.4'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Clinical Notes'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _api.recordAppointmentVitals(
                  appt['id'].toString(),
                  bpSystolic: int.tryParse(sysCtrl.text.trim()),
                  bpDiastolic: int.tryParse(diaCtrl.text.trim()),
                  heartRate: int.tryParse(hrCtrl.text.trim()),
                  glucose: double.tryParse(gluCtrl.text.trim()),
                  spo2: double.tryParse(spo2Ctrl.text.trim()),
                  temperature: double.tryParse(tempCtrl.text.trim()),
                  notes: notesCtrl.text.trim(),
                );
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Patient vitals persisted in Health Records.'), backgroundColor: AppColors.mintGreen),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                );
              }
            },
            child: const Text('Save Vitals'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;
    final docName = _doctorProfile?['full_name']?.toString() ?? user?.fullName ?? 'Clinic';
    final spec = _doctorProfile?['specialization']?.toString() ?? 'Medical Practice';
    final verified = _doctorProfile?['is_verified'] == true;
    final clinicAddr = _doctorProfile?['clinic_address']?.toString() ?? '';
    final hours = _doctorProfile?['available_hours']?.toString() ?? '';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Dr. $docName', style: AppTextStyles.titleLarge),
            Text(
              '$spec • ${verified ? 'Verified Doctor' : 'Pending Verification'}',
              style: TextStyle(
                fontSize: 12,
                color: verified ? AppColors.mintGreen : AppColors.warmAmber,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_rounded, color: AppColors.primaryBlue),
            tooltip: 'Edit Clinic Profile',
            onPressed: _openEditProfileDialog,
          ),
          IconButton(
            icon: const Icon(Icons.notifications_none_rounded, color: AppColors.navy),
            tooltip: 'Notifications',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NotificationsActivityScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
            tooltip: 'Refresh',
            onPressed: _loadPortal,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.navy),
            tooltip: 'Logout',
            onPressed: () => performSignOut(context, initialRole: UserRole.doctor),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadPortal,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 90),
                children: [
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.coralRed.withAlpha(20),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(_error!, style: const TextStyle(color: AppColors.coralRed, fontWeight: FontWeight.w600)),
                    ),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.primaryLight,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(Icons.medical_services_rounded, color: AppColors.primaryBlue, size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Scheduled Clinic & Home Visits', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                              const SizedBox(height: 2),
                              Text(
                                '${_appointments.length} appointment(s)${clinicAddr.isNotEmpty ? ' • $clinicAddr' : ''}${hours.isNotEmpty ? ' ($hours)' : ''}',
                                style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_appointments.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: const Column(
                        children: [
                          Icon(Icons.event_available_rounded, size: 42, color: AppColors.textLight),
                          SizedBox(height: 10),
                          Text(
                            'No clinic appointments yet.',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.navy),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Scheduled senior clinic or home visit requests will appear here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    )
                  else
                    ..._appointments.map(
                      (a) {
                        final seniorName = a['senior_name']?.toString() ?? 'Senior Patient';
                        final seniorPhone = a['senior_phone']?.toString() ?? '';
                        final bloodGrp = a['senior_blood_group']?.toString() ?? '';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.cardBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      '$seniorName • ${(a['appointment_type'] ?? 'clinic_visit').toString().replaceAll('_', ' ').toUpperCase()}',
                                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.primaryBlue),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: AppColors.mintBg,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      (a['status'] ?? 'scheduled').toString().toUpperCase(),
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.mintGreen),
                                    ),
                                  ),
                                ],
                              ),
                              if (bloodGrp.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text('Blood Group: $bloodGrp', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
                              ],
                              const SizedBox(height: 8),
                              Text(
                                a['reason_for_consultation']?.toString() ?? 'General checkup',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.navy),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Time: ${a['scheduled_time'] ?? ''}',
                                style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                              ),
                              if ((a['doctor_notes']?.toString() ?? '').isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text('Notes: ${a['doctor_notes']}', style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
                              ],
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                alignment: WrapAlignment.end,
                                children: [
                                  if (seniorPhone.isNotEmpty)
                                    OutlinedButton.icon(
                                      onPressed: () {
                                        ExternalActionHelper.launchPhoneCall(
                                          context,
                                          seniorPhone,
                                          contactName: seniorName,
                                        );
                                      },
                                      icon: const Icon(Icons.call_rounded, size: 16),
                                      label: const Text('Call Patient'),
                                    ),
                                  OutlinedButton.icon(
                                    onPressed: () => _openRecordVitalsDialog(a),
                                    icon: const Icon(Icons.monitor_heart_rounded, size: 16),
                                    label: const Text('Log Vitals'),
                                  ),
                                  ElevatedButton.icon(
                                    onPressed: () => _openUpdateDialog(a),
                                    icon: const Icon(Icons.edit_note_rounded, size: 18),
                                    label: const Text('Update / Follow-up'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
      ),
      floatingActionButton: const VoiceCommandButton(),
    );
  }
}
