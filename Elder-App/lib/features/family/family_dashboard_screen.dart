import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/auth_navigation_helper.dart';
import '../../core/utils/document_picker_helper.dart';
import '../../core/utils/external_action_helper.dart';
import '../../core/utils/file_viewer_helper.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../core/widgets/custom_button.dart';
import '../../data/models/family_member_model.dart';
import '../../data/models/health_record_model.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import '../../data/services/health_api_service.dart';
import '../notifications/notifications_activity_screen.dart';
import 'senior_health_detail_screen.dart';
import '../senior/walking_history_screen.dart';

class FamilyDashboardScreen extends StatefulWidget {
  final HealthApiService? apiService;

  const FamilyDashboardScreen({super.key, this.apiService});

  @override
  State<FamilyDashboardScreen> createState() => _FamilyDashboardScreenState();
}

class _FamilyDashboardScreenState extends State<FamilyDashboardScreen> {
  late List<SeniorProfileModel> _seniorProfiles;
  int _activeSeniorIndex = 0;
  bool _hasConsent = true;
  late final HealthApiService _apiService = widget.apiService ?? HealthApiService();

  List<HealthDocumentModel> _sharedDocuments = [];
  bool _isLoadingSharedDocs = false;
  bool _isLoadingOverview = false;
  String? _overviewError;

  Map<String, dynamic>? _familyOverview;
  List<Map<String, dynamic>> _familyPhotos = [];
  List<Map<String, dynamic>> _familyNotes = [];

  String _formatIsoLocal(String? rawIso) {
    if (rawIso == null || rawIso.isEmpty) return '';
    final dt = DateTime.tryParse(rawIso)?.toLocal();
    if (dt == null) return rawIso;
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/${dt.year} $h:$min';
  }

  void _applyOverviewToActiveSenior(Map<String, dynamic> data, String targetId) {
    final idx = _seniorProfiles.indexWhere((s) => s.id == targetId);
    final updateIdx = idx >= 0 ? idx : _activeSeniorIndex;
    if (updateIdx < 0 || updateIdx >= _seniorProfiles.length) return;

    final current = _seniorProfiles[updateIdx];
    final consent = data['has_health_consent'] != false;
    final seniorInfo = data['senior'] as Map<String, dynamic>?;
    final vitals = data['latest_vitals'] as Map<String, dynamic>?;
    final adherence = data['adherence_today'] as Map<String, dynamic>?;
    final nextAppt = data['next_appointment'] as Map<String, dynamic>?;
    final nextShift = data['next_caregiver_shift'] as Map<String, dynamic>?;
    final rawActivities = data['recent_activities'] as List? ?? const [];

    final sys = vitals?['vital_bp_systolic'];
    final dia = vitals?['vital_bp_diastolic'];
    final glu = vitals?['vital_blood_glucose'];
    final hr = vitals?['vital_heart_rate'];
    final spo2 = vitals?['vital_oxygen_saturation'];
    final temp = vitals?['vital_temperature'];

    final bpText = (sys != null && dia != null) ? '$sys/$dia mmHg' : 'Not recorded';
    final sugarText = glu != null ? '$glu mg/dL' : 'Not recorded';
    final hrText = hr != null ? '$hr bpm' : 'Not recorded';
    final spo2Text = spo2 != null ? '$spo2%' : 'Not recorded';
    final tempText = temp != null ? '$temp °F' : 'Not recorded';
    final recordedAt = _formatIsoLocal(vitals?['recorded_at']?.toString());

    final nextApptText = nextAppt != null
        ? 'Dr. ${nextAppt['doctor_name'] ?? 'Doctor'} (${nextAppt['specialization'] ?? 'Clinic'}) • ${_formatIsoLocal(nextAppt['scheduled_time']?.toString())}'
        : 'No upcoming appointments';

    final nextShiftText = nextShift != null
        ? '${nextShift['service_title'] ?? 'Care Shift'} • ${_formatIsoLocal(nextShift['start_datetime']?.toString())} (${(nextShift['status'] ?? 'confirmed').toString().toUpperCase()})'
        : 'No upcoming caregiver shift';

    final activities = rawActivities.whereType<Map<String, dynamic>>().map((a) {
      final t = a['title']?.toString() ?? 'Activity';
      final desc = a['description']?.toString() ?? '';
      final when = _formatIsoLocal(a['created_at']?.toString());
      final summary = desc.isNotEmpty ? '$t — $desc' : t;
      return when.isNotEmpty ? '$summary ($when)' : summary;
    }).toList();

    final wellbeing = !consent
        ? 'Health sharing disabled by senior privacy preference'
        : (vitals?['notes']?.toString().isNotEmpty == true
            ? vitals!['notes'].toString()
            : (vitals?['title']?.toString().isNotEmpty == true
                ? '${vitals!['title']}${recordedAt.isNotEmpty ? ' • $recordedAt' : ''}'
                : 'No vitals recorded yet'));

    _hasConsent = consent;
    _seniorProfiles[updateIdx] = current.copyWith(
      name: seniorInfo?['name']?.toString().isNotEmpty == true ? seniorInfo!['name'].toString() : current.name,
      honorific: seniorInfo?['preferred_name']?.toString() ?? current.honorific,
      age: (seniorInfo?['age'] as num?)?.toInt() ?? current.age,
      bloodGroup: seniorInfo?['blood_group']?.toString() ?? current.bloodGroup,
      phoneNumber: seniorInfo?['phone_number']?.toString() ?? current.phoneNumber,
      currentMood: consent ? 'Live PostgreSQL Sync' : 'Privacy Restricted',
      dailyWellbeingStatus: wellbeing,
      bloodPressure: bpText,
      bloodSugar: sugarText,
      heartRate: hrText,
      oxygenLevel: spo2Text,
      temperature: tempText,
      vitalsRecordedAt: recordedAt,
      medicinesTakenToday: (adherence?['taken_medicines'] as num?)?.toInt() ?? 0,
      totalMedicinesToday: (adherence?['total_medicines'] as num?)?.toInt() ?? 0,
      missedMedicinesToday: (adherence?['missed_medicines'] as num?)?.toInt() ?? 0,
      nextAppointment: nextApptText,
      nextCaregiverShift: nextShiftText,
      assignedCaregiverName: nextShift?['caregiver_name']?.toString() ?? 'Not assigned',
      assignedCaregiverPhone: nextShift?['caregiver_phone']?.toString() ?? '--',
      recentActivities: activities,
      hasSharedHealthConsent: consent,
    );
  }

