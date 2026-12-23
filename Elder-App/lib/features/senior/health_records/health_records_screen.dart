import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/document_picker_helper.dart';
import '../../../core/utils/file_viewer_helper.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../data/models/health_record_model.dart';
import '../../../data/services/health_api_service.dart';

class HealthRecordsScreen extends StatefulWidget {
  final int initialTabIndex;

  const HealthRecordsScreen({
    super.key,
    this.initialTabIndex = 0,
  });

  @override
  State<HealthRecordsScreen> createState() => _HealthRecordsScreenState();
}

class _HealthRecordsScreenState extends State<HealthRecordsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final HealthApiService _apiService = HealthApiService();

  bool _isLoading = false;
  String? _uploadStatusMessage;

  // Real data lists (starts empty as requested)
  List<HealthDocumentModel> _documents = [];
  List<SeniorAllergyConditionModel> _allergies = [];
  List<SeniorAllergyConditionModel> _conditions = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
    });

    try {
      final docs = await _apiService.fetchDocuments();
      final allergyData = await _apiService.fetchAllergiesConditions();

      if (!mounted) return;
      setState(() {
        _documents = docs;
        _allergies = allergyData['allergies'] ?? [];
        _conditions = allergyData['conditions'] ?? [];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
    }
  }

  /// 1. Handle Camera Photo of Paper Prescription Slip
  Future<void> _handleCameraScan() async {
    try {
      final picker = ImagePicker();
      final photo = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );

      if (photo == null) return;

      final bytes = await photo.readAsBytes();
      await _uploadAndProcessBytes(
        bytes: bytes,
        filename: photo.name.isNotEmpty ? photo.name : 'prescription_camera.jpg',
        recordType: 'prescription',
      );
    } catch (e) {
      _showErrorSnackBar('Camera error: ${e.toString()}');
    }
  }

  /// 2. Handle PDF / Document File Picker
  Future<void> _handleFilePicker() async {
    try {
      final doc = await pickMedicalDocument();
      if (doc == null) return;

      if (doc.bytes.isEmpty) {
        throw Exception('Could not read document data');
      }

      final isPdf = doc.name.toLowerCase().endsWith('.pdf');
      await _uploadAndProcessBytes(
        bytes: doc.bytes,
        filename: doc.name,
        recordType: isPdf ? 'lab_report' : 'prescription',
      );
    } catch (e) {
      _showErrorSnackBar('File picker error: ${e.toString()}');
    }
  }

  Future<void> _uploadAndProcessBytes({
    required List<int> bytes,
    required String filename,
    required String recordType,
  }) async {
    setState(() {
      _isLoading = true;
      _uploadStatusMessage = 'Analyzing text & extracting key medical points...';
    });

    try {
      final doc = await _apiService.uploadDocument(
        fileBytes: bytes,
        filename: filename,
        recordType: recordType,
      );

      if (!mounted) return;
      setState(() {
        _documents.insert(0, doc);
        _isLoading = false;
        _uploadStatusMessage = null;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Prescription extracted successfully! (${doc.documentDate})'),
          backgroundColor: AppColors.mintGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _uploadStatusMessage = null;
      });
      _showErrorSnackBar(e.toString().replaceAll('Exception: ', ''));
    }
  }

  void _showErrorSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.redAccent,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  // Dialog to Add Allergy or Condition
  void _showAddDialog({required bool isAllergy}) {
    final nameController = TextEditingController();
    String selectedSeverity = isAllergy ? 'Moderate' : 'Active';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            isAllergy ? 'Add Allergy Alert' : 'Add Health Condition',
            style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: isAllergy ? 'Allergy Name (e.g. Penicillin)' : 'Condition (e.g. Diabetes Type 2)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                value: selectedSeverity,
                decoration: InputDecoration(
                  labelText: 'Severity / Duration',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                items: (isAllergy
                        ? ['Mild', 'Moderate', 'Severe / Life-Threatening']
                        : ['Active', 'Mild', 'Chronic (1-5 Years)', 'Chronic (5+ Years)'])
                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setDialogState(() => selectedSeverity = val);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final name = nameController.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);

                try {
                  final added = await _apiService.addAllergyCondition(
                    itemType: isAllergy ? 'allergy' : 'condition',
                    name: name,
                    severity: selectedSeverity,
                  );
                  setState(() {
                    if (isAllergy) {
                      _allergies.insert(0, added);
                    } else {
                      _conditions.insert(0, added);
                    }
                  });
                } catch (e) {
                  _showErrorSnackBar('Failed to add item: $e');
                }
              },
              child: const Text('Save Entry', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Health Vault', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.primaryBlue,
          indicatorWeight: 3.5,
          labelColor: AppColors.primaryBlue,
          unselectedLabelColor: AppColors.textSecondary,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          tabs: const [
            Tab(
              icon: Icon(Icons.receipt_long_rounded, size: 20),
              text: 'Reports & Prescriptions',
            ),
            Tab(
              icon: Icon(Icons.medical_information_rounded, size: 20),
              text: 'Allergies & Conditions',
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Prominent Top Upload Banner with Camera & PDF actions
            _buildUploadActionBar(),

            if (_uploadStatusMessage != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: AppColors.mintGreen.withOpacity(0.2),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.navy),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _uploadStatusMessage!,
                        style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),

            // Tab View Content
            Expanded(
              child: _isLoading && _documents.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildPrescriptionsTab(),
                        _buildAllergiesTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: const VoiceCommandButton(),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
    );
  }

  /// Top Quick Action Buttons for Upload
  Widget _buildUploadActionBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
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
          Expanded(
            child: ElevatedButton.icon(
              icon: const Icon(Icons.camera_alt_rounded, size: 20),
              label: const Text('Scan Paper Slip', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                elevation: 0,
              ),
              onPressed: _isLoading ? null : _handleCameraScan,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 20),
              label: const Text('Upload PDF', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.softLavenderBg,
                foregroundColor: AppColors.navy,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: Color(0xFFD6E4FF), width: 1.2),
                ),
                elevation: 0,
              ),
              onPressed: _isLoading ? null : _handleFilePicker,
            ),
          ),
        ],
      ),
    );
  }

  /// Tab 1: Date-Wise Prescriptions with Extracted Bullet Points
  Widget _buildPrescriptionsTab() {
    if (_documents.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 140),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primaryBlue.withOpacity(0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  size: 64,
                  color: AppColors.primaryBlue,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'No Medical Records Uploaded Yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Snap a photo of your doctor prescription slip or upload a lab test PDF above.\nOur system will extract the date and key bullet points automatically for you!',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 140),
        itemCount: _documents.length,
        separatorBuilder: (_, __) => const SizedBox(height: 16),
        itemBuilder: (context, index) {
          final doc = _documents[index];
          return _buildPrescriptionCard(doc);
        },
      ),
    );
  }

  Widget _buildPrescriptionCard(HealthDocumentModel doc) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.primaryBlue.withOpacity(0.2), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: AppColors.navy.withAlpha(12),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Date & Doctor Name Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: AppColors.primaryBlue.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.event_note_rounded, size: 20, color: AppColors.primaryBlue),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        doc.documentDate.isNotEmpty ? doc.documentDate : 'Recent Consultation',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.navy,
                        ),
                      ),
                      Text(
                        doc.doctorOrHospital ?? 'Verified Doctor',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: doc.recordType == 'prescription' ? AppColors.mintGreen.withOpacity(0.2) : Colors.blue.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    doc.recordType == 'prescription' ? 'PRESCRIPTION' : 'LAB REPORT',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: doc.recordType == 'prescription' ? const Color(0xFF0F766E) : AppColors.primaryBlue,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Body: Bullet points
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.title,
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Key Extracted Points:',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 8),

                // Bullet Points List
                ...doc.keyPoints.map(
                  (pt) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 4, right: 8),
                          child: Icon(Icons.check_circle_rounded, size: 16, color: AppColors.mintGreen),
                        ),
                        Expanded(
                          child: Text(
                            pt,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.navy,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Action Footer: Family Sharing Toggle, Download, and Delete
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
            ),
            child: Row(
              children: [
                // Family Access Toggle
                InkWell(
                  onTap: () => _toggleFamilySharing(doc),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: doc.isFamilyShared
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: doc.isFamilyShared
                            ? const Color(0xFF22C55E)
                            : const Color(0xFF94A3B8),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          doc.isFamilyShared
                              ? Icons.family_restroom_rounded
                              : Icons.lock_outline_rounded,
                          size: 15,
                          color: doc.isFamilyShared
                              ? const Color(0xFF15803D)
                              : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          doc.isFamilyShared ? 'Family Shared' : 'Private',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: doc.isFamilyShared
                                ? const Color(0xFF15803D)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                // View / Download Button
                IconButton(
                  tooltip: 'View / Download Report',
                  icon: const Icon(Icons.download_rounded, color: AppColors.primaryBlue),
                  onPressed: () => _downloadOrViewDocument(doc),
                ),
                // Delete Button
                IconButton(
                  tooltip: 'Delete Report',
                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                  onPressed: () => _deleteDocument(doc),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleFamilySharing(HealthDocumentModel doc) async {
    final newStatus = !doc.isFamilyShared;
    final title = newStatus ? 'Grant Family Access?' : 'Make Report Private?';
    final message = newStatus
        ? 'Your connected family members (e.g., Priya, Rajesh) will be able to view this prescription, doctor notes, and extracted medicines in their Family Portal.'
        : 'This report will be hidden completely from your family members in their portal. Only you will be able to view it on this device.';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              newStatus ? Icons.family_restroom_rounded : Icons.lock_rounded,
              color: newStatus ? AppColors.mintGreen : AppColors.coralRed,
            ),
            const SizedBox(width: 10),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Text(message, style: const TextStyle(fontSize: 14, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: newStatus ? AppColors.mintGreen : AppColors.primaryBlue,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus ? 'Allow Access' : 'Make Private', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await _apiService.toggleDocumentFamilySharing(doc.id, newStatus);
      setState(() {
        final idx = _documents.indexWhere((d) => d.id == doc.id);
        if (idx != -1) {
          _documents[idx] = doc.copyWith(isFamilyShared: newStatus);
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(newStatus
                ? 'Permission granted: Family members can now view this report.'
                : 'Permission restricted: Report is now Private (hidden from family).'),
            backgroundColor: newStatus ? AppColors.mintGreen : AppColors.navy,
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating permission: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _downloadOrViewDocument(HealthDocumentModel doc) {
    final url = _apiService.getDocumentDownloadUrl(doc.id);
    openDocumentFile(
      url,
      filename: doc.suggestedFilename,
      context: context,
    );
  }

  Future<void> _deleteDocument(HealthDocumentModel doc) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete Medical Document', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('Are you sure you want to delete "${doc.title}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await _apiService.deleteDocument(doc.id);
      setState(() {
        _documents.removeWhere((d) => d.id == doc.id);
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document deleted successfully'), backgroundColor: AppColors.navy),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to delete: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  /// Tab 2: Allergies & Existing Health Conditions
  Widget _buildAllergiesTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 140),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Critical Safety Banner
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Allergies and conditions are highlighted to consulting doctors and emergency responders.',
                      style: TextStyle(fontSize: 12.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 22),

            // Section 1: Allergies
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.do_not_disturb_on_rounded, color: Colors.redAccent, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Active Allergies',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
                    ),
                  ],
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                  label: const Text('Add Allergy', style: TextStyle(fontWeight: FontWeight.w700)),
                  onPressed: () => _showAddDialog(isAllergy: true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_allergies.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: const Text(
                  'No allergies recorded yet. Tap "+ Add Allergy" to record medication or food allergies.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              )
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _allergies.map((a) {
                  return Chip(
                    backgroundColor: const Color(0xFFFEE2E2),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    avatar: const Icon(Icons.block_rounded, size: 16, color: Colors.redAccent),
                    label: Text(
                      '${a.name} (${a.severity})',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF991B1B)),
                    ),
                    deleteIcon: const Icon(Icons.close_rounded, size: 16, color: Colors.redAccent),
                    onDeleted: () async {
                      try {
                        await _apiService.deleteAllergyCondition(a.id);
                        if (mounted) setState(() => _allergies.removeWhere((item) => item.id == a.id));
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.redAccent),
                          );
                        }
                      }
                    },
                  );
                }).toList(),
              ),

            const SizedBox(height: 26),

            // Section 2: Chronic Health Conditions
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.health_and_safety_rounded, color: AppColors.primaryBlue, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Existing Conditions',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
                    ),
                  ],
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                  label: const Text('Add Condition', style: TextStyle(fontWeight: FontWeight.w700)),
                  onPressed: () => _showAddDialog(isAllergy: false),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_conditions.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: const Text(
                  'No chronic conditions recorded yet. Tap "+ Add Condition" to record diabetes, BP, etc.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              )
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _conditions.map((c) {
                  return Chip(
                    backgroundColor: AppColors.primaryLight,
                    side: BorderSide(color: AppColors.primaryBlue.withOpacity(0.3)),
                    avatar: const Icon(Icons.favorite_rounded, size: 16, color: AppColors.primaryBlue),
                    label: Text(
                      '${c.name} • ${c.severity}',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
                    ),
                    deleteIcon: const Icon(Icons.close_rounded, size: 16, color: AppColors.navy),
                    onDeleted: () async {
                      try {
                        await _apiService.deleteAllergyCondition(c.id);
                        if (mounted) setState(() => _conditions.removeWhere((item) => item.id == c.id));
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.redAccent),
                          );
                        }
                      }
                    },
                  );
                }).toList(),
              ),
          ],
        ),
      ),
    );
  }
}
