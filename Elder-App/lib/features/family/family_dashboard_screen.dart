import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/file_viewer_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../core/widgets/custom_button.dart';
import '../../data/models/family_member_model.dart';
import '../../data/models/health_record_model.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/app_mock_data.dart';
import '../../data/services/health_api_service.dart';
import '../auth/login_screen.dart';
import '../caregiver/caregiver_dashboard_screen.dart';
import '../senior/senior_dashboard_screen.dart';
import '../admin/admin_dashboard_screen.dart';
import 'senior_health_detail_screen.dart';

class FamilyDashboardScreen extends StatefulWidget {
  const FamilyDashboardScreen({super.key});

  @override
  State<FamilyDashboardScreen> createState() => _FamilyDashboardScreenState();
}

class _FamilyDashboardScreenState extends State<FamilyDashboardScreen> {
  late List<SeniorProfileModel> _seniorProfiles;
  int _activeSeniorIndex = 0;
  bool _hasConsent = true;
  final HealthApiService _apiService = HealthApiService();

  List<HealthDocumentModel> _sharedDocuments = [];
  bool _isLoadingSharedDocs = false;

  Map<String, dynamic>? _familyOverview;
  List<Map<String, dynamic>> _familyPhotos = [];
  List<Map<String, dynamic>> _familyNotes = [];
  bool _isLoadingAll = false;

