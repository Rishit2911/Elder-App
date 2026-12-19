import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/external_action_helper.dart';
import '../../../data/models/family_member_model.dart';
import '../../../data/services/api_service.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../data/services/health_api_service.dart';

class FamilyTab extends StatefulWidget {
  final HealthApiService? apiService;

  const FamilyTab({super.key, this.apiService});

  @override
  State<FamilyTab> createState() => _FamilyTabState();
}

class _FamilyTabState extends State<FamilyTab> {
  late List<FamilyMemberModel> members;
  late List<SeniorProfileModel> seniors;
  int selectedSeniorIndex = 0;

  late final HealthApiService _apiService = widget.apiService ?? HealthApiService();
  String? _pairingCode;
  bool _isLoadingCode = false;
  List<Map<String, dynamic>> _familyNotes = [];
  List<Map<String, dynamic>> _familyPhotos = [];
  bool _isLoadingNotes = false;

  @override
  void initState() {
    super.initState();
    members = [];
    final selfName = AuthApiService().currentUser?.fullName.isNotEmpty == true
        ? AuthApiService().currentUser!.fullName
        : 'My Profile';
    seniors = [SeniorProfileModel.empty(id: AuthApiService().currentUser?.id ?? '', name: selfName)];
    _loadFamilyData();
  }

  Future<void> _loadFamilyData() async {
    if (!AuthApiService().isAuthenticated) return;
    _loadPairingCode();
    _loadFamilyNotes();
    _loadFamilyPhotos();
    _loadFamilyLinks();
  }

