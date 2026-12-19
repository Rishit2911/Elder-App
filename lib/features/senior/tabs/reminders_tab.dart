import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/medicine_model.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../data/services/health_api_service.dart';
import '../medicines/medicines_screen.dart';
import '../medicines/widgets/transparent_bottle_widget.dart';

class RemindersTab extends StatefulWidget {
  const RemindersTab({super.key});

  @override
  State<RemindersTab> createState() => _RemindersTabState();
}

class _RemindersTabState extends State<RemindersTab> {
  final AuthApiService _auth = AuthApiService();
  final HealthApiService _healthApi = HealthApiService();

  List<MedicineModel> _medicines = [];
  bool _isLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMedicines();
  }

  Future<void> _loadMedicines() async {
    if (!_auth.isAuthenticated) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final list = await _healthApi.fetchMedicines();
      if (!mounted) return;
      setState(() {
        _medicines = list;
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

  Future<void> _markTaken(MedicineModel med) async {
    try {
      await _healthApi.takeMedicine(med.id);
      await _loadMedicines();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Marked "${med.name}" as taken today.'),
          backgroundColor: AppColors.mintGreen,
        ),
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
  }

  Future<void> _markSkipped(MedicineModel med) async {
    try {
      await _healthApi.skipMedicine(med.id, reason: 'Skipped from daily reminders');
      await _loadMedicines();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Recorded skipped dose for "${med.name}".'),
          backgroundColor: AppColors.warmAmber,
        ),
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
  }

  @override
  Widget build(BuildContext context) {
    final completedCount = _medicines.where((m) => m.isTakenToday).length;

    return RefreshIndicator(
      onRefresh: _loadMedicines,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 110),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily Reminders',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: AppColors.navy,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Live scheduled medications synced with backend',
                      style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                    ),
                  ],
                ),
                IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.primaryLight,
                    padding: const EdgeInsets.all(10),
                  ),
                  icon: const Icon(Icons.add_rounded, color: AppColors.primaryBlue, size: 26),
                  tooltip: 'Add Medicine Schedule',
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MedicinesScreen()),
                    );
                    _loadMedicines();
                  },
                ),
              ],
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.cardBorder),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Today\'s Adherence ($completedCount of ${_medicines.length} taken)',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.navy,
                        ),
                      ),
                      Text(
                        '${((completedCount / (_medicines.isEmpty ? 1 : _medicines.length)) * 100).toInt()}%',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: AppColors.mintGreen,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _medicines.isEmpty ? 0 : completedCount / _medicines.length,
                      minHeight: 10,
                      backgroundColor: AppColors.background,
                      valueColor: const AlwaysStoppedAnimation<Color>(AppColors.mintGreen),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (_isLoading)
              const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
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
            if (!_isLoading && _medicines.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.medication_outlined, size: 40, color: AppColors.textLight),
                    const SizedBox(height: 8),
                    const Text(
                      'No medicine reminders scheduled yet.',
                      style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const MedicinesScreen()),
                        );
                        _loadMedicines();
                      },
                      child: const Text('Add Medicine Schedule'),
                    ),
                  ],
                ),
              )
            else ...[
              ..._medicines.map((med) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: med.isTakenToday ? AppColors.mintGreen.withAlpha(120) : AppColors.cardBorder,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            med.isTakenToday ? Icons.check_circle_rounded : Icons.schedule_rounded,
                            color: med.isTakenToday ? AppColors.mintGreen : AppColors.primaryBlue,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${med.name} (${med.dosage})',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.navy,
                                  ),
                                ),
                                Text(
                                  '${med.scheduleTime} • ${med.timingLabel} • Stock: ${med.remainingQuantity}',
                                  style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (!med.isTakenToday) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.mintGreen,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () => _markTaken(med),
                                icon: const Icon(Icons.check_rounded, size: 16),
                                label: const Text('Mark Taken'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => _markSkipped(med),
                              child: const Text('Skip Dose'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                );
              }),
              const SizedBox(height: 14),
              Row(
                children: List.generate(_medicines.take(3).length, (i) {
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: i < _medicines.take(3).length - 1 ? 8 : 0),
                      child: TransparentBottleWidget(
                        medicine: _medicines[i],
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const MedicinesScreen()),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
