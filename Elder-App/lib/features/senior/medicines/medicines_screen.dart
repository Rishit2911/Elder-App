import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;
import '../../../data/models/medicine_model.dart';
import '../../../data/services/health_api_service.dart';
import '../../../data/services/notification_service.dart';
import '../../../data/services/audio_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../core/widgets/custom_button.dart';
import 'widgets/transparent_bottle_widget.dart';

class MedicinesScreen extends StatefulWidget {
  const MedicinesScreen({super.key});

  @override
  State<MedicinesScreen> createState() => _MedicinesScreenState();
}

class _MedicinesScreenState extends State<MedicinesScreen> {
  final HealthApiService _apiService = HealthApiService();
  final NotificationService _notificationService = NotificationService();
  final AudioService _audioService = AudioService();

  List<MedicineModel> medicines = [];
  List<Map<String, dynamic>> _adherenceHistory = [];
  int selectedBottleIndex = 0;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadMedicines();
  }

  // Generate a unique notification ID for a medicine
  int _getNotificationId(String medicineId) {
    return medicineId.hashCode.abs();
  }

  // Schedule a daily reminder notification for a medicine
  Future<void> _scheduleMedicineReminder(MedicineModel med) async {
    try {
      // Parse scheduleTime (format: "HH:MM:SS")
      final timeParts = med.scheduleTime.split(':');
      if (timeParts.length < 2) return;

      final hour = int.tryParse(timeParts[0]) ?? 8;
      final minute = int.tryParse(timeParts[1]) ?? 0;

      // Create next occurrence of this time
      final now = DateTime.now();
      var scheduledDate = DateTime(now.year, now.month, now.day, hour, minute);

      // If the time has already passed today, schedule for tomorrow
      if (scheduledDate.isBefore(now)) {
        scheduledDate = scheduledDate.add(const Duration(days: 1));
      }

      final notificationId = _getNotificationId(med.id);

      await _notificationService.scheduleNotification(
        id: notificationId,
        title: 'Medicine Reminder',
        body: 'Time to take ${med.name} (${med.dosage})',
        scheduledDate: scheduledDate,
        payload: 'medicine:${med.id}',
      );
    } catch (e) {
      // Silently fail - don't break the app if notification scheduling fails
      debugPrint('Failed to schedule notification for ${med.name}: $e');
    }
  }

  // Cancel a scheduled notification for a medicine
  Future<void> _cancelMedicineReminder(String medicineId) async {
    try {
      final notificationId = _getNotificationId(medicineId);
      await _notificationService.cancelNotification(notificationId);
    } catch (e) {
      debugPrint('Failed to cancel notification for $medicineId: $e');
    }
  }

  // Schedule reminders for all medicines
  Future<void> _scheduleAllReminders() async {
    for (final med in medicines) {
      await _scheduleMedicineReminder(med);
    }
  }

  Future<void> _loadMedicines() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final list = await _apiService.fetchMedicines();
      final hist = await _apiService.fetchMedicineHistory().catchError((_) => <Map<String, dynamic>>[]);
      setState(() {
        medicines = list;
        _adherenceHistory = hist;
        if (selectedBottleIndex >= medicines.length) {
          selectedBottleIndex = 0;
        }
        _isLoading = false;
      });

      // Schedule reminders for all loaded medicines
      await _scheduleAllReminders();
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _markAsTaken(int index) async {
    final med = medicines[index];
    try {
      final result = await _apiService.takeMedicine(med.id);
      final newRemaining = (result['remaining_quantity'] as num?)?.toInt() ?? (med.remainingQuantity - 1);
      final needsRefill = result['needs_refill'] == true || newRemaining <= 8;

      setState(() {
        medicines[index] = med.copyWith(
          isTakenToday: true,
          remainingQuantity: newRemaining,
          needsRefill: needsRefill,
          lastTakenAt: DateTime.now(),
        );
      });

      // Reload adherence history
      final hist = await _apiService.fetchMedicineHistory().catchError((_) => <Map<String, dynamic>>[]);
      setState(() {
        _adherenceHistory = hist;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Marked ${med.name} as taken! Adherence logged in database.'),
            backgroundColor: AppColors.mintGreen,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to record dose: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _requestRefill(int index) {
    final med = medicines[index];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.local_pharmacy_rounded, color: AppColors.primaryBlue),
            const SizedBox(width: 10),
            const Text('Refill Request', style: AppTextStyles.titleMedium),
          ],
        ),
        content: Text(
          'A refill request for "${med.name}" (${med.dosage}) will be sent to your primary family contact and partnered pharmacy.\n\nRemaining stock: ${med.remainingQuantity} doses.',
          style: AppTextStyles.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              minimumSize: const Size(110, 42),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final newTotal = med.remainingQuantity + 30;
              try {
                await _apiService.updateMedicine(med.id, {
                  'remaining_quantity': newTotal,
                  'total_quantity': newTotal > med.totalCapacity ? newTotal : med.totalCapacity,
                });
                await _loadMedicines();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('${med.name} stock replenished (+30 doses saved).'),
                    backgroundColor: AppColors.mintGreen,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(e.toString().replaceFirst('Exception: ', '')),
                    backgroundColor: AppColors.coralRed,
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            },
            child: const Text('Restock +30'),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // ADD MEDICINE DIALOG
  // ===========================================================================
  void _showAddMedicineDialog() {
    final nameCtrl = TextEditingController();
    final dosageCtrl = TextEditingController(text: '1 tablet');
    final instructionsCtrl = TextEditingController(text: 'Take after meal with water');
    final qtyCtrl = TextEditingController(text: '30');
    TimeOfDay selectedTime = const TimeOfDay(hour: 8, minute: 0);
    String selectedForm = 'tablet';
    String selectedMeal = 'after_breakfast';
    String selectedColor = '#2563EB';
    bool isSaving = false;
    String? modalError;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.only(
            top: 24,
            left: 20,
            right: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primaryBlue.withOpacity(0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.add_circle_outline_rounded, color: AppColors.primaryBlue, size: 24),
                    ),
                    const SizedBox(width: 12),
                    const Text('Add New Medicine', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: AppColors.navy)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: isSaving ? null : () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Medicine Name
                TextField(
                  controller: nameCtrl,
                  onChanged: (_) {
                    if (modalError != null) {
                      setModalState(() => modalError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Medicine Name *',
                    hintText: 'e.g., Amlodipine, Paracetamol',
                    prefixIcon: const Icon(Icons.medication_rounded, color: AppColors.primaryBlue),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),

                // Dosage Strength
                TextField(
                  controller: dosageCtrl,
                  decoration: InputDecoration(
                    labelText: 'Dosage Strength *',
                    hintText: 'e.g., 5 mg, 500 mg, 1 tablet',
                    prefixIcon: const Icon(Icons.scale_rounded, color: AppColors.primaryBlue),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),

                // Reminder Time & Frequency
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: isSaving
                            ? null
                            : () async {
                                final t = await showTimePicker(
                                  context: ctx,
                                  initialTime: selectedTime,
                                );
                                if (t != null) {
                                  setModalState(() => selectedTime = t);
                                }
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade400),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.access_time_rounded, color: AppColors.primaryBlue, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                selectedTime.format(ctx),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: selectedMeal,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'after_breakfast', child: Text('Breakfast')),
                          DropdownMenuItem(value: 'after_lunch', child: Text('Lunch')),
                          DropdownMenuItem(value: 'after_dinner', child: Text('Dinner')),
                          DropdownMenuItem(value: 'bedtime', child: Text('Bedtime')),
                          DropdownMenuItem(value: 'empty_stomach', child: Text('Empty Stomach')),
                        ],
                        onChanged: isSaving
                            ? null
                            : (val) {
                                if (val != null) setModalState(() => selectedMeal = val);
                              },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Quantity & Form
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Total Quantity',
                          prefixIcon: const Icon(Icons.inventory_2_rounded, color: AppColors.primaryBlue),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: selectedForm,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'tablet', child: Text('Tablet')),
                          DropdownMenuItem(value: 'capsule', child: Text('Capsule')),
                          DropdownMenuItem(value: 'syrup', child: Text('Syrup')),
                          DropdownMenuItem(value: 'injection', child: Text('Injection')),
                        ],
                        onChanged: isSaving
                            ? null
                            : (val) {
                                if (val != null) setModalState(() => selectedForm = val);
                              },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Color Picker for Bottle
                const Text('Bottle Pill Tint Color:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppColors.navy)),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildColorChip('#2563EB', const Color(0xFF2563EB), selectedColor, (c) => setModalState(() => selectedColor = c)),
                    _buildColorChip('#059669', const Color(0xFF059669), selectedColor, (c) => setModalState(() => selectedColor = c)),
                    _buildColorChip('#D97706', const Color(0xFFD97706), selectedColor, (c) => setModalState(() => selectedColor = c)),
                    _buildColorChip('#DC2626', const Color(0xFFDC2626), selectedColor, (c) => setModalState(() => selectedColor = c)),
                    _buildColorChip('#7C3AED', const Color(0xFF7C3AED), selectedColor, (c) => setModalState(() => selectedColor = c)),
                  ],
                ),
                const SizedBox(height: 14),

                // Instructions
                TextField(
                  controller: instructionsCtrl,
                  decoration: InputDecoration(
                    labelText: 'Instructions',
                    hintText: 'e.g. Take with warm water after dinner',
                    prefixIcon: const Icon(Icons.description_rounded, color: AppColors.primaryBlue),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),

                if (modalError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Colors.red, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            modalError!,
                            style: const TextStyle(color: Color(0xFF991B1B), fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Save Button
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryBlue,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: isSaving
                        ? null
                        : () async {
                            final medName = nameCtrl.text.trim();
                            final medDosage = dosageCtrl.text.trim();
                            final parsedQty = int.tryParse(qtyCtrl.text.trim());

                            if (medName.length < 2) {
                              setModalState(() => modalError = 'Please enter the medicine name (at least 2 characters).');
                              return;
                            }
                            if (medDosage.isEmpty) {
                              setModalState(() => modalError = 'Please enter the dosage strength (e.g., 1 tablet).');
                              return;
                            }
                            if (parsedQty == null || parsedQty < 1) {
                              setModalState(() => modalError = 'Please enter a valid total quantity (1 or more).');
                              return;
                            }

                            final hStr = selectedTime.hour.toString().padLeft(2, '0');
                            final mStr = selectedTime.minute.toString().padLeft(2, '0');
                            final timeStr = '$hStr:$mStr:00';

                            setModalState(() {
                              isSaving = true;
                              modalError = null;
                            });

                            try {
                              final newMed = await _apiService.addMedicine(
                                name: medName,
                                dosageStrength: medDosage,
                                form: selectedForm,
                                scheduleTime: timeStr,
                                mealRelation: selectedMeal,
                                colorCode: selectedColor,
                                totalQuantity: parsedQty,
                                remainingQuantity: parsedQty,
                                instructions: instructionsCtrl.text.trim(),
                              );
                              await _loadMedicines();

                              // Schedule notification for the new medicine
                              if (newMed != null) {
                                await _scheduleMedicineReminder(newMed);
                              }

                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Saved "$medName" to your daily medicines!'),
                                    backgroundColor: AppColors.mintGreen,
                                  ),
                                );
                              }
                            } catch (e) {
                              setModalState(() {
                                isSaving = false;
                                modalError = e.toString().replaceFirst('Exception: ', '');
                              });
                            }
                          },
                    child: isSaving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                          )
                        : const Text('Save Medicine', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildColorChip(String hex, Color color, String selectedHex, Function(String) onSelect) {
    final isSel = selectedHex == hex;
    return GestureDetector(
      onTap: () => onSelect(hex),
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSel ? Colors.black : Colors.white,
            width: isSel ? 3 : 2,
          ),
          boxShadow: [
            if (isSel)
              BoxShadow(color: color.withOpacity(0.5), blurRadius: 6, spreadRadius: 1),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // EDIT MEDICINE DIALOG
  // ===========================================================================
  void _showEditMedicineDialog(MedicineModel med) {
    final dosageCtrl = TextEditingController(text: med.dosage);
    final remainingCtrl = TextEditingController(text: med.remainingQuantity.toString());
    final instructionsCtrl = TextEditingController(text: med.instructions);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Edit ${med.name}', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: dosageCtrl,
              decoration: const InputDecoration(labelText: 'Dosage Strength'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: remainingCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Remaining Tablets in Bottle'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: instructionsCtrl,
              decoration: const InputDecoration(labelText: 'Instructions'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
            onPressed: () async {
              final newQty = int.tryParse(remainingCtrl.text.trim()) ?? med.remainingQuantity;
              Navigator.pop(ctx);
              try {
                // Cancel old notification and schedule new one after update
                await _cancelMedicineReminder(med.id);
                await _apiService.updateMedicine(med.id, {
                  'dosage_strength': dosageCtrl.text.trim(),
                  'remaining_quantity': newQty,
                  'instructions': instructionsCtrl.text.trim(),
                });
                await _loadMedicines();
                // Reschedule notification with updated medicine data
                final updatedMed = medicines.firstWhere((m) => m.id == med.id, orElse: () => med);
                await _scheduleMedicineReminder(updatedMed);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Medicine updated successfully!'), backgroundColor: AppColors.mintGreen),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Update failed: $e'), backgroundColor: Colors.red),
                  );
                }
              }
            },
            child: const Text('Save Changes', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // DELETE MEDICINE
  // ===========================================================================
  Future<void> _deleteMedicine(MedicineModel med) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete ${med.name}?', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: const Text('Are you sure you want to remove this medicine bottle from your daily schedule?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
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
      // Cancel the notification before deleting the medicine
      await _cancelMedicineReminder(med.id);

      await _apiService.deleteMedicine(med.id);
      await _loadMedicines();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Medicine bottle removed.'), backgroundColor: AppColors.navy),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Delete failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasMeds = medicines.isNotEmpty;
    final selectedMed = hasMeds && selectedBottleIndex < medicines.length
        ? medicines[selectedBottleIndex]
        : null;

    final lowStockMed = medicines.any((m) => m.needsRefill);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('My Medicines', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            tooltip: 'Add Medicine',
            icon: const Icon(Icons.add_circle_outline_rounded, color: AppColors.primaryBlue, size: 28),
            onPressed: _showAddMedicineDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 48, color: Colors.red),
                        const SizedBox(height: 12),
                        Text(_errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(onPressed: _loadMedicines, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : Stack(
                  children: [
                    RefreshIndicator(
                      onRefresh: _loadMedicines,
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Low Stock Alert Banner (if any bottle <= 8 tablets)
                            if (lowStockMed)
                              Container(
                                margin: const EdgeInsets.only(bottom: 14),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 26),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text(
                                            'Medicine Refill Warning',
                                            style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF991B1B), fontSize: 14.5),
                                          ),
                                          Text(
                                            'One or more of your bottles has 8 or fewer doses remaining. Request a refill soon!',
                                            style: TextStyle(color: Colors.red.shade800, fontSize: 12.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                            // Top introduction card
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: AppColors.primaryLight,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: AppColors.cardBorder),
                              ),
                              child: Row(
                                children: [
                                  const CircleAvatar(
                                    backgroundColor: AppColors.primaryBlue,
                                    radius: 22,
                                    child: Icon(Icons.medication_liquid_rounded, color: Colors.white, size: 24),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Prescribed Daily Regimen',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.navy,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Transparent containers showing real-time pill inventory. Tap a bottle to log dose or request refill.',
                                          style: AppTextStyles.bodySmall.copyWith(
                                            color: AppColors.navyMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 20),

                            // Section Title & Counter
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Active Medicine Bottles (${medicines.length})',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.navy,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _showAddMedicineDialog,
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('+ Add'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // ROW / LIST OF MEDICINE BOTTLES
                            if (medicines.isEmpty)
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(32),
                                  child: Column(
                                    children: [
                                      const Icon(Icons.medication_rounded, size: 48, color: AppColors.navyMuted),
                                      const SizedBox(height: 12),
                                      const Text('No medicines added yet', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                      const SizedBox(height: 6),
                                      ElevatedButton(
                                        onPressed: _showAddMedicineDialog,
                                        child: const Text('Add Your First Medicine'),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else if (medicines.length <= 3)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: List.generate(medicines.length, (index) {
                                  final med = medicines[index];
                                  return Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        right: index < medicines.length - 1 ? 10.0 : 0.0,
                                      ),
                                      child: TransparentBottleWidget(
                                        medicine: med,
                                        isSelected: selectedBottleIndex == index,
                                        onTap: () {
                                          setState(() {
                                            selectedBottleIndex = index;
                                          });
                                        },
                                        onMarkTaken: () => _markAsTaken(index),
                                        onRefillRequest: () => _requestRefill(index),
                                      ),
                                    ),
                                  );
                                }),
                              )
                            else
                              SizedBox(
                                height: 215,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: medicines.length,
                                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                                  itemBuilder: (context, index) {
                                    final med = medicines[index];
                                    return TransparentBottleWidget(
                                      width: 110,
                                      medicine: med,
                                      isSelected: selectedBottleIndex == index,
                                      onTap: () {
                                        setState(() {
                                          selectedBottleIndex = index;
                                        });
                                      },
                                      onMarkTaken: () => _markAsTaken(index),
                                      onRefillRequest: () => _requestRefill(index),
                                    );
                                  },
                                ),
                              ),

                            const SizedBox(height: 24),

                            // SELECTED MEDICINE DETAILS PANEL
                            if (selectedMed != null)
                              Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(22),
                                  border: Border.all(
                                    color: selectedMed.pillColor.withOpacity(0.3),
                                    width: 1.5,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.06),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Header with Edit & Delete Options
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: selectedMed.pillColor.withOpacity(0.15),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            selectedMed.timingIcon,
                                            color: selectedMed.pillColor,
                                            size: 26,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                selectedMed.name,
                                                style: AppTextStyles.titleMedium.copyWith(
                                                  fontSize: 19,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              Text(
                                                selectedMed.genericName,
                                                style: AppTextStyles.bodySmall.copyWith(
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.edit_outlined, size: 20, color: AppColors.primaryBlue),
                                          tooltip: 'Edit Medicine',
                                          onPressed: () => _showEditMedicineDialog(selectedMed),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Colors.redAccent),
                                          tooltip: 'Delete Medicine',
                                          onPressed: () => _deleteMedicine(selectedMed),
                                        ),
                                      ],
                                    ),

                                    const Divider(height: 24),

                                    // Schedule info grid
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildDetailStat(
                                            icon: Icons.access_time_filled_rounded,
                                            label: 'Reminder Time',
                                            value: selectedMed.scheduleTime,
                                            color: AppColors.primaryBlue,
                                          ),
                                        ),
                                        Expanded(
                                          child: _buildDetailStat(
                                            icon: Icons.scale_rounded,
                                            label: 'Dosage',
                                            value: selectedMed.dosage,
                                            color: selectedMed.pillColor,
                                          ),
                                        ),
                                      ],
                                    ),

                                    const SizedBox(height: 14),

                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildDetailStat(
                                            icon: Icons.inventory_2_rounded,
                                            label: 'Remaining Pills',
                                            value: '${selectedMed.remainingQuantity} / ${selectedMed.totalCapacity}',
                                            color: selectedMed.needsRefill
                                                ? AppColors.coralRed
                                                : AppColors.mintGreen,
                                          ),
                                        ),
                                        Expanded(
                                          child: _buildDetailStat(
                                            icon: Icons.calendar_today_rounded,
                                            label: 'Refill Due',
                                            value: selectedMed.needsRefill ? 'NOW (Low Stock!)' : 'Adequate',
                                            color: selectedMed.needsRefill
                                                ? AppColors.coralRed
                                                : AppColors.mintGreen,
                                          ),
                                        ),
                                      ],
                                    ),

                                    const SizedBox(height: 16),

                                    // Instructions Box
                                    Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: AppColors.background,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Icon(Icons.info_outline_rounded,
                                              size: 18, color: AppColors.navyMuted),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              selectedMed.instructions,
                                              style: AppTextStyles.bodySmall.copyWith(
                                                color: AppColors.textPrimary,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    const SizedBox(height: 20),

                                    // Action Buttons: Mark as Taken & Refill
                                    Row(
                                      children: [
                                        Expanded(
                                          flex: 3,
                                          child: CustomButton(
                                            label: selectedMed.isTakenToday
                                                ? 'Marked as Taken Today'
                                                : (selectedMed.isSkippedToday
                                                    ? 'Skipped Today'
                                                    : 'Mark as Taken'),
                                            icon: selectedMed.isTakenToday
                                                ? Icons.check_circle_rounded
                                                : (selectedMed.isSkippedToday
                                                    ? Icons.skip_next_rounded
                                                    : Icons.check_rounded),
                                            backgroundColor: selectedMed.isTakenToday
                                                ? AppColors.mintGreen
                                                : (selectedMed.isSkippedToday
                                                    ? AppColors.warmAmber
                                                    : AppColors.primaryBlue),
                                            onPressed: (selectedMed.isTakenToday || selectedMed.isSkippedToday)
                                                ? null
                                                : () => _markAsTaken(selectedBottleIndex),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          flex: 2,
                                          child: CustomButton(
                                            label: 'Refill',
                                            icon: Icons.local_pharmacy_rounded,
                                            isOutlined: true,
                                            backgroundColor: AppColors.primaryBlue,
                                            onPressed: () => _requestRefill(selectedBottleIndex),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (!selectedMed.isTakenToday && !selectedMed.isSkippedToday) ...[
                                      const SizedBox(height: 10),
                                      SizedBox(
                                        width: double.infinity,
                                        child: OutlinedButton.icon(
                                          onPressed: () async {
                                            try {
                                              await _apiService.skipMedicine(
                                                selectedMed.id,
                                                reason: 'Skipped by user in app',
                                              );
                                              await _loadMedicines();
                                              if (!mounted) return;
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: Text('Recorded skipped dose for ${selectedMed.name}.'),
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
                                          },
                                          icon: const Icon(Icons.skip_next_rounded, size: 18),
                                          label: const Text('Skip Today\'s Dose'),
                                        ),
                                      ),
                                    ],

                                    const SizedBox(height: 24),

                                    // Dose Adherence History from PostgreSQL
                                    const Text(
                                      'Live Dose Adherence History',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.navy,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    if (_adherenceHistory.isEmpty)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        child: Text(
                                          'No doses logged yet today. Tap "Mark as Taken" above to record your first dose.',
                                          style: AppTextStyles.bodySmall.copyWith(color: AppColors.textSecondary),
                                        ),
                                      )
                                    else
                                      ..._adherenceHistory.take(5).map(
                                        (entry) => Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 5),
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.check_circle_rounded,
                                                size: 18,
                                                color: AppColors.mintGreen,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  '${entry['medicine_name']} (${entry['dosage']}) - ${entry['status'].toString().toUpperCase()}',
                                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                                ),
                                              ),
                                              Text(
                                                entry['logged_at'] != null && entry['logged_at'].toString().length >= 16
                                                    ? entry['logged_at'].toString().substring(11, 16)
                                                    : '',
                                                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // Circular Floating SOS Button
                    const Positioned(
                      left: 18,
                      bottom: 30,
                      child: VoiceCommandButton(),
                    ),
                    Positioned(
                      right: 20,
                      bottom: 30,
                      child: const CircularSOSButton(),
                    ),
                  ],
                ),
    );
  }

  Widget _buildDetailStat({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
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
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
