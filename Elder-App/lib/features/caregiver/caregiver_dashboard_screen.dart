import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/auth_navigation_helper.dart';
import '../../core/utils/document_picker_helper.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../data/models/caregiver_model.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import '../../data/services/health_api_service.dart';
import 'visit_detail_screen.dart';
import '../senior/walking_history_screen.dart';

class CaregiverDashboardScreen extends StatefulWidget {
  final ApiService? apiService;

  const CaregiverDashboardScreen({super.key, this.apiService});

  @override
  State<CaregiverDashboardScreen> createState() => _CaregiverDashboardScreenState();
}

class _CaregiverDashboardScreenState extends State<CaregiverDashboardScreen> {
  late final ApiService _api;
  late final HealthApiService _healthApi;
  final AuthApiService _auth = AuthApiService();

  Map<String, dynamic>? _profileData;
  List<Map<String, dynamic>> _rawBookings = [];
  List<Map<String, dynamic>> _availabilitySlots = [];
  List<Map<String, dynamic>> _verificationDocs = [];
  bool _isOnDuty = true;
  bool _isLoading = true;
  String? _errorMessage;
  String _selectedTab = 'active'; // active, pending, history
  int _activeSeniorSteps = 0;
  int _activeSeniorGoal = 8000;
  String _activeSeniorId = '';