  Future<void> _loadFamilyLinks() async {
    try {
      final res = await ApiService().getFamilyLinks();
      final raw = res['links'] ?? res['relationships'] ?? res['data'] ?? [];
      if (raw is List && mounted) {
        setState(() {
          members = raw.whereType<Map<String, dynamic>>().map((r) {
            final name = r['familyName']?.toString() ??
                r['family_member_name']?.toString() ??
                r['full_name']?.toString() ??
                r['relationship']?.toString() ??
                'Family Member';
            final rel = r['relationship']?.toString() ??
                r['relationship_type']?.toString() ??
                'Family';
            return FamilyMemberModel(
              id: r['id']?.toString() ?? '',
              name: name,
              relationship: RelationshipType.other,
              customRelationship: rel,
              phoneNumber: r['familyPhone']?.toString() ??
                  r['phoneNumber']?.toString() ??
                  r['phone_number']?.toString() ??
                  '',
              isPrimaryEmergencyContact: r['isEmergencyContact'] == true || r['is_emergency_contact'] == true,
              connectionStatus: (r['status']?.toString() ?? 'active').toUpperCase(),
            );
          }).toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPairingCode() async {
    setState(() => _isLoadingCode = true);
    try {
      final code = await _apiService.fetchPairingCode();
      if (mounted) {
        setState(() {
          _pairingCode = code;
          _isLoadingCode = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingCode = false);
    }
  }

  Future<void> _loadFamilyNotes() async {
    setState(() => _isLoadingNotes = true);
    try {
      final notes = await _apiService.fetchFamilyNotes();
      if (mounted) {
        setState(() {
          _familyNotes = notes;
          _isLoadingNotes = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingNotes = false);
    }
  }

  Future<void> _loadFamilyPhotos() async {
    try {
      final photos = await _apiService.fetchFamilyPhotos();
      if (mounted) {
        setState(() {
          _familyPhotos = photos;
        });
      }
    } catch (_) {}
  }

  void _showAddEditMemberDialog({FamilyMemberModel? existingMember, int? index}) {
    final nameController = TextEditingController(text: existingMember?.name ?? '');
    final phoneController = TextEditingController(text: existingMember?.phoneNumber ?? '');
    final emailController = TextEditingController(text: existingMember?.email ?? '');
    RelationshipType selectedRel = existingMember?.relationship ?? RelationshipType.son;
    bool isPrimaryEmergency = existingMember?.isPrimaryEmergencyContact ?? false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(
            existingMember == null ? 'Add Family Member' : 'Edit Family Member',
            style: AppTextStyles.titleMedium,
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'Full Name', hintText: 'e.g. Rajesh Sharma'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneController,
                  decoration: const InputDecoration(labelText: 'Contact Number', hintText: '+91 98112 23344'),
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: emailController,
                  decoration: const InputDecoration(labelText: 'Email Address', hintText: 'email@example.com'),
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 16),
                const Text('Relationship:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 6),
                DropdownButtonFormField<RelationshipType>(
                  initialValue: selectedRel,
                  decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
                  items: RelationshipType.values.map((rel) {
                    return DropdownMenuItem(
                      value: rel,
                      child: Text(rel.name.toUpperCase()),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setDialogState(() {
                        selectedRel = val;
                      });
                    }
                  },
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: isPrimaryEmergency,
                  activeColor: AppColors.coralRed,
                  title: const Text('Designate as Primary Emergency Contact', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  onChanged: (val) {
                    setDialogState(() {
                      isPrimaryEmergency = val ?? false;
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
              onPressed: () {
                if (nameController.text.trim().isEmpty) return;

                setState(() {
                  final newMember = FamilyMemberModel(
                    id: existingMember?.id ?? 'fam-${DateTime.now().millisecondsSinceEpoch}',
                    name: nameController.text.trim(),
                    relationship: selectedRel,
                    phoneNumber: phoneController.text.trim(),
                    email: emailController.text.trim(),
                    isPrimaryEmergencyContact: isPrimaryEmergency,
                    connectionStatus: 'Active now',
                  );

                  if (existingMember != null && index != null) {
                    members[index] = newMember;
                  } else {
                    members.add(newMember);
                  }
                });

                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(existingMember == null ? 'Family member added!' : 'Family member updated!'),
                    backgroundColor: AppColors.mintGreen,
                  ),
                );
              },
              child: Text(existingMember == null ? 'Add Member' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteMember(int index) {
    final member = members[index];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Family Member?'),
        content: Text('Are you sure you want to remove ${member.name} from your trusted circle?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.coralRed),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                if (member.id.contains('-')) {
                  await ApiService().revokeFamilyLink(member.id);
                }
                if (!mounted) return;
                setState(() {
                  members.removeAt(index);
                });
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Family member removed.')),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(e.toString().replaceFirst('Exception: ', '')),
                    backgroundColor: AppColors.coralRed,
                  ),
                );
              }
            },
            child: const Text('Remove'),
          ),
        ],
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

  void _showVisitPlannerDialog() {
    final defaultVisitor = AuthApiService().currentUser?.fullName.isNotEmpty == true
        ? AuthApiService().currentUser!.fullName
        : '';
    final visitorController = TextEditingController(text: defaultVisitor);
    final notesController = TextEditingController();
    final now = DateTime.now();
    DateTime selectedDate = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    TimeOfDay startTime = const TimeOfDay(hour: 16, minute: 0);
    TimeOfDay endTime = const TimeOfDay(hour: 18, minute: 0);
    bool isSaving = false;
    String? validationError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dlgCtx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Expanded(
                child: Text('Plan Family Visit', style: AppTextStyles.titleMedium),
              ),
              IconButton(
                tooltip: 'Close',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: () => Navigator.pop(dlgCtx),
                icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: visitorController,
                  decoration: const InputDecoration(
                    labelText: 'Visiting Family Member',
                    hintText: 'Enter visitor name',
                  ),
                ),
                const SizedBox(height: 12),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () async {
                    final today = DateTime.now();
                    final first = DateTime(today.year, today.month, today.day);
                    final picked = await showDatePicker(
                      context: dlgCtx,
                      initialDate: selectedDate.isBefore(first) ? first : selectedDate,
                      firstDate: first,
                      lastDate: first.add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      setDlgState(() {
                        selectedDate = picked;
                        validationError = null;
                      });
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.primaryBlue.withAlpha(80)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded, size: 17, color: AppColors.primaryBlue),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _formatVisitDateLabel(selectedDate),
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy),
                          ),
                        ),
                        const Text('Change', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showTimePicker(context: dlgCtx, initialTime: startTime);
                          if (picked != null) {
                            setDlgState(() {
                              startTime = picked;
                              validationError = null;
                            });
                          }
                        },
                        icon: const Icon(Icons.schedule_rounded, size: 16),
                        label: Text('From ${_format12hTime(startTime)}', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showTimePicker(context: dlgCtx, initialTime: endTime);
                          if (picked != null) {
                            setDlgState(() {
                              endTime = picked;
                              validationError = null;
                            });
                          }
                        },
                        icon: const Icon(Icons.schedule_outlined, size: 16),
                        label: Text('To ${_format12hTime(endTime)}', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesController,
                  decoration: const InputDecoration(
                    labelText: 'Visit Notes / Purpose (Optional)',
                    hintText: 'e.g., Family dinner or evening walk',
                  ),
                  maxLines: 2,
                ),
                if (validationError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    validationError!,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.coralRed),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
              onPressed: isSaving
                  ? null
                  : () async {
                      final startMinutes = startTime.hour * 60 + startTime.minute;
                      final endMinutes = endTime.hour * 60 + endTime.minute;
                      if (endMinutes <= startMinutes) {
                        setDlgState(() => validationError = 'End time must be after start time.');
                        return;
                      }
                      final nowLocal = DateTime.now();
                      final startDt = DateTime(
                        selectedDate.year,
                        selectedDate.month,
                        selectedDate.day,
                        startTime.hour,
                        startTime.minute,
                      );
                      if (startDt.isBefore(nowLocal.subtract(const Duration(minutes: 1)))) {
                        setDlgState(() => validationError = 'Selected date and start time cannot be in the past.');
                        return;
                      }

                      setDlgState(() {
                        isSaving = true;
                        validationError = null;
                      });

                      final visitor = visitorController.text.trim().isNotEmpty
                          ? visitorController.text.trim()
                          : 'Family Member';
                      final note = notesController.text.trim();
                      final dateLabel = _formatVisitDateLabel(selectedDate);
                      final startLabel = _format12hTime(startTime);
                      final endLabel = _format12hTime(endTime);
                      final content = note.isNotEmpty
                          ? 'Family Visit ($visitor): $dateLabel • $startLabel - $endLabel\nNotes: $note'
                          : 'Family Visit ($visitor): $dateLabel • $startLabel - $endLabel';

                      try {
                        await _apiService.addFamilyNote(
                          content: content,
                          authorName: visitor,
                          authorRole: 'Family',
                          colorCode: '#FFF7ED',
                          isPinned: true,
                          notifyFamily: true,
                          eventType: 'family_visit_planned',
                          visitDate: _formatIsoDate(selectedDate),
                          startTime: _format24hTime(startTime),
                          endTime: _format24hTime(endTime),
                        );
                        if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                        await _loadFamilyNotes();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Visit planned for $dateLabel ($startLabel - $endLabel) and family notified!'),
                            backgroundColor: AppColors.mintGreen,
                          ),
                        );
                      } catch (e) {
                        if (dlgCtx.mounted) {
                          setDlgState(() {
                            isSaving = false;
                            validationError = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      }
                    },
              child: Text(isSaving ? 'Saving...' : 'Confirm Visit'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeSenior = seniors[selectedSeniorIndex];

    return RefreshIndicator(
      onRefresh: _loadFamilyData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 110),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header with Add Button
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My Family',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: AppColors.navy,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Connected loved ones & shared care',
                      style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                    ),
                  ],
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(120, 42),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: () => _showAddEditMemberDialog(),
                  icon: const Icon(Icons.person_add_rounded, size: 18),
                  label: const Text('Add Member', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ),
              ],
            ),

            const SizedBox(height: 18),

            // SENIOR'S 6-DIGIT PAIRING CODE CARD (ITEM 26)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1E3A8A), Color(0xFF2563EB)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF1E3A8A).withOpacity(0.3),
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
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.qr_code_2_rounded, color: Colors.white, size: 26),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Connect Your Family',
                              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'Share this code so your family can care for you',
                              style: TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'YOUR PAIRING CODE',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.textSecondary, letterSpacing: 1.1),
                            ),
                            const SizedBox(height: 2),
                            _isLoadingCode
                                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                : Text(
                                    _pairingCode ?? 'Unavailable',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: AppColors.navy,
                                      letterSpacing: 2.0,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                          ],
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryBlue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          ),
                          onPressed: _pairingCode == null
                              ? _loadPairingCode
                              : () {
                                  final code = _pairingCode!;
                                  Clipboard.setData(ClipboardData(text: code));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Pairing code $code copied to clipboard!'),
                                      backgroundColor: AppColors.mintGreen,
                                    ),
                                  );
                                },
                          icon: Icon(_pairingCode == null ? Icons.refresh_rounded : Icons.copy_rounded, size: 16),
                          label: Text(
                            _pairingCode == null ? 'Retry Code' : 'Copy Code',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // LOVE MESSAGES & NOTES FROM FAMILY (ITEM 31)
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
                      Row(
                        children: [
                          const Icon(Icons.favorite_rounded, color: AppColors.coralRed),
                          const SizedBox(width: 8),
                          const Text(
                            'Messages from Family',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '(${_familyNotes.length})',
                            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.primaryBlue),
                        onPressed: _loadFamilyNotes,
                        tooltip: 'Refresh messages',
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Notes, reminders, and love left for you by your family:',
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),

                  if (_isLoadingNotes)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else if (_familyNotes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No messages yet. Notes from family will appear right here!',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    )
                  else
                    ..._familyNotes.map((n) {
                      final author = n['author_name'] ?? 'Family';
                      final content = n['content'] ?? '';
                      final isPinned = n['is_pinned'] == true;
                      final hexStr = n['color_code'] as String? ?? '#FEF3C7';
                      Color cardColor = const Color(0xFFFEF3C7);
                      try {
                        cardColor = Color(int.parse(hexStr.replaceFirst('#', '0xFF')));
                      } catch (_) {}

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(16),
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
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.navy),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'With love, $author',
                                    style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Color(0xFF444444), fontWeight: FontWeight.w700),
                                  ),
                                ],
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

            // FAMILY PHOTO ALBUM / MEMORIES (ITEM 30)
            if (_familyPhotos.isNotEmpty) ...[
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
                      children: [
                        const Icon(Icons.photo_library_rounded, color: AppColors.primaryBlue),
                        const SizedBox(width: 8),
                        const Text(
                          'Family Memory Album',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '(${_familyPhotos.length})',
                          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Cherished memories shared by your loved ones:',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 160,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _familyPhotos.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 12),
                        itemBuilder: (ctx, i) {
                          final p = _familyPhotos[i];
                          final url = _apiService.getAuthenticatedPhotoUrl(p);
                          final title = p['title'] ?? 'Family Memory';
                          final caption = p['caption'] ?? '';

                          return Container(
                            width: 150,
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.cardBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                                  child: Image.network(
                                    url,
                                    height: 95,
                                    width: double.infinity,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      height: 95,
                                      color: AppColors.primaryLight,
                                      child: const Center(
                                        child: Icon(Icons.image_rounded, color: AppColors.primaryBlue, size: 32),
                                      ),
                                    ),
                                  ),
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
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.navy),
                                      ),
                                      if (caption.isNotEmpty)
                                        Text(
                                          caption,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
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
            ],

            // SENIOR PROFILES SELECTOR
            const Text(
              'Family Senior Profiles',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
              ),
            ),
            const SizedBox(height: 10),

            Row(
              children: List.generate(seniors.length, (idx) {
                final sen = seniors[idx];
                final isSel = selectedSeniorIndex == idx;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: idx < seniors.length - 1 ? 10 : 0),
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          selectedSeniorIndex = idx;
                        });
                      },
                      borderRadius: BorderRadius.circular(18),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSel ? AppColors.primaryLight : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isSel ? AppColors.primaryBlue : AppColors.cardBorder,
                            width: isSel ? 2.0 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 20,
                              backgroundImage: AssetImage(sen.photoAsset),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    sen.honorific.isNotEmpty ? '${sen.name} (${sen.honorific})' : sen.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                                      fontSize: 13,
                                      color: AppColors.navy,
                                    ),
                                  ),
                                  Text(
                                    'Age ${sen.age} • ${sen.bloodGroup}',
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

            // SELECTED SENIOR HEALTH SUMMARY & STATUS
            Container(
              padding: const EdgeInsets.all(16),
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
                      Text(
                        '${activeSenior.honorific.isNotEmpty ? activeSenior.honorific : activeSenior.name}\'s Today Check-in',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.mintBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          activeSenior.currentMood,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.mintGreen),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    activeSenior.dailyWellbeingStatus,
                    style: AppTextStyles.bodySmall,
                  ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildQuickStat('BP', activeSenior.bloodPressure),
                      _buildQuickStat('Sugar', activeSenior.bloodSugar),
                      _buildQuickStat('Pulse', activeSenior.heartRate),
                      _buildQuickStat('Meds Taken', '${activeSenior.medicinesTakenToday}/${activeSenior.totalMedicinesToday}'),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // VISIT PLANNER BANNER
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.backgroundWarm,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFF0E4C5)),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    backgroundColor: AppColors.warmAmber,
                    child: Icon(Icons.event_available_rounded, color: Colors.white),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Family Visit Planner',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _familyNotes.isNotEmpty
                              ? '${_familyNotes.length} shared care note(s) synced'
                              : 'Coordinate upcoming visits with your linked family members',
                          style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _showVisitPlannerDialog,
                    child: const Text('Update', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // FAMILY MEMBERS LIST CARDS
            const Text(
              'Trusted Family Members',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.navy,
              ),
            ),
            const SizedBox(height: 10),

            ...List.generate(members.length, (index) {
              final member = members[index];
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: member.isPrimaryEmergencyContact
                        ? AppColors.coralRed.withAlpha(100)
                        : AppColors.cardBorder,
                    width: member.isPrimaryEmergencyContact ? 1.5 : 1.0,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(8),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: AppColors.primaryLight,
                          child: Text(
                            member.name.substring(0, 1),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    member.name,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.navy,
                                    ),
                                  ),
                                  if (member.isPrimaryEmergencyContact) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppColors.coralLight,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'Primary SOS',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.coralRed,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${member.relationshipDisplay} • ${member.connectionStatus}',
                                style: AppTextStyles.bodySmall,
                              ),
                              Text(
                                member.phoneNumber,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryBlue,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert_rounded, color: AppColors.textSecondary),
                          onSelected: (val) {
                            if (val == 'edit') {
                              _showAddEditMemberDialog(existingMember: member, index: index);
                            } else if (val == 'delete') {
                              _confirmDeleteMember(index);
                            }
                          },
                          itemBuilder: (ctx) => [
                            const PopupMenuItem(value: 'edit', child: Text('Edit Member')),
                            const PopupMenuItem(value: 'delete', child: Text('Remove Member')),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppColors.primaryBlue),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            onPressed: () {
                              ExternalActionHelper.launchPhoneCall(
                                context,
                                member.phoneNumber,
                                contactName: member.name,
                              );
                            },
                            icon: const Icon(Icons.call_rounded, size: 16),
                            label: const Text('Call', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primaryBlue,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                            onPressed: () {
                              ExternalActionHelper.launchSmsMessage(
                                context,
                                member.phoneNumber,
                                recipientName: member.name,
                                body: 'Hello ${member.name}, checking in from SeniorCare.',
                              );
                            },
                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                            label: const Text('Message', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickStat(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}