  @override
  void initState() {
    super.initState();
    _seniorProfiles = List.from(AppMockData.seniorProfiles);
    _loadAllData();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoadingAll = true);
    await Future.wait([
      _loadSharedDocuments(),
      _loadFamilyOverview(),
      _loadFamilyPhotos(),
      _loadFamilyNotes(),
    ]);
    if (mounted) {
      setState(() => _isLoadingAll = false);
    }
  }

  Future<void> _loadSharedDocuments() async {
    setState(() => _isLoadingSharedDocs = true);
    try {
      final docs = await _apiService.fetchDocuments(familyView: true);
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

  Future<void> _loadFamilyOverview() async {
    try {
      final data = await _apiService.fetchFamilyOverview();
      if (mounted) {
        setState(() {
          _familyOverview = data;
        });
      }
    } catch (_) {}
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

  Future<void> _loadFamilyNotes() async {
    try {
      final notes = await _apiService.fetchFamilyNotes();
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
    String selectedUrl = 'https://images.unsplash.com/photo-1511632765486-a01980e01a18?w=800';

    final presetPhotos = [
      {'title': 'Diwali Celebration', 'url': 'https://images.unsplash.com/photo-1511632765486-a01980e01a18?w=800'},
      {'title': 'Garden Picnic', 'url': 'https://images.unsplash.com/photo-1492684223066-81342ee5ff30?w=800'},
      {'title': 'Grandkids Smiling', 'url': 'https://images.unsplash.com/photo-1485546246426-74dc88dec4d9?w=800'},
      {'title': 'Morning Walk', 'url': 'https://images.unsplash.com/photo-1476703993599-0035a21b17a9?w=800'},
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
                  const Icon(Icons.photo_library_rounded, color: AppColors.primaryBlue),
                  const SizedBox(width: 10),
                  Text('Share Photo with Senior', style: AppTextStyles.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Share warm family moments to brighten your elder\'s day:',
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
              const Text('Select Photo Preset:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 8),
              SizedBox(
                height: 70,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: presetPhotos.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (ctx, i) {
                    final p = presetPhotos[i];
                    final isSel = selectedUrl == p['url'];
                    return InkWell(
                      onTap: () {
                        setBottomState(() {
                          selectedUrl = p['url']!;
                          titleController.text = p['title']!;
                        });
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSel ? AppColors.primaryBlue : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: isSel ? AppColors.primaryBlue : Colors.grey.shade300),
                        ),
                        child: Center(
                          child: Text(
                            p['title']!,
                            style: TextStyle(
                              color: isSel ? Colors.white : AppColors.navy,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 18),
              CustomButton(
                label: 'Share Photo to Senior\'s Screen',
                onPressed: () async {
                  final t = titleController.text.trim();
                  if (t.isEmpty) return;

                  Navigator.pop(ctx);
                  try {
                    await _apiService.uploadFamilyPhoto(
                      title: t,
                      imageUrl: selectedUrl,
                      caption: captionController.text.trim(),
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Photo uploaded to family album!'),
                          backgroundColor: AppColors.mintGreen,
                        ),
                      );
                      _loadFamilyPhotos();
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Failed to upload: $e'), backgroundColor: AppColors.coralRed),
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
    final authorController = TextEditingController(text: 'Rajesh (Son)');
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
                      _loadFamilyNotes();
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

  void _showScheduleVisitModal() {
    final noteController = TextEditingController(text: 'Bringing Dadaji\'s favorite Gujarati snacks');
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.event_note_rounded, color: AppColors.primaryBlue),
                const SizedBox(width: 10),
                Text(
                  'Plan Family Visit for ${_seniorProfiles[_activeSeniorIndex].name}',
                  style: AppTextStyles.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Select Date & Time: This Sunday, 04:00 PM - 06:30 PM', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            TextField(
              controller: noteController,
              decoration: const InputDecoration(
                labelText: 'Visit Notes / Items to Bring',
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 18),
            CustomButton(
              label: 'Save & Notify Family',
              onPressed: () {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Visit planned and shared across family devices!'),
                    backgroundColor: AppColors.mintGreen,
                  ),
                );
              },
            ),
          ],
        ),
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

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Family Guardian Portal', style: AppTextStyles.titleLarge),
            Text('Rajesh Sharma (Son) • Monitoring 2 Seniors', style: TextStyle(fontSize: 12, color: AppColors.familyRole, fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_rounded, color: AppColors.primaryBlue),
            tooltip: 'Link with Senior Code',
            onPressed: _showPairSeniorModal,
          ),
          IconButton(
            icon: const Icon(Icons.swap_horiz_rounded, color: AppColors.navy),
            tooltip: 'Switch Role',
            onPressed: () => _showRoleSwitchDialog(context),
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.navy),
            onPressed: () {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const LoginScreen(initialRole: UserRole.family)),
                (route) => false,
              );
            },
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
                        const Text(
                          'Select Senior Citizen Profile:',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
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
                                          : 'GPS: ${activeSos['latitude'] ?? '28.6139'}, ${activeSos['longitude'] ?? '77.2090'}',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.navy),
                                    ),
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
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Calling ${senior.name}...')),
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
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Dialing Emergency Helpline 112 / 108...')),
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
                              Text(
                                '${senior.name}\'s Vitals Overview',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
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
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.sentiment_satisfied_alt_rounded, color: AppColors.mintGreen, size: 20),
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
                              const Row(
                                children: [
                                  Icon(Icons.medication_rounded, color: AppColors.primaryBlue),
                                  SizedBox(width: 8),
                                  Text(
                                    'Medicine Adherence',
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                  ),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppColors.mintBg,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '$takenMeds of $totalMeds Taken',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.mintGreen),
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
                                      isTaken ? Icons.check_circle_rounded : Icons.schedule_rounded,
                                      color: isTaken ? AppColors.mintGreen : AppColors.warmAmber,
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
                                            isTaken ? 'Taken today' : 'Scheduled for $time (Pending)',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isTaken ? AppColors.mintGreen : AppColors.textSecondary,
                                              fontWeight: isTaken ? FontWeight.w600 : FontWeight.normal,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            })
                          else ...[
                            _buildDoseStatusRow('Vitamin D3 (1000 IU)', 'Taken at 08:05 AM', true),
                            const Divider(height: 16),
                            _buildDoseStatusRow('Calcium Citrate (500 mg)', 'Scheduled for 01:30 PM (Pending)', false),
                            const Divider(height: 16),
                            _buildDoseStatusRow('Blood Pressure Med (5 mg)', 'Scheduled for 08:00 PM (Pending)', false),
                          ],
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
                                  final url = p['image_url'] ?? '';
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
                                                    await _apiService.deleteFamilyPhoto(photoId);
                                                    _loadFamilyPhotos();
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
                              Row(
                                children: [
                                  const Icon(Icons.favorite_rounded, color: AppColors.coralRed),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'Care Notes & Messages',
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '(${_familyNotes.length})',
                                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontWeight: FontWeight.w700),
                                  ),
                                ],
                              ),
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
                                          await _apiService.deleteFamilyNote(noteId);
                                          _loadFamilyNotes();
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
                                    const Text(
                                      'Seva Care Agency • Scheduled Visit Today at 02:00 PM',
                                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.phone_rounded, color: AppColors.primaryBlue),
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Calling Caregiver ${senior.assignedCaregiverPhone}...')),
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
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColors.backgroundWarm,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: const Color(0xFFF0E4C5)),
                      ),
                      child: Row(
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
                              const Row(
                                children: [
                                  Icon(Icons.lock_person_rounded, color: AppColors.primaryBlue),
                                  SizedBox(width: 8),
                                  Text(
                                    'Shared Health Records & Consent',
                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                                  ),
                                ],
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
                                        final url = _apiService.getDocumentDownloadUrl(doc.id);
                                        openDocumentFile(url, filename: '${doc.title}.pdf');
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

  Widget _buildDoseStatusRow(String medName, String status, bool isTaken) {
    return Row(
      children: [
        Icon(
          isTaken ? Icons.check_circle_rounded : Icons.schedule_rounded,
          color: isTaken ? AppColors.mintGreen : AppColors.warmAmber,
          size: 18,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(medName, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.navy)),
              Text(status, style: TextStyle(fontSize: 11.5, color: isTaken ? AppColors.mintGreen : AppColors.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }

  void _showRoleSwitchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Switch Role Persona'),
        content: const Text('Choose a role to test its specific views and features:'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const SeniorDashboardScreen()),
              );
            },
            child: const Text('Senior Citizen View'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const CaregiverDashboardScreen()),
              );
            },
            child: const Text('Caregiver View'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const AdminDashboardScreen()),
              );
            },
            child: const Text('Admin Console View'),
          ),
        ],
      ),
    );
  }
}