  static const Map<int, String> _dayNames = {
    1: 'Monday',
    2: 'Tuesday',
    3: 'Wednesday',
    4: 'Thursday',
    5: 'Friday',
    6: 'Saturday',
    7: 'Sunday',
  };

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _loadCaregiverPortal();
  }

  Future<void> _loadCaregiverPortal() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final profile = await _api.getMyCaregiverProfile();
      final bookingsRes = await _api.getMyCaregiverBookings();

      List<Map<String, dynamic>> slots = [];
      try {
        final rawSlots = await _api.getMyCaregiverAvailability();
        slots = rawSlots.whereType<Map<String, dynamic>>().toList();
      } catch (_) {}

      List<Map<String, dynamic>> docs = [];
      try {
        final rawDocs = await _api.getMyCaregiverVerificationDocuments();
        docs = rawDocs.whereType<Map<String, dynamic>>().toList();
      } catch (_) {}

      final list = (bookingsRes['bookings'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList() ??
          [];

      if (!mounted) return;
      setState(() {
        _profileData = profile;
        _isOnDuty = profile['is_available_for_hire'] == true;
        _rawBookings = list;
        _availabilitySlots = slots;
        _verificationDocs = docs;
        _isLoading = false;
      });
    } on SessionExpiredException {
      if (!mounted) return;
      await performSignOut(
        context,
        initialRole: UserRole.caregiver,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleAvailability(bool val) async {
    final prev = _isOnDuty;
    setState(() => _isOnDuty = val);
    try {
      final updated = await _api.updateMyCaregiverProfile(isAvailableForHire: val);
      if (!mounted) return;
      setState(() {
        _profileData = updated;
        _isOnDuty = updated['is_available_for_hire'] == true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isOnDuty = prev);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update availability: ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: AppColors.coralRed,
        ),
      );
    }
  }

  Future<void> _showEditProfileDialog() async {
    final rateCtrl = TextEditingController(text: '${_profileData?['hourly_rate'] ?? ''}');
    final bioCtrl = TextEditingController(text: _profileData?['bio']?.toString() ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Update Caregiver Profile', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: rateCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Hourly Rate (INR)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bioCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Experience Bio'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await _api.updateMyCaregiverProfile(
                  hourlyRate: double.tryParse(rateCtrl.text.trim()),
                  bio: bioCtrl.text.trim().isNotEmpty ? bioCtrl.text.trim() : null,
                );
                await _loadCaregiverPortal();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Caregiver profile updated.'), backgroundColor: AppColors.mintGreen),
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

  Future<void> _showAvailabilitySlotDialog({Map<String, dynamic>? existing}) async {
    int selectedDay = (existing?['day_of_week'] as num?)?.toInt() ?? 1;
    final startCtrl = TextEditingController(
      text: (existing?['start_time']?.toString() ?? '09:00:00').substring(0, 5),
    );
    final endCtrl = TextEditingController(
      text: (existing?['end_time']?.toString() ?? '13:00:00').substring(0, 5),
    );

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            existing == null ? 'Add Availability Slot' : 'Edit Availability Slot',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: selectedDay,
                decoration: const InputDecoration(labelText: 'Day of Week'),
                items: _dayNames.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: (v) => setModalState(() => selectedDay = v ?? 1),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: startCtrl,
                decoration: const InputDecoration(labelText: 'Start Time (HH:MM)', hintText: '09:00'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: endCtrl,
                decoration: const InputDecoration(labelText: 'End Time (HH:MM)', hintText: '13:00'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final startVal = startCtrl.text.trim();
                final endVal = endCtrl.text.trim();
                final timePattern = RegExp(r'^\d{2}:\d{2}(:\d{2})?$');
                if (!timePattern.hasMatch(startVal) || !timePattern.hasMatch(endVal)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Use HH:MM format (e.g., 09:00 and 13:00).'),
                      backgroundColor: AppColors.coralRed,
                    ),
                  );
                  return;
                }
                final normalizedStart = startVal.length == 5 ? '$startVal:00' : startVal;
                final normalizedEnd = endVal.length == 5 ? '$endVal:00' : endVal;
                Navigator.pop(ctx);
                try {
                  if (existing == null) {
                    await _api.addCaregiverAvailabilitySlot(
                      dayOfWeek: selectedDay,
                      startTime: normalizedStart,
                      endTime: normalizedEnd,
                    );
                  } else {
                    await _api.updateCaregiverAvailabilitySlot(
                      existing['id'].toString(),
                      dayOfWeek: selectedDay,
                      startTime: normalizedStart,
                      endTime: normalizedEnd,
                    );
                  }
                  await _loadCaregiverPortal();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Availability slot saved.'), backgroundColor: AppColors.mintGreen),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                  );
                }
              },
              child: const Text('Save Slot'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteAvailabilitySlot(String slotId) async {
    try {
      await _api.deleteCaregiverAvailabilitySlot(slotId);
      await _loadCaregiverPortal();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Availability slot removed.'), backgroundColor: AppColors.navy),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _showUploadVerificationDocDialog() async {
    String docType = 'aadhaar';
    final docNumCtrl = TextEditingController();
    PickedDocument? picked;
    bool uploading = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Upload Verification Document', style: TextStyle(fontWeight: FontWeight.w800)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: docType,
                  decoration: const InputDecoration(labelText: 'Document Type'),
                  items: const [
                    DropdownMenuItem(value: 'aadhaar', child: Text('Government ID / Aadhaar')),
                    DropdownMenuItem(value: 'police_verification', child: Text('Police Clearance Certificate')),
                    DropdownMenuItem(value: 'nursing_cert', child: Text('Nursing / Geriatric Certificate')),
                  ],
                  onChanged: (v) => setModalState(() => docType = v ?? 'aadhaar'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: docNumCtrl,
                  decoration: const InputDecoration(labelText: 'Document / Registration Number'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: uploading
                      ? null
                      : () async {
                          final file = await pickMedicalDocument();
                          if (file == null) return;
                          setModalState(() => picked = file);
                        },
                  icon: const Icon(Icons.upload_file_rounded),
                  label: Text(picked != null ? picked!.name : 'Select PDF / JPG / PNG'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: uploading ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: uploading
                  ? null
                  : () async {
                      if (docNumCtrl.text.trim().isEmpty || picked == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Please enter the document number and select a file.'),
                            backgroundColor: AppColors.coralRed,
                          ),
                        );
                        return;
                      }
                      setModalState(() => uploading = true);
                      try {
                        await _api.uploadCaregiverVerificationDocument(
                          documentType: docType,
                          documentNumber: docNumCtrl.text.trim(),
                          fileBytes: picked!.bytes,
                          filename: picked!.name,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadCaregiverPortal();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Document uploaded securely for admin review.'),
                            backgroundColor: AppColors.mintGreen,
                          ),
                        );
                      } catch (e) {
                        setModalState(() => uploading = false);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(e.toString().replaceFirst('Exception: ', '')),
                            backgroundColor: AppColors.coralRed,
                          ),
                        );
                      }
                    },
              child: Text(uploading ? 'Uploading...' : 'Upload'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBookingDetailsDialog(Map<String, dynamic> b, CareVisitModel visit) async {
    Map<String, dynamic>? report;
    if ((b['status']?.toString() ?? '') == 'completed') {
      try {
        report = await _api.getBookingVisitReport(b['id'].toString());
      } catch (_) {}
    }

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Shift Details: ${visit.seniorName}', style: const TextStyle(fontWeight: FontWeight.w800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Service: ${b['service_title'] ?? 'Care Visit'}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Status: ${(b['status'] ?? '').toString().toUpperCase()}'),
              Text('Schedule: ${visit.scheduledDate} • ${visit.scheduledTime}'),
              Text('Address: ${visit.address}'),
              Text('Payment: Pay-After-Service Cash (INR ${b['total_amount'] ?? 0})'),
              if (report != null) ...[
                const Divider(height: 18),
                const Text('Submitted Care Report:', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text('Mood: ${report['mood_observation'] ?? '--'}'),
                if (report['vital_blood_pressure'] != null)
                  Text('BP: ${report['vital_blood_pressure']} mmHg'),
                if (report['vital_pulse'] != null)
                  Text('Pulse: ${report['vital_pulse']} bpm'),
                if (report['vital_sugar'] != null)
                  Text('Sugar: ${report['vital_sugar']} mg/dL'),
                Text('Notes: ${report['caregiver_notes'] ?? ''}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _handleBookingAction(String bookingId, String action) async {
    try {
      if (action == 'accept') {
        await _api.acceptBooking(bookingId);
      } else if (action == 'reject') {
        await _api.rejectBooking(bookingId, reason: 'Unavailable for requested time');
      } else if (action == 'check_in') {
        await _api.checkInBooking(bookingId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Booking ${action.replaceAll('_', '-')} succeeded.'),
          backgroundColor: AppColors.mintGreen,
        ),
      );
      await _loadCaregiverPortal();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.coralRed,
        ),
      );
    }
  }

  CareVisitModel _toVisitModel(Map<String, dynamic> b) {
    final startRaw = b['start_datetime']?.toString() ?? '';
    final endRaw = b['end_datetime']?.toString() ?? '';
    final startDt = DateTime.tryParse(startRaw)?.toLocal();
    final endDt = DateTime.tryParse(endRaw)?.toLocal();
    final dateStr = startDt != null
        ? '${startDt.day}/${startDt.month}/${startDt.year}'
        : 'Scheduled';
    final timeStr = (startDt != null && endDt != null)
        ? '${startDt.hour.toString().padLeft(2, '0')}:${startDt.minute.toString().padLeft(2, '0')} - ${endDt.hour.toString().padLeft(2, '0')}:${endDt.minute.toString().padLeft(2, '0')}'
        : startRaw;

    final rawStatus = b['status']?.toString() ?? 'requested';
    final status = rawStatus == 'in_progress'
        ? VisitStatus.inProgress
        : rawStatus == 'completed'
            ? VisitStatus.completed
            : rawStatus == 'cancelled'
                ? VisitStatus.cancelled
                : VisitStatus.upcoming;

    return CareVisitModel(
      id: b['id']?.toString() ?? '',
      seniorId: b['senior_id']?.toString() ?? '',
      seniorName: b['senior_name']?.toString() ?? 'Senior Client',
      address: b['senior_address']?.toString() ?? b['service_address']?.toString() ?? 'Senior Residence',
      scheduledDate: dateStr,
      scheduledTime: timeStr,
      status: status,
      careInstructions: b['special_instructions']?.toString() ??
          '${b['service_title'] ?? 'Care Visit'} • Cash / Pay-After-Service (₹${b['total_amount'] ?? 0})',
      tasks: const [
        CaregiverTask(id: 't1', title: 'Check blood pressure & hydration', category: 'Vitals'),
        CaregiverTask(id: 't2', title: 'Assist with scheduled medications', category: 'Medication'),
        CaregiverTask(id: 't3', title: 'Assisted mobility & companion support', category: 'Mobility'),
      ],
    );
  }

  List<Map<String, dynamic>> get _filteredBookings {
    if (_selectedTab == 'pending') {
      return _rawBookings.where((b) => b['status'] == 'requested').toList();
    }
    if (_selectedTab == 'history') {
      return _rawBookings
          .where((b) => b['status'] == 'completed' || b['status'] == 'cancelled' || b['status'] == 'rejected')
          .toList();
    }
    return _rawBookings
        .where((b) => b['status'] == 'confirmed' || b['status'] == 'in_progress')
        .toList();
  }

  Future<int> _fetchActiveSeniorSteps() async {
    // Find the active senior from current bookings
    final activeBookings = _rawBookings
        .where((b) => b['status'] == 'confirmed' || b['status'] == 'in_progress')
        .toList();

    if (activeBookings.isEmpty) return _activeSeniorSteps;

    final seniorId = activeBookings.first['senior_id']?.toString() ?? '';
    if (seniorId.isEmpty) return _activeSeniorSteps;

    _activeSeniorId = seniorId;

    try {
      // Fetch senior profile to get current steps and goal
      final seniorProfile = await _healthApi.getSeniorProfile(seniorId: seniorId);
      final steps = seniorProfile.currentSteps;
      final goal = seniorProfile.dailyStepsGoal;
      _activeSeniorGoal = goal;
      return steps;
    } catch (e) {
      return _activeSeniorSteps;
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _profileData?['full_name']?.toString() ?? _auth.currentUser?.fullName ?? 'Caregiver';
    final verStatus = (_profileData?['verification_status']?.toString() ?? 'pending').toUpperCase();
    final city = _profileData?['service_city']?.toString() ?? 'Not set';
    final hourlyRate = _profileData?['hourly_rate']?.toString() ?? '0';
    final rating = _profileData?['rating_average']?.toString() ?? '0.0';
    final reviews = _profileData?['total_reviews']?.toString() ?? '0';
    final pendingCount = _rawBookings.where((b) => b['status'] == 'requested').length;
    final activeCount = _rawBookings.where((b) => b['status'] == 'confirmed' || b['status'] == 'in_progress').length;
    final completedCount = _rawBookings.where((b) => b['status'] == 'completed').length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Caregiver Portal', style: AppTextStyles.titleLarge),
            Text('Verified Caregiver Workspace', style: TextStyle(fontSize: 12, color: AppColors.caregiverRole, fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          if (canSwitchPersona())
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded, color: AppColors.navy),
              tooltip: 'Switch Role',
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Switch Workspace'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: UserRole.values
                          .map(
                            (role) => ListTile(
                              title: Text(role.name.toUpperCase()),
                              onTap: () {
                                Navigator.pop(dialogContext);
                                navigateToProtectedDashboard(
                                  context,
                                  targetRole: role,
                                  replace: true,
                                  isPersonaSwitch: true,
                                );
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ),
                );
              },
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
            tooltip: 'Refresh',
            onPressed: _loadCaregiverPortal,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.navy),
            tooltip: 'Logout',
            onPressed: () async {
              await performSignOut(
                context,
                initialRole: UserRole.caregiver,
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _loadCaregiverPortal,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isLoading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: CircularProgressIndicator(color: AppColors.primaryBlue),
                      ),
                    )
                  else ...[
                    if (_errorMessage != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.coralRed.withAlpha(20),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.coralRed),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: AppColors.coralRed),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(_errorMessage!, style: const TextStyle(color: AppColors.navy, fontSize: 13)),
                            ),
                            TextButton(onPressed: _loadCaregiverPortal, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                        boxShadow: [BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 8)],
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                radius: 30,
                                backgroundColor: AppColors.warmAmberBg,
                                child: Icon(Icons.volunteer_activism_rounded, size: 32, color: AppColors.warmAmber),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.navy)),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Verification: $verStatus • Rating: $rating ($reviews reviews)',
                                      style: const TextStyle(fontSize: 12.5, color: AppColors.primaryBlue, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      '$city • ₹$hourlyRate/hr • ${_availabilitySlots.length} availability slot(s)',
                                      style: AppTextStyles.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Edit Profile',
                                icon: const Icon(Icons.edit_rounded, color: AppColors.primaryBlue),
                                onPressed: _showEditProfileDialog,
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _isOnDuty ? AppColors.mintGreen : Colors.grey,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _isOnDuty ? 'Status: Available for Hire' : 'Status: Off Duty',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: _isOnDuty ? AppColors.mintGreen : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              Switch(
                                value: _isOnDuty,
                                activeThumbColor: AppColors.mintGreen,
                                onChanged: _toggleAvailability,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Active Senior Step Counter - Vitals Overview
                    if (_selectedTab == 'active' && _filteredBookings.isNotEmpty) ...[
                      FutureBuilder<int>(
                        future: _fetchActiveSeniorSteps(),
                        builder: (context, snapshot) {
                          final steps = snapshot.data ?? _activeSeniorSteps;
                          final goal = _activeSeniorGoal;
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: AppColors.cardBorder),
                              boxShadow: [BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 8)],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.directions_walk_rounded, color: Color(0xFF8B5CF6), size: 20),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'Senior Steps Walked',
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                    ),
                                    const Spacer(),
                                    ElevatedButton(
                                      onPressed: _activeSeniorId.isNotEmpty
                                          ? () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => WalkingHistoryScreen(
                                                    seniorId: _activeSeniorId,
                                                    initialSteps: steps,
                                                    initialGoal: goal,
                                                  ),
                                                ),
                                              )
                                          : null,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(0xFF8B5CF6),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                      child: const Text('Walking History', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '$steps / $goal',
                                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Color(0xFF8B5CF6)),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'Daily Goal Progress',
                                            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(
                                      width: 80,
                                      height: 80,
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          SizedBox(
                                            width: 80,
                                            height: 80,
                                            child: CircularProgressIndicator(
                                              value: (steps / goal).clamp(0.0, 1.0),
                                              strokeWidth: 8,
                                              backgroundColor: const Color(0xFF8B5CF6).withAlpha(30),
                                              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF8B5CF6)),
                                            ),
                                          ),
                                          Text(
                                            '${((steps / goal) * 100).clamp(0, 100).toInt()}%',
                                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: Text('Active ($activeCount)'),
                          selected: _selectedTab == 'active',
                          onSelected: (_) => setState(() => _selectedTab = 'active'),
                        ),
                        ChoiceChip(
                          label: Text('Requests ($pendingCount)'),
                          selected: _selectedTab == 'pending',
                          onSelected: (_) => setState(() => _selectedTab = 'pending'),
                        ),
                        ChoiceChip(
                          label: Text('History ($completedCount)'),
                          selected: _selectedTab == 'history',
                          onSelected: (_) => setState(() => _selectedTab = 'history'),
                        ),
                        ChoiceChip(
                          label: Text('Schedule (${_availabilitySlots.length})'),
                          selected: _selectedTab == 'availability',
                          onSelected: (_) => setState(() => _selectedTab = 'availability'),
                        ),
                        ChoiceChip(
                          label: Text('Documents (${_verificationDocs.length})'),
                          selected: _selectedTab == 'verification',
                          onSelected: (_) => setState(() => _selectedTab = 'verification'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_selectedTab == 'availability')
                      Container(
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
                                const Text('Weekly Availability Slots', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                                ElevatedButton.icon(
                                  onPressed: () => _showAvailabilitySlotDialog(),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('Add Slot'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (_availabilitySlots.isEmpty)
                              const Text('No weekly availability slots configured yet. Add slots so families can book you.', style: TextStyle(color: AppColors.textSecondary))
                            else
                              ..._availabilitySlots.map((slot) {
                                final day = _dayNames[(slot['day_of_week'] as num?)?.toInt() ?? 1] ?? 'Day';
                                final start = slot['start_time']?.toString() ?? '09:00';
                                final end = slot['end_time']?.toString() ?? '13:00';
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.schedule_rounded, color: AppColors.primaryBlue),
                                  title: Text(day, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  subtitle: Text('$start - $end'),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit_outlined, color: AppColors.primaryBlue),
                                        onPressed: () => _showAvailabilitySlotDialog(existing: slot),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, color: AppColors.coralRed),
                                        onPressed: () => _deleteAvailabilitySlot(slot['id'].toString()),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                          ],
                        ),
                      )
                    else if (_selectedTab == 'verification')
                      Container(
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
                                const Text('Credential Verification', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                                ElevatedButton.icon(
                                  onPressed: _showUploadVerificationDocDialog,
                                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                                  label: const Text('Upload Doc'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Profile Status: $verStatus',
                              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primaryBlue),
                            ),
                            const SizedBox(height: 12),
                            if (_verificationDocs.isEmpty)
                              const Text('No verification documents uploaded yet. Upload your Government ID or Nursing Certificate.', style: TextStyle(color: AppColors.textSecondary))
                            else
                              ..._verificationDocs.map((doc) {
                                final statusStr = (doc['verification_status']?.toString() ?? 'pending').toUpperCase();
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    leading: const Icon(Icons.verified_user_rounded, color: AppColors.primaryBlue),
                                    title: Text('${doc['document_type'] ?? 'Document'} • ${doc['document_number'] ?? ''}'),
                                    subtitle: Text(
                                      'Status: $statusStr${doc['rejection_reason'] != null ? ' (${doc['rejection_reason']})' : ''}',
                                    ),
                                  ),
                                );
                              }),
                          ],
                        ),
                      )
                    else if (_filteredBookings.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.cardBorder),
                        ),
                        child: const Column(
                          children: [
                            Icon(Icons.event_available_rounded, size: 40, color: AppColors.textLight),
                            SizedBox(height: 8),
                            Text(
                              'No caregiver bookings in this view.',
                              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      )
                    else
                      ..._filteredBookings.map((b) {
                        final visit = _toVisitModel(b);
                        final bookingId = b['id']?.toString() ?? '';
                        final status = b['status']?.toString() ?? 'requested';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: AppColors.cardBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const CircleAvatar(
                                    radius: 20,
                                    backgroundColor: AppColors.primaryLight,
                                    child: Icon(Icons.person_rounded, color: AppColors.primaryBlue),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(visit.seniorName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                                        Text('${visit.scheduledDate} • ${visit.scheduledTime}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(color: AppColors.cyanBg, borderRadius: BorderRadius.circular(8)),
                                    child: Text(status.toUpperCase(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.cyanAccent)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  const Icon(Icons.location_on_rounded, size: 16, color: AppColors.textSecondary),
                                  const SizedBox(width: 6),
                                  Expanded(child: Text(visit.address, style: AppTextStyles.bodySmall)),
                                  TextButton(
                                    onPressed: () => _showBookingDetailsDialog(b, visit),
                                    child: const Text('Details'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(visit.careInstructions, style: const TextStyle(fontSize: 12.5, color: AppColors.navyMuted)),
                              const SizedBox(height: 14),
                              if (status == 'requested')
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => _handleBookingAction(bookingId, 'reject'),
                                        child: const Text('Decline'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton(
                                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                                        onPressed: () => _handleBookingAction(bookingId, 'accept'),
                                        child: const Text('Accept Shift'),
                                      ),
                                    ),
                                  ],
                                )
                              else if (status == 'confirmed')
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue, foregroundColor: Colors.white),
                                    onPressed: () => _handleBookingAction(bookingId, 'check_in'),
                                    icon: const Icon(Icons.login_rounded, size: 16),
                                    label: const Text('Check In to Start Visit'),
                                  ),
                                )
                              else if (status == 'in_progress')
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                                    onPressed: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(builder: (_) => VisitDetailScreen(visit: visit)),
                                      );
                                      await _loadCaregiverPortal();
                                    },
                                    icon: const Icon(Icons.assignment_turned_in_rounded, size: 16),
                                    label: const Text('Submit Visit Report & Check Out'),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                  ],
                ],
              ),
            ),
          ),
          const Positioned(
            left: 18,
            bottom: 30,
            child: VoiceCommandButton(),
          ),
          const Positioned(
            right: 18,
            bottom: 30,
            child: CircularSOSButton(),
          ),
        ],
      ),
    );
  }
}
