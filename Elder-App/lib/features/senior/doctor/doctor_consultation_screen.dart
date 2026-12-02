import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/sos_contact_model.dart';
import '../../../data/repositories/app_mock_data.dart';
import '../../../data/services/api_service.dart';

class DoctorConsultationScreen extends StatefulWidget {
  const DoctorConsultationScreen({super.key});

  @override
  State<DoctorConsultationScreen> createState() => _DoctorConsultationScreenState();
}

class _DoctorConsultationScreenState extends State<DoctorConsultationScreen> {
  final ApiService _api = ApiService();
  List<DoctorModel> _doctors = [];
  Map<String, dynamic>? _familyDoctor;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDoctors();
  }

  Future<void> _loadDoctors() async {
    try {
      try {
        final famRes = await _api.getFamilyDoctor();
        if (famRes['has_family_doctor'] == true && famRes['doctor'] is Map<String, dynamic>) {
          _familyDoctor = famRes['doctor'] as Map<String, dynamic>;
        }
      } catch (_) {}

      final res = await _api.getDoctors();
      if (res['doctors'] != null && res['doctors'] is List) {
        final list = (res['doctors'] as List).map((d) {
          final days = d['available_days']?.toString() ?? 'Mon–Sat';
          final hours = d['available_hours']?.toString() ?? '10:00 AM – 6:00 PM';
          return DoctorModel(
            id: d['id']?.toString() ?? 'doc-1',
            name: d['full_name']?.toString() ?? d['name']?.toString() ?? 'Dr. Specialist',
            specialty: d['specialization']?.toString() ?? 'Geriatric Care',
            hospital: d['clinic_address']?.toString() ??
                d['hospital_affiliation']?.toString() ??
                'Seva Care Clinic',
            experience: d['qualifications']?.toString() ?? 'MBBS, MD',
            consultationFee: '₹${(d['consultation_fee'] as num?)?.toInt() ?? 500}',
            availableTime: '$days • $hours',
            rating: (d['rating_average'] as num?)?.toDouble() ??
                (d['rating'] as num?)?.toDouble() ??
                4.8,
            phone: d['contact_phone']?.toString() ?? '+91 98223 34455',
          );
        }).toList();

        if (mounted && list.isNotEmpty) {
          setState(() {
            _doctors = list;
            _isLoading = false;
          });
          return;
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _doctors = List.from(AppMockData.doctors);
        _isLoading = false;
      });
    }
  }

  void _bookDoctor(BuildContext context, DoctorModel doctor) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.local_hospital_rounded, color: AppColors.primaryBlue),
            const SizedBox(width: 10),
            const Text('Clinic Contact & Hours', style: AppTextStyles.titleMedium),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Direct clinic contact information:', style: AppTextStyles.bodyMedium),
            const SizedBox(height: 6),
            Text(doctor.name, style: AppTextStyles.titleMedium.copyWith(color: AppColors.navy)),
            Text('${doctor.specialty} • ${doctor.experience}', style: AppTextStyles.bodySmall),
            const SizedBox(height: 10),
            Text('Clinic: ${doctor.hospital}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text('Phone: ${doctor.phone}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.access_time_filled_rounded, size: 18, color: AppColors.primaryBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      doctor.availableTime,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
            onPressed: () {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Dialling ${doctor.name} (${doctor.phone})...'),
                  backgroundColor: AppColors.mintGreen,
                ),
              );
            },
            icon: const Icon(Icons.call_rounded, size: 18),
            label: const Text('Call Clinic'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Doctor Directory', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Doctor banner illustration
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.softLavenderBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppColors.softLavender.withAlpha(40)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/images/doctor_illustration.png',
                          width: 80,
                          height: 80,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.medical_services_rounded,
                            size: 60,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Geriatric Specialists',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Direct phone consultation and clinic visit directory for verified geriatric specialists.',
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                if (_familyDoctor != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.mintBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.mintGreen.withAlpha(80)),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: AppColors.mintGreen,
                          child: Icon(Icons.favorite_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Designated Family Doctor',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF1B5E20)),
                              ),
                              Text(
                                '${_familyDoctor!['name'] ?? 'Family Physician'} • ${_familyDoctor!['phone_number'] ?? ''}',
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 20),

                const Text(
                  'Available Doctors',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 12),

                if (_isLoading)
                  const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
                else
                  ..._doctors.map((doc) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.cardBorder),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(10),
                          blurRadius: 8,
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
                              radius: 26,
                              backgroundColor: AppColors.primaryLight,
                              child: const Icon(
                                Icons.person_rounded,
                                color: AppColors.primaryBlue,
                                size: 30,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    doc.name,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.navy,
                                    ),
                                  ),
                                  Text(
                                    doc.specialty,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.primaryBlue,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    doc.hospital,
                                    style: AppTextStyles.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.warmAmberBg,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.star_rounded, size: 16, color: AppColors.warmAmber),
                                  const SizedBox(width: 3),
                                  Text(
                                    '${doc.rating}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.warmAmber,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        const Divider(height: 20),

                        Row(
                          children: [
                            const Icon(Icons.event_available_rounded, size: 16, color: AppColors.mintGreen),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                doc.availableTime,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.mintGreen,
                                ),
                              ),
                            ),
                            Text(
                              'Fee: ${doc.consultationFee}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 12),

                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: AppColors.primaryBlue),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Calling ${doc.phone}...')),
                                  );
                                },
                                icon: const Icon(Icons.call_rounded, size: 18),
                                label: const Text('Call Clinic'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppColors.primaryBlue,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () => _bookDoctor(context, doc),
                                icon: const Icon(Icons.info_outline_rounded, size: 20),
                                label: const Text('Clinic Details'),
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

          // Floating Circular SOS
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