  @override
  void initState() {
    super.initState();
    _seniorProfiles = [SeniorProfileModel.empty()];
    _loadAllData();
  }

  String get _activeSeniorId {
    if (_seniorProfiles.isEmpty) return 'me';
    final id = _seniorProfiles[_activeSeniorIndex].id;
    return id.isNotEmpty ? id : 'me';
  }

  Future<void> _loadAllData() async {
    await _loadLinkedSeniors();
    await _reloadActiveSeniorData();
  }

  Future<void> _reloadActiveSeniorData() async {
    final targetId = _activeSeniorId;
    await Future.wait([
      _loadSharedDocuments(seniorId: targetId),
      _loadFamilyOverview(seniorId: targetId),
      _loadFamilyPhotos(seniorId: targetId),
      _loadFamilyNotes(seniorId: targetId),
    ]);
  }

  Future<void> _loadLinkedSeniors() async {
    if (!AuthApiService().isAuthenticated) return;
    try {
      final res = await ApiService().getFamilyLinks();
      final raw = res['links'] ?? res['relationships'] ?? res['data'] ?? [];
      if (raw is List && raw.isNotEmpty && mounted) {
        final mapped = raw.whereType<Map<String, dynamic>>().map((r) {
          final sName = r['seniorName']?.toString() ??
              r['senior_name']?.toString() ??
              r['full_name']?.toString() ??
              'Linked Senior';
          final sId = r['seniorId']?.toString() ?? r['senior_id']?.toString() ?? r['id']?.toString() ?? '';
          final sPhone = r['seniorPhone']?.toString() ?? r['senior_phone']?.toString() ?? '';
          return SeniorProfileModel.empty(id: sId, name: sName, phoneNumber: sPhone);
        }).toList();
        if (mapped.isNotEmpty) {
          setState(() {
            _seniorProfiles = mapped;
            if (_activeSeniorIndex >= mapped.length) {
              _activeSeniorIndex = 0;
            }
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _loadSharedDocuments({String? seniorId}) async {
    final targetId = seniorId ?? _activeSeniorId;
    setState(() => _isLoadingSharedDocs = true);
    try {
      final docs = await _apiService.fetchDocuments(familyView: true, seniorId: targetId);
      if (mounted) {
        setState(() {
          _sharedDocuments = docs;
          _isLoadingSharedDocs = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingSharedDocs = false);
    }
  }

  Future<void> _loadFamilyOverview({String? seniorId}) async {
    final targetId = seniorId ?? _activeSeniorId;
    if (mounted) {
      setState(() {
        _isLoadingOverview = true;
        _overviewError = null;
      });
    }
    try {
      final data = await _apiService.fetchFamilyOverview(seniorId: targetId);
      if (mounted) {
        setState(() {
          _familyOverview = data;
          _applyOverviewToActiveSenior(data, targetId);
          _isLoadingOverview = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _overviewError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingOverview = false;
        });
      }
    }
  }

  Future<void> _loadFamilyPhotos({String? seniorId}) async {
    final targetId = seniorId ?? _activeSeniorId;
    try {
      final photos = await _apiService.fetchFamilyPhotos(seniorId: targetId);
      if (mounted) {
        setState(() {
          _familyPhotos = photos;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadFamilyNotes({String? seniorId}) async {
    final targetId = seniorId ?? _activeSeniorId;
    try {
      final notes = await _apiService.fetchFamilyNotes(seniorId: targetId);
      if (mounted) {
        setState(() {
          _familyNotes = notes;
        });
      }
    } catch (_) {}
  }

  void _showPairSeniorModal() {
    final codeController = TextEditingController();
    String selectedRelation = 'Son';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: const Row(
            children: [
              Icon(Icons.qr_code_scanner_rounded, color: AppColors.primaryBlue),
              SizedBox(width: 10),
              Text('Link Senior Profile', style: AppTextStyles.titleMedium),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter the 6-character code (e.g. SC-849201) shown on your elder\'s app to link care accounts:',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: codeController,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'Pairing Code',
                  hintText: 'SC-XXXXXX',
                  prefixIcon: const Icon(Icons.key_rounded, color: AppColors.primaryBlue),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
              const SizedBox(height: 14),
              const Text('Your Relationship:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: selectedRelation,
                decoration: InputDecoration(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                ),
                items: ['Son', 'Daughter', 'Grandchild', 'Spouse', 'Guardian', 'Other']
                    .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setDialogState(() => selectedRelation = val);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final code = codeController.text.trim();
                if (code.isEmpty) return;

                Navigator.pop(ctx);
                try {
                  final res = await _apiService.pairWithSeniorCode(code, relationship: selectedRelation);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res['message'] ?? 'Successfully linked to senior citizen!'),
                        backgroundColor: AppColors.mintGreen,
                      ),
                    );
                    _loadAllData();
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(e.toString().replaceAll('Exception: ', '')),
                        backgroundColor: AppColors.coralRed,
                      ),
                    );
                  }
                }
              },
              child: const Text('Connect'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddPhotoModal() {
    final titleController = TextEditingController(text: 'Family Memory');
    final captionController = TextEditingController();
    PickedDocument? selectedImage;
    bool isUploading = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (bottomCtx, setBottomState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(bottomCtx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.photo_library_rounded, color: AppColors.primaryBlue),
                  const SizedBox(width: 10),
                  Text('Share Photo with Senior', style: AppTextStyles.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Upload a real family photo (JPEG, PNG) to share safely with your senior:',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Photo Title', hintText: 'e.g. Diwali Dinner'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: captionController,
                decoration: const InputDecoration(labelText: 'Caption / Message', hintText: 'e.g. Dadaji we loved your story!'),
                maxLines: 2,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: isUploading
                    ? null
                    : () async {
                        final picked = await pickMedicalDocument();
                        if (picked == null) return;
                        final lower = picked.name.toLowerCase();
                        if (!lower.endsWith('.jpg') &&
                            !lower.endsWith('.jpeg') &&
                            !lower.endsWith('.png') &&
                            !lower.endsWith('.webp')) {
                          if (bottomCtx.mounted) {
                            ScaffoldMessenger.of(bottomCtx).showSnackBar(
                              const SnackBar(
                                content: Text('Please choose a JPEG, PNG, or WebP image file.'),
                                backgroundColor: AppColors.coralRed,
                              ),
                            );
                          }
                          return;
                        }
                        setBottomState(() => selectedImage = picked);
                      },
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(
                  selectedImage != null
                      ? 'Selected: ${selectedImage!.name}'
                      : 'Choose Image File from Device',
                ),
              ),
              const SizedBox(height: 18),
              CustomButton(
                label: 'Upload Photo to Senior\'s Album',
                isLoading: isUploading,
                onPressed: () async {
                  final t = titleController.text.trim();
                  if (t.isEmpty || selectedImage == null) {
                    ScaffoldMessenger.of(bottomCtx).showSnackBar(
                      const SnackBar(
                        content: Text('Please enter a title and choose an image file first.'),
                        backgroundColor: AppColors.coralRed,
                      ),
                    );
                    return;
                  }

                  setBottomState(() => isUploading = true);
                  try {
                    await _apiService.uploadFamilyPhotoFile(
                      seniorId: _activeSeniorId,
                      fileBytes: selectedImage!.bytes,
                      filename: selectedImage!.name,
                      title: t,
                      caption: captionController.text.trim(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Photo uploaded to family album!'),
                          backgroundColor: AppColors.mintGreen,
                        ),
                      );
                      _loadFamilyPhotos(seniorId: _activeSeniorId);
                    }
                  } catch (e) {
                    setBottomState(() => isUploading = false);
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Failed to upload: ${e.toString().replaceFirst('Exception: ', '')}'),
                          backgroundColor: AppColors.coralRed,
                        ),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAddNoteModal() {
    final noteController = TextEditingController();
    final defaultAuthor = AuthApiService().currentUser?.fullName.isNotEmpty == true
        ? AuthApiService().currentUser!.fullName
        : 'Family Member';
    final authorController = TextEditingController(text: defaultAuthor);
    String selectedColor = '#FEF3C7';
    bool isPinned = false;

    final colorOptions = [
      {'name': 'Warm Amber', 'hex': '#FEF3C7', 'color': const Color(0xFFFEF3C7)},
      {'name': 'Soft Mint', 'hex': '#D1FAE5', 'color': const Color(0xFFD1FAE5)},
      {'name': 'Sky Blue', 'hex': '#E0F2FE', 'color': const Color(0xFFE0F2FE)},
      {'name': 'Soft Rose', 'hex': '#FCE7F3', 'color': const Color(0xFFFCE7F3)},
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (bottomCtx, setBottomState) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(bottomCtx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.favorite_rounded, color: AppColors.coralRed),
                  const SizedBox(width: 10),
                  Text('Post Note / Message for Senior', style: AppTextStyles.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Leave a reminder, sweet message, or update for your elder:',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: authorController,
                decoration: const InputDecoration(labelText: 'From', hintText: 'Your Name / Relationship'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteController,
                decoration: const InputDecoration(
                  labelText: 'Message / Care Reminder',
                  hintText: 'e.g. Good morning Dad! Please take your BP med after breakfast.',
                ),
                maxLines: 3,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('Note Color: ', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(width: 8),
                  ...colorOptions.map((c) {
                    final isSel = selectedColor == c['hex'];
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        onTap: () => setBottomState(() => selectedColor = c['hex'] as String),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: c['color'] as Color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSel ? AppColors.navy : Colors.grey.shade400,
                              width: isSel ? 2.5 : 1,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
              const SizedBox(height: 10),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: isPinned,
                title: const Text('Pin this note to top of senior\'s board', style: TextStyle(fontSize: 13)),
                onChanged: (val) => setBottomState(() => isPinned = val ?? false),
              ),
              const SizedBox(height: 14),
              CustomButton(
                label: 'Post Care Note',
                onPressed: () async {
                  final content = noteController.text.trim();
                  if (content.isEmpty) return;

                  Navigator.pop(ctx);
                  try {
                    await _apiService.addFamilyNote(
                      seniorId: _activeSeniorId,
                      content: content,
                      authorName: authorController.text.trim().isEmpty ? 'Family' : authorController.text.trim(),
                      colorCode: selectedColor,
                      isPinned: isPinned,
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Care note posted on senior\'s board!'),
                          backgroundColor: AppColors.mintGreen,
                        ),
                      );
                      _loadFamilyNotes(seniorId: _activeSeniorId);
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to post note: $e'), backgroundColor: AppColors.coralRed),
                      );
                    }
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatVisitDateLabel(DateTime d) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${weekdays[d.weekday - 1]}, ${d.day.toString().padLeft(2, '0')} ${months[d.month - 1]} ${d.year}';
  }

  static String _formatIsoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _format24hTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _format12hTime(TimeOfDay t) {
    final hour12 = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final period = t.period == DayPeriod.am ? 'AM' : 'PM';
    return '${hour12.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} $period';
  }

  void _showScheduleVisitModal() {
    final now = DateTime.now();
    DateTime selectedDate = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    TimeOfDay startTime = const TimeOfDay(hour: 16, minute: 0);
    TimeOfDay endTime = const TimeOfDay(hour: 18, minute: 0);
    bool notifyFamilyCircle = true;
    bool isSaving = false;
    String? validationError;
    final noteController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          final seniorName = _seniorProfiles[_activeSeniorIndex].name;
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(modalCtx).viewInsets.bottom + 24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.event_note_rounded, color: AppColors.primaryBlue),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Plan Family Visit for $seniorName',
                          style: AppTextStyles.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(modalCtx),
                        icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Select Date & Time',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.navy),
                  ),
                  const SizedBox(height: 8),
                  InkWell(
                    key: const Key('visit_date_picker_btn'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      final today = DateTime.now();
                      final first = DateTime(today.year, today.month, today.day);
                      final picked = await showDatePicker(
                        context: modalCtx,
                        initialDate: selectedDate.isBefore(first) ? first : selectedDate,
                        firstDate: first,
                        lastDate: first.add(const Duration(days: 365)),
                      );
                      if (picked != null) {
                        setModalState(() {
                          selectedDate = picked;
                          validationError = null;
                        });
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.primaryBlue.withAlpha(80)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today_rounded, size: 18, color: AppColors.primaryBlue),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _formatVisitDateLabel(selectedDate),
                              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                            ),
                          ),
                          const Text(
                            'Change',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryBlue),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          key: const Key('visit_start_time_btn'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            final picked = await showTimePicker(
                              context: modalCtx,
                              initialTime: startTime,
                            );
                            if (picked != null) {
                              setModalState(() {
                                startTime = picked;
                                validationError = null;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.cardBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.schedule_rounded, size: 18, color: AppColors.primaryBlue),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('From', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                                      Text(
                                        _format12hTime(startTime),
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          key: const Key('visit_end_time_btn'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            final picked = await showTimePicker(
                              context: modalCtx,
                              initialTime: endTime,
                            );
                            if (picked != null) {
                              setModalState(() {
                                endTime = picked;
                                validationError = null;
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.cardBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.schedule_outlined, size: 18, color: AppColors.warmAmber),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('To', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                                      Text(
                                        _format12hTime(endTime),
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (validationError != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.coralRed.withAlpha(20),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.coralRed.withAlpha(90)),
                      ),
                      child: Text(
                        validationError!,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.coralRed),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('visit_notes_field'),
                    controller: noteController,
                    decoration: const InputDecoration(
                      labelText: 'Visit Notes / Items to Bring (Optional)',
                      hintText: 'e.g., Bringing medicines, fruits, or taking for an evening walk',
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: notifyFamilyCircle,
                    activeTrackColor: AppColors.mintGreen,
                    onChanged: isSaving
                        ? null
                        : (val) => setModalState(() => notifyFamilyCircle = val),
                    title: const Text(
                      'Notify senior & family circle',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                    ),
                    subtitle: const Text(
                      'Sends an alert and pins this schedule on the board',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 12),
                  CustomButton(
                    label: isSaving ? 'Saving Visit...' : 'Save & Notify Family',
                    isLoading: isSaving,
                    onPressed: isSaving
                        ? () {}
                        : () async {
                            final startMinutes = startTime.hour * 60 + startTime.minute;
                            final endMinutes = endTime.hour * 60 + endTime.minute;
                            if (endMinutes <= startMinutes) {
                              setModalState(() {
                                validationError = 'End time must be after start time.';
                              });
                              return;
                            }
                            final nowLocal = DateTime.now();
                            final startDateTime = DateTime(
                              selectedDate.year,
                              selectedDate.month,
                              selectedDate.day,
                              startTime.hour,
                              startTime.minute,
                            );
                            if (startDateTime.isBefore(nowLocal.subtract(const Duration(minutes: 1)))) {
                              setModalState(() {
                                validationError = 'Selected date and start time cannot be in the past.';
                              });
                              return;
                            }

                            setModalState(() {
                              isSaving = true;
                              validationError = null;
                            });

                            final dateLabel = _formatVisitDateLabel(selectedDate);
                            final startLabel = _format12hTime(startTime);
                            final endLabel = _format12hTime(endTime);
                            final planNote = noteController.text.trim();
                            final msgText = planNote.isNotEmpty
                                ? 'Family Visit: $dateLabel • $startLabel - $endLabel\nNotes: $planNote'
                                : 'Family Visit: $dateLabel • $startLabel - $endLabel';
                            final authorName = AuthApiService().currentUser?.fullName.isNotEmpty == true
                                ? AuthApiService().currentUser!.fullName
                                : 'Family Member';

                            try {
                              await _apiService.addFamilyNote(
                                seniorId: _activeSeniorId,
                                content: msgText,
                                authorName: authorName,
                                colorCode: '#FFF7ED',
                                isPinned: true,
                                notifyFamily: notifyFamilyCircle,
                                eventType: 'family_visit_planned',
                                visitDate: _formatIsoDate(selectedDate),
                                startTime: _format24hTime(startTime),
                                endTime: _format24hTime(endTime),
                              );
                              if (modalCtx.mounted) Navigator.pop(modalCtx);
                              await _loadFamilyNotes(seniorId: _activeSeniorId);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      notifyFamilyCircle
                                          ? 'Visit scheduled for $dateLabel ($startLabel - $endLabel) and family notified!'
                                          : 'Visit scheduled for $dateLabel ($startLabel - $endLabel)!',
                                    ),
                                    backgroundColor: AppColors.mintGreen,
                                  ),
                                );
                              }
                            } catch (e) {
                              if (modalCtx.mounted) {
                                setModalState(() {
                                  isSaving = false;
                                  validationError = e.toString().replaceFirst('Exception: ', '');
                                });
                              }
                            }
                          },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final senior = _seniorProfiles[_activeSeniorIndex];
    final activeSos = _familyOverview?['active_emergency'];
    final bool hasActiveSos = activeSos != null && activeSos['has_active_sos'] == true;

    final adherenceData = _familyOverview?['adherence_today'];
    final int takenMeds = adherenceData?['taken_medicines'] ?? senior.medicinesTakenToday;
    final int totalMeds = adherenceData?['total_medicines'] ?? senior.totalMedicinesToday;
    final double adherenceFraction = totalMeds > 0 ? (takenMeds / totalMeds).clamp(0.0, 1.0) : 1.0;
    final List liveMeds = _familyOverview?['medicines'] as List? ?? [];

    final guardName = AuthApiService().currentUser?.fullName.isNotEmpty == true
        ? AuthApiService().currentUser!.fullName
        : 'Family Guardian';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Family Guardian Portal', style: AppTextStyles.titleLarge),
            Text(
              '$guardName • ${_seniorProfiles.where((s) => s.id.isNotEmpty).length} Linked Senior(s)',
              style: const TextStyle(fontSize: 12, color: AppColors.familyRole, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_none_rounded, color: AppColors.primaryBlue),
            tooltip: 'Notifications & Activity',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const NotificationsActivityScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_rounded, color: AppColors.primaryBlue),
            tooltip: 'Link with Senior Code',
            onPressed: _showPairSeniorModal,
          ),
          if (canSwitchPersona())
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded, color: AppColors.navy),
              tooltip: 'Switch Role',
              onPressed: () => _showRoleSwitchDialog(context),
            ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.navy),
            onPressed: () => performSignOut(context, initialRole: UserRole.family),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAllData,
        child: Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // MULTI-SENIOR PROFILES SELECTOR
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Select Senior Citizen Profile:',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.navy,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: _showPairSeniorModal,
                          icon: const Icon(Icons.add_link_rounded, size: 16),
                          label: const Text('+ Pair Senior', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Multi-senior profile toggle cards
                    Row(
                      children: List.generate(_seniorProfiles.length, (idx) {
                        final item = _seniorProfiles[idx];
                        final isSelected = _activeSeniorIndex == idx;

                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: idx < _seniorProfiles.length - 1 ? 10 : 0),
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _activeSeniorIndex = idx;
                                });
                                _reloadActiveSeniorData();
                              },
                              borderRadius: BorderRadius.circular(20),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isSelected ? Colors.white : Colors.white.withAlpha(180),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: isSelected ? AppColors.familyRole : AppColors.cardBorder,
                                    width: isSelected ? 2.2 : 1.0,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: isSelected ? AppColors.familyRole.withAlpha(40) : Colors.black.withAlpha(6),
                                      blurRadius: isSelected ? 10 : 4,
                                    ),
                                  ],
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 22,
                                      backgroundImage: AssetImage(item.photoAsset),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.honorific.isNotEmpty ? '${item.name} (${item.honorific})' : item.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                              fontSize: 13.5,
                                              color: AppColors.navy,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Age ${item.age} • ${item.bloodGroup}',
                                            style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),

                    const SizedBox(height: 20),

                    // EMERGENCY STATUS BANNER (ITEM 29)
                    if (hasActiveSos)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.coralLight,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppColors.coralRed, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.coralRed.withOpacity(0.2),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: const BoxDecoration(
                                    color: AppColors.coralRed,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.emergency_rounded, color: Colors.white, size: 24),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'EMERGENCY SOS ACTIVE: ${senior.name}!',
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.coralRed,
                                        ),
                                      ),
                                      Text(
                                        'Triggered at: ${activeSos['triggered_at'] ?? 'Moments ago'}',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF7A1515)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.location_on_rounded, color: AppColors.coralRed, size: 18),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      activeSos['address'] != null
                                          ? 'Approx: ${activeSos['address']}'
                                          : (activeSos['latitude'] != null && activeSos['longitude'] != null
                                              ? 'GPS: ${activeSos['latitude']}, ${activeSos['longitude']}'
                                              : 'GPS location unavailable'),
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.navy),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () {
                                      ExternalActionHelper.launchMapsDirections(
                                        context,
                                        latitude: (activeSos['latitude'] as num?)?.toDouble(),
                                        longitude: (activeSos['longitude'] as num?)?.toDouble(),
                                        address: activeSos['address']?.toString(),
                                        label: '${senior.name} SOS Location',
                                      );
                                    },
                                    icon: const Icon(Icons.directions_rounded, size: 16, color: AppColors.coralRed),
                                    label: const Text('Map', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.coralRed)),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.coralRed,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                    onPressed: () {
                                      ExternalActionHelper.launchPhoneCall(
                                        context,
                                        senior.phoneNumber.isNotEmpty
                                            ? senior.phoneNumber
                                            : _familyOverview?['senior']?['phone_number']?.toString(),
                                        contactName: senior.name,
                                      );
                                    },
                                    icon: const Icon(Icons.call, size: 18),
                                    label: const Text('Call Senior', style: TextStyle(fontWeight: FontWeight.w800)),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      side: const BorderSide(color: AppColors.coralRed, width: 1.5),
                                      foregroundColor: AppColors.coralRed,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                    onPressed: () {
                                      ExternalActionHelper.launchPhoneCall(
                                        context,
                                        '112',
                                        contactName: 'Emergency Helpline 112',
                                      );
                                    },
                                    icon: const Icon(Icons.local_hospital_rounded, size: 18),
                                    label: const Text('Call 112 / 108', style: TextStyle(fontWeight: FontWeight.w800)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.mintBg,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.mintGreen.withAlpha(80)),
                        ),
                        child: const Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: AppColors.mintGreen,
                              child: Icon(Icons.shield_rounded, color: Colors.white, size: 20),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Emergency Status: All Clear',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF134E2C),
                                    ),
                                  ),
                                  Text(
                                    'No SOS alerts active. Smart safety net & heart monitors reporting safe.',
                                    style: TextStyle(fontSize: 12, color: Color(0xFF206A40)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(height: 20),

                    // TODAY'S WELL-BEING & VITALS OVERVIEW
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 8),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '${senior.name}\'s Vitals Overview',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => WalkingHistoryScreen(seniorId: senior.id),
                                    ),
                                  );
                                },
                                child: const Text('Walking History', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF8B5CF6))),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => SeniorHealthDetailScreen(senior: senior),
                                    ),
                                  );
                                },
                                child: const Text('Full History', style: TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (_isLoadingOverview)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 16),
                              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                            )
                          else if (_overviewError != null)
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.coralLight,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.error_outline_rounded, color: AppColors.coralRed, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(_overviewError!, style: const TextStyle(fontSize: 12, color: AppColors.navy))),
                                  TextButton(onPressed: () => _loadFamilyOverview(seniorId: _activeSeniorId), child: const Text('Retry')),
                                ],
                              ),
                            )
                          else ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    _hasConsent ? Icons.sentiment_satisfied_alt_rounded : Icons.lock_outline_rounded,
                                    color: _hasConsent ? AppColors.mintGreen : AppColors.warmAmber,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      senior.dailyWellbeingStatus,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.navy),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_hasConsent) ...[
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Blood Pressure',
                                      value: senior.bloodPressure,
                                      icon: Icons.favorite_rounded,
                                      color: const Color(0xFFFF5D7D),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Blood Glucose',
                                      value: senior.bloodSugar,
                                      icon: Icons.water_drop_rounded,
                                      color: const Color(0xFF3B82F6),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Heart Pulse',
                                      value: senior.heartRate,
                                      icon: Icons.speed_rounded,
                                      color: const Color(0xFF10B981),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Oxygen SpO2',
                                      value: senior.oxygenLevel,
                                      icon: Icons.air_rounded,
                                      color: const Color(0xFF06B6D4),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Body Temp',
                                      value: senior.temperature,
                                      icon: Icons.thermostat_rounded,
                                      color: const Color(0xFFF59E0B),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Last Reading',
                                      value: senior.vitalsRecordedAt.isNotEmpty ? senior.vitalsRecordedAt : 'Not recorded',
                                      icon: Icons.access_time_rounded,
                                      color: AppColors.primaryBlue,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildMetricBadge(
                                      title: 'Steps Walked',
                                      value: '${senior.currentSteps} / ${senior.dailyStepsGoal}',
                                      icon: Icons.directions_walk_rounded,
                                      color: const Color(0xFF8B5CF6),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // MEDICINE ADHERENCE UPDATES (ITEM 28)
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Expanded(
                                child: Row(
                                  children: [
                                    Icon(Icons.medication_rounded, color: AppColors.primaryBlue),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Medicine Adherence',
                                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (adherenceData?['missed_medicines'] ?? 0) > 0
                                      ? AppColors.coralLight
                                      : AppColors.mintBg,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  (adherenceData?['missed_medicines'] ?? 0) > 0
                                      ? '$takenMeds/$totalMeds Taken • ${adherenceData?['missed_medicines']} Missed'
                                      : '$takenMeds of $totalMeds Taken',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: (adherenceData?['missed_medicines'] ?? 0) > 0
                                        ? AppColors.coralRed
                                        : AppColors.mintGreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: adherenceFraction,
                              minHeight: 10,
                              backgroundColor: AppColors.background,
                              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.mintGreen),
                            ),
                          ),
                          const SizedBox(height: 14),

                          if (liveMeds.isNotEmpty)
                            ...liveMeds.map((med) {
                              final isTaken = med['is_taken'] == true;
                              final isMissed = med['is_missed'] == true;
                              final isSkipped = med['is_skipped'] == true;
                              final needsRefill = med['needs_refill'] == true;
                              final name = med['name'] ?? 'Medicine';
                              final dose = med['dosage'] ?? '';
                              final time = med['time'] ?? '08:00 AM';
                              final remaining = med['remaining_quantity'] ?? 0;

                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Icon(
                                      isTaken
                                          ? Icons.check_circle_rounded
                                          : (isMissed ? Icons.warning_rounded : Icons.schedule_rounded),
                                      color: isTaken
                                          ? AppColors.mintGreen
                                          : (isMissed ? AppColors.coralRed : AppColors.warmAmber),
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Text(
                                                '$name ($dose)',
                                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                                              ),
                                              if (needsRefill) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: AppColors.coralLight,
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    'Refill ($remaining left)',
                                                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AppColors.coralRed),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          Text(
                                            isTaken
                                                ? 'Taken today'
                                                : (isMissed
                                                    ? 'Missed dose ($time)'
                                                    : (isSkipped
                                                        ? 'Skipped today ($time)'
                                                        : 'Scheduled for $time (Pending)')),
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isTaken
                                                  ? AppColors.mintGreen
                                                  : (isMissed ? AppColors.coralRed : AppColors.textSecondary),
                                              fontWeight: (isTaken || isMissed) ? FontWeight.w600 : FontWeight.normal,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            })
                          else
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'No active medication schedules synced for today.',
                                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                              ),
                            ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // UPCOMING DOCTOR APPOINTMENTS & CARE SCHEDULES
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.event_note_rounded, color: AppColors.primaryBlue),
                              SizedBox(width: 8),
                              Text(
                                'Upcoming Appointments & Care Shifts',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const CircleAvatar(
                              backgroundColor: AppColors.softLavenderBg,
                              child: Icon(Icons.local_hospital_rounded, color: AppColors.softLavender, size: 20),
                            ),
                            title: const Text('Next Doctor Appointment', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.navy)),
                            subtitle: Text(senior.nextAppointment, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                          ),
                          const Divider(height: 12),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const CircleAvatar(
                              backgroundColor: AppColors.warmAmberBg,
                              child: Icon(Icons.schedule_rounded, color: AppColors.warmAmber, size: 20),
                            ),
                            title: const Text('Next Caregiver Shift', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.navy)),
                            subtitle: Text(senior.nextCaregiverShift, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // FAMILY MEMORY ALBUM / PHOTOS (ITEM 30)
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    const Icon(Icons.photo_library_rounded, color: AppColors.primaryBlue),
                                    const SizedBox(width: 8),
                                    const Flexible(
                                      child: Text(
                                        'Family Memory Album',
                                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '(${_familyPhotos.length})',
                                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontWeight: FontWeight.w700),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primaryBlue,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 36),
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: _showAddPhotoModal,
                                icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
                                label: const Text('Add Photo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Comfort your elder with cheerful memories shown directly on their app.',
                            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 14),

                          if (_familyPhotos.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                children: [
                                  const Icon(Icons.photo_album_outlined, color: AppColors.textLight),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'No photos shared yet. Tap "+ Add Photo" to post the first memory!',
                                      style: AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            SizedBox(
                              height: 175,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: _familyPhotos.length,
                                separatorBuilder: (_, __) => const SizedBox(width: 14),
                                itemBuilder: (ctx, i) {
                                  final p = _familyPhotos[i];
                                  final url = _apiService.getAuthenticatedPhotoUrl(p);
                                  final title = p['title'] ?? 'Family Memory';
                                  final caption = p['caption'] ?? '';
                                  final photoId = p['id'] ?? '';

                                  return Container(
                                    width: 160,
                                    decoration: BoxDecoration(
                                      color: AppColors.background,
                                      borderRadius: BorderRadius.circular(16),
                                      border: Border.all(color: AppColors.cardBorder),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Stack(
                                          children: [
                                            ClipRRect(
                                              borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                                              child: Image.network(
                                                url,
                                                height: 100,
                                                width: double.infinity,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => Container(
                                                  height: 100,
                                                  color: AppColors.primaryLight,
                                                  child: const Center(
                                                    child: Icon(Icons.image_rounded, color: AppColors.primaryBlue, size: 36),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            Positioned(
                                              right: 4,
                                              top: 4,
                                              child: InkWell(
                                                onTap: () async {
                                                  if (photoId.isNotEmpty) {
                                                    try {
                                                      await _apiService.deleteFamilyPhoto(photoId, seniorId: _activeSeniorId);
                                                      await _loadFamilyPhotos(seniorId: _activeSeniorId);
                                                    } catch (e) {
                                                      if (mounted) {
                                                        ScaffoldMessenger.of(context).showSnackBar(
                                                          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                                                        );
                                                      }
                                                    }
                                                  }
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets.all(4),
                                                  decoration: const BoxDecoration(
                                                    color: Colors.black54,
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 14),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                                              ),
                                              if (caption.isNotEmpty)
                                                Text(
                                                  caption,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // FAMILY CARE NOTES & MESSAGES BULLETIN (ITEM 31)
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    const Icon(Icons.favorite_rounded, color: AppColors.coralRed),
                                    const SizedBox(width: 8),
                                    const Flexible(
                                      child: Text(
                                        'Care Notes & Messages',
                                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '(${_familyNotes.length})',
                                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontWeight: FontWeight.w700),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.warmAmber,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(0, 36),
                                  padding: const EdgeInsets.symmetric(horizontal: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: _showAddNoteModal,
                                icon: const Icon(Icons.post_add_rounded, size: 16),
                                label: const Text('Post Note', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Leave loving notes, check-ins, or daily medication reminders.',
                            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 14),

                          if (_familyNotes.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'No notes posted yet. Tap "+ Post Note" to leave a warm message for senior.',
                                style: AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
                              ),
                            )
                          else
                            ..._familyNotes.map((n) {
                              final author = n['author_name'] ?? 'Family';
                              final content = n['content'] ?? '';
                              final isPinned = n['is_pinned'] == true;
                              final noteId = n['id'] ?? '';
                              final hexStr = n['color_code'] as String? ?? '#FEF3C7';
                              Color cardColor = const Color(0xFFFEF3C7);
                              try {
                                cardColor = Color(int.parse(hexStr.replaceFirst('#', '0xFF')));
                              } catch (_) {}

                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: cardColor,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isPinned ? AppColors.warmAmber : Colors.transparent,
                                    width: isPinned ? 1.5 : 0.5,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (isPinned)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 8, top: 2),
                                        child: Icon(Icons.push_pin_rounded, size: 16, color: AppColors.warmAmber),
                                      ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            content,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.navy),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '— $author',
                                            style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Color(0xFF555555)),
                                          ),
                                        ],
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () async {
                                        if (noteId.isNotEmpty) {
                                          try {
                                            await _apiService.deleteFamilyNote(noteId, seniorId: _activeSeniorId);
                                            await _loadFamilyNotes(seniorId: _activeSeniorId);
                                          } catch (e) {
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                                              );
                                            }
                                          }
                                        }
                                      },
                                      child: const Padding(
                                        padding: EdgeInsets.all(4),
                                        child: Icon(Icons.close_rounded, size: 16, color: Colors.black45),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // ASSIGNED CAREGIVER STATUS & BOOKING
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Assigned Caregiver & Visit Status',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: AppColors.warmAmberBg,
                                child: const Icon(Icons.volunteer_activism_rounded, color: AppColors.warmAmber),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      senior.assignedCaregiverName,
                                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                                    ),
                                    Text(
                                      senior.nextCaregiverShift,
                                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.phone_rounded, color: AppColors.primaryBlue),
                                onPressed: () {
                                  ExternalActionHelper.launchPhoneCall(
                                    context,
                                    senior.assignedCaregiverPhone,
                                    contactName: senior.assignedCaregiverName,
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // VISIT PLANNING & CALENDAR
                    Builder(
                      builder: (context) {
                        final plannedVisits = _familyNotes.where((n) {
                          final c = (n['content'] ?? '').toString();
                          return c.startsWith('Family Visit:') ||
                              c.startsWith('Family Visit Plan:') ||
                              c.startsWith('Planned Visit');
                        }).toList();

                        return Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: AppColors.backgroundWarm,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: const Color(0xFFF0E4C5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const CircleAvatar(
                                    backgroundColor: AppColors.warmAmber,
                                    child: Icon(Icons.calendar_month_rounded, color: Colors.white),
                                  ),
                                  const SizedBox(width: 14),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Family Visit Planning',
                                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Coordinate family check-ins and personal visits',
                                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.warmAmber,
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size(0, 40),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                    onPressed: _showScheduleVisitModal,
                                    child: const Text('Plan Visit'),
                                  ),
                                ],
                              ),
                              if (plannedVisits.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                ...plannedVisits.take(3).map((visit) {
                                  final vContent = (visit['content'] ?? '').toString();
                                  final vAuthor = (visit['author_name'] ?? 'Family').toString();
                                  final vId = (visit['id'] ?? '').toString();
                                  return Container(
                                    margin: const EdgeInsets.only(top: 8),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: AppColors.warmAmber.withAlpha(90)),
                                    ),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Icon(Icons.event_available_rounded, size: 18, color: AppColors.warmAmber),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                vContent,
                                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.navy),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                'Planned by $vAuthor',
                                                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (vId.isNotEmpty)
                                          IconButton(
                                            tooltip: 'Cancel Visit',
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                            icon: const Icon(Icons.close_rounded, size: 18, color: Colors.black45),
                                            onPressed: () async {
                                              try {
                                                await _apiService.deleteFamilyNote(vId, seniorId: _activeSeniorId);
                                                await _loadFamilyNotes(seniorId: _activeSeniorId);
                                              } catch (e) {
                                                if (mounted) {
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text(e.toString().replaceFirst('Exception: ', '')),
                                                      backgroundColor: AppColors.coralRed,
                                                    ),
                                                  );
                                                }
                                              }
                                            },
                                          ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                            ],
                          ),
                        );
                      },
                    ),

                    const SizedBox(height: 20),

                    // SHARED HEALTH RECORDS & CONSENT (ITEM 27)
                    Container(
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
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Expanded(
                                child: Row(
                                  children: [
                                    Icon(Icons.lock_person_rounded, color: AppColors.primaryBlue),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Shared Health Records & Consent',
                                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: _hasConsent,
                                activeThumbColor: AppColors.primaryBlue,
                                onChanged: (val) {
                                  setState(() {
                                    _hasConsent = val;
                                  });
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _hasConsent
                                ? 'Senior Consent Active: Authorized family members can view lab results, cardiology reports, and doctor prescriptions.'
                                : 'Consent Paused: Health record access restricted by senior.',
                            style: AppTextStyles.bodySmall,
                          ),
                          if (_hasConsent) ...[
                            const Divider(height: 20),
                            if (_isLoadingSharedDocs)
                              const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(12),
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            else if (_sharedDocuments.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  children: [
                                    const Icon(Icons.info_outline_rounded, size: 18, color: AppColors.textSecondary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'No shared documents yet. When the senior uploads reports and marks them "Family Shared", they will appear here.',
                                        style: AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              ..._sharedDocuments.map(
                                (doc) => Material(
                                  color: Colors.transparent,
                                  child: ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryBlue.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.picture_as_pdf_rounded, color: AppColors.primaryBlue, size: 22),
                                    ),
                                    title: Text(
                                      doc.title,
                                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.navy),
                                    ),
                                    subtitle: Text(
                                      '${doc.documentDate} • ${doc.doctorOrHospital ?? "Medical Report"}',
                                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                    ),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.download_rounded, color: AppColors.primaryBlue),
                                      tooltip: 'Download File',
                                      onPressed: () {
                                        final url = _apiService.getDocumentDownloadUrl(doc.id, seniorId: _activeSeniorId);
                                        openDocumentFile(
                                          url,
                                          filename: doc.suggestedFilename,
                                          context: context,
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // App-wide Voice Navigation & RAM Command trigger
            const Positioned(
              left: 18,
              bottom: 30,
              child: VoiceCommandButton(),
            ),

            // Circular Floating SOS
            const Positioned(
              right: 18,
              bottom: 30,
              child: CircularSOSButton(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricBadge({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
                Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.navy)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showRoleSwitchDialog(BuildContext context) {
    if (!canSwitchPersona()) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Switch Role Persona'),
        content: const Text('Choose a role to test its specific views and features:'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              navigateToProtectedDashboard(
                context,
                targetRole: UserRole.senior,
                replace: true,
                isPersonaSwitch: true,
              );
            },
            child: const Text('Senior Citizen View'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              navigateToProtectedDashboard(
                context,
                targetRole: UserRole.caregiver,
                replace: true,
                isPersonaSwitch: true,
              );
            },
            child: const Text('Caregiver View'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              navigateToProtectedDashboard(
                context,
                targetRole: UserRole.admin,
                replace: true,
                isPersonaSwitch: true,
              );
            },
            child: const Text('Admin Console View'),
          ),
        ],
      ),
    );
  }
}
