import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../core/widgets/custom_button.dart';
import '../../data/models/caregiver_model.dart';
import '../../data/services/api_service.dart';

class VisitDetailScreen extends StatefulWidget {
  final CareVisitModel visit;

  const VisitDetailScreen({super.key, required this.visit});

  @override
  State<VisitDetailScreen> createState() => _VisitDetailScreenState();
}

class _VisitDetailScreenState extends State<VisitDetailScreen> {
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _bpController = TextEditingController();
  final TextEditingController _pulseController = TextEditingController();
  final TextEditingController _sugarController = TextEditingController();
  final Map<int, bool> _taskChecks = {};
  String _selectedMood = 'calm';
  bool _isSubmitting = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _notesController.text = widget.visit.notes;
    for (var i = 0; i < widget.visit.tasks.length; i++) {
      _taskChecks[i] = widget.visit.tasks[i].isCompleted;
    }
  }

  @override
  void dispose() {
    _notesController.dispose();
    _bpController.dispose();
    _pulseController.dispose();
    _sugarController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('${widget.visit.seniorName} Visit', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                          Text(widget.visit.seniorName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.navy)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: AppColors.cyanBg, borderRadius: BorderRadius.circular(10)),
                            child: const Text('Authorized Client', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.cyanAccent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text('Address: ${widget.visit.address}', style: AppTextStyles.bodySmall),
                      Text('Schedule: ${widget.visit.scheduledDate} • ${widget.visit.scheduledTime}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
                    ],
                  ),
                ),

                const SizedBox(height: 18),

                const Text('Physician Care Instructions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.warmAmberBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.warmAmber.withAlpha(50)),
                  ),
                  child: Text(
                    widget.visit.careInstructions,
                    style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.navy),
                  ),
                ),

                const SizedBox(height: 20),

                const Text('Caregiver Visit Notes & Observations', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                const SizedBox(height: 8),
                if (widget.visit.tasks.isNotEmpty) ...[
                  ...widget.visit.tasks.asMap().entries.map(
                    (entry) {
                      final idx = entry.key;
                      final task = entry.value;
                      final checked = _taskChecks[idx] ?? task.isCompleted;
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: checked,
                        title: Text(task.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                        onChanged: (v) {
                          setState(() => _taskChecks[idx] = v ?? false);
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                ],
                DropdownButtonFormField<String>(
                  initialValue: _selectedMood,
                  decoration: const InputDecoration(labelText: 'Observed Senior Mood'),
                  items: const [
                    DropdownMenuItem(value: 'calm', child: Text('Calm & Comfortable')),
                    DropdownMenuItem(value: 'happy', child: Text('Cheerful / Active')),
                    DropdownMenuItem(value: 'anxious', child: Text('Anxious / Restless')),
                    DropdownMenuItem(value: 'fatigued', child: Text('Fatigued / Needs Rest')),
                  ],
                  onChanged: (v) => setState(() => _selectedMood = v ?? 'calm'),
                ),
                const SizedBox(height: 12),
                const Text('Recorded Visit Vitals (Optional)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _bpController,
                        keyboardType: TextInputType.datetime,
                        decoration: const InputDecoration(
                          labelText: 'BP (mmHg)',
                          hintText: '120/80',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _pulseController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Pulse (bpm)',
                          hintText: '72',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _sugarController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Sugar (mg/dL)',
                          hintText: '110',
                        ),
                      ),
                    ),
                  ],
                ),
                if (_validationError != null) ...[
                  const SizedBox(height: 8),
                  Text(_validationError!, style: const TextStyle(color: AppColors.coralRed, fontSize: 12.5, fontWeight: FontWeight.w700)),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _notesController,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: 'Record visit observations, hydration/meal intake, or care updates...',
                  ),
                ),

                const SizedBox(height: 24),

                CustomButton(
                  label: _isSubmitting ? 'Submitting Report...' : 'Submit & Sign Off Care Report',
                  icon: Icons.check_circle_rounded,
                  isLoading: _isSubmitting,
                  backgroundColor: AppColors.mintGreen,
                  onPressed: _isSubmitting
                      ? null
                      : () async {
                    final bpText = _bpController.text.trim();
                    final pulseText = _pulseController.text.trim();
                    final sugarText = _sugarController.text.trim();

                    if (bpText.isNotEmpty && !RegExp(r'^\d{2,3}/\d{2,3}$').hasMatch(bpText)) {
                      setState(() => _validationError = 'Blood pressure must match format e.g. 120/80 mmHg.');
                      return;
                    }
                    int? parsedPulse;
                    if (pulseText.isNotEmpty) {
                      parsedPulse = int.tryParse(pulseText);
                      if (parsedPulse == null || parsedPulse < 30 || parsedPulse > 220) {
                        setState(() => _validationError = 'Heart rate / pulse must be between 30 and 220 bpm.');
                        return;
                      }
                    }
                    double? parsedSugar;
                    if (sugarText.isNotEmpty) {
                      parsedSugar = double.tryParse(sugarText);
                      if (parsedSugar == null || parsedSugar < 20.0 || parsedSugar > 800.0) {
                        setState(() => _validationError = 'Blood glucose must be between 20 and 800 mg/dL.');
                        return;
                      }
                    }
                    setState(() => _validationError = null);

                    final completedActivities = widget.visit.tasks
                        .asMap()
                        .entries
                        .where((e) => _taskChecks[e.key] ?? e.value.isCompleted)
                        .map((e) => e.value.title)
                        .toList();
                    final uuidRegex = RegExp(
                        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
                    if (!uuidRegex.hasMatch(widget.visit.id)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Valid booking ID required to submit a care report.'),
                          backgroundColor: AppColors.coralRed,
                        ),
                      );
                      return;
                    }
                    setState(() => _isSubmitting = true);
                    try {
                      await ApiService().submitVisitReport(
                        bookingId: widget.visit.id,
                        activitiesPerformed: completedActivities.isNotEmpty
                            ? completedActivities
                            : ['Routine Wellness Check'],
                        moodObservation: _selectedMood,
                        vitalBloodPressure: bpText.isNotEmpty ? bpText : null,
                        vitalPulse: parsedPulse,
                        vitalSugar: parsedSugar,
                        caregiverNotes: _notesController.text.trim().length >= 5
                            ? _notesController.text.trim()
                            : 'Care visit protocol completed cleanly.',
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Care report submitted & vitals synced with backend!'),
                          backgroundColor: AppColors.mintGreen,
                        ),
                      );
                      Navigator.pop(context);
                    } catch (e) {
                      if (!context.mounted) return;
                      setState(() => _isSubmitting = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Failed to submit care report: ${e.toString().replaceFirst('Exception: ', '')}'),
                          backgroundColor: AppColors.coralRed,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ),

          const Positioned(
            left: 18,
            bottom: 30,
            child: VoiceCommandButton(),
          ),
          // Floating SOS button
          Positioned(
            right: 20,
            bottom: 30,
            child: const CircularSOSButton(),
          ),
        ],
      ),
    );
  }
}

