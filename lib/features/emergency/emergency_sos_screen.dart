import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/external_action_helper.dart';
import '../../core/utils/location_discovery_helper.dart';
import '../../data/models/sos_contact_model.dart';
import '../../data/services/health_api_service.dart';
import 'services/fall_detection_service.dart';
import 'widgets/fall_detection_overlay.dart';

class EmergencySosScreen extends StatefulWidget {
  final HealthApiService? apiService;
  final Future<Position> Function()? locationProvider;

  const EmergencySosScreen({
    super.key,
    this.apiService,
    this.locationProvider,
  });

  @override
  State<EmergencySosScreen> createState() => _EmergencySosScreenState();
}

class _EmergencySosScreenState extends State<EmergencySosScreen> {
  late final HealthApiService _apiService;
  late final FallDetectionService _fallDetectionService;

  List<SOSContactModel> _contacts = [];
  List<Map<String, dynamic>> _sosHistory = [];
  bool _isLoading = true;
  bool isAlertDispatched = false;
  String? _activeSosEventId;
  int _alertedContactsCount = 0;
  bool isSirenActive = false;
  Position? _currentPosition;
  String? _locationError;
  bool _isLocating = false;

  // Fall detection overlay state
  bool _isFallOverlayVisible = false;
  int _fallCountdownSeconds = 10;

  @override
  void initState() {
    super.initState();
    _apiService = widget.apiService ?? HealthApiService();
    _setupFallDetection();
    _fallDetectionService.startFallDetection();
    _loadData();
  }

  void _setupFallDetection() {
    _fallDetectionService = FallDetectionService(
      onFallDetected: _handleFallDetected,
      onFallResolved: _handleFallResolved,
    );
  }

  void _handleFallDetected(FallEvent event) {
    if (!mounted) return;

    if (event.status == FallStatus.potential) {
      setState(() {
        _isFallOverlayVisible = true;
        _fallCountdownSeconds = 10;
      });
    } else if (event.status == FallStatus.detected) {
      _triggerEmergencyDispatch();
    } else if (event.status == FallStatus.falseAlarm) {
      setState(() {
        _isFallOverlayVisible = false;
      });
    }
  }

  void _handleFallResolved() {
    if (!mounted) return;
    setState(() {
      _isFallOverlayVisible = false;
    });
  }

  void _cancelFallSOS() {
    _fallDetectionService.resolveFall();
    setState(() {
      _isFallOverlayVisible = false;
    });
  }

  void _confirmFallSOS() {
    _cancelFallSOS();
    _triggerEmergencyDispatch();
  }

  @override
  void dispose() {
    _fallDetectionService.dispose();
    super.dispose();
  }

  Future<Position?> _resolveLiveLocation() async {
    if (mounted) {
      setState(() {
        _isLocating = true;
        _locationError = null;
      });
    }

    try {
      if (widget.locationProvider != null) {
        final pos = await widget.locationProvider!();
        if (mounted) {
          setState(() {
            _currentPosition = pos;
            _isLocating = false;
          });
        }
        return pos;
      }

      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _locationError = LocationDiscoveryHelper.isInsecureWebOrigin
                ? 'Safari blocks live GPS on http:// links. Open the https:// link (or mobile app) for live SOS GPS.'
                : 'GPS is disabled. Please enable Location Services to share your live coordinates.';
            _isLocating = false;
          });
        }
        return null;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            if (LocationDiscoveryHelper.isInsecureWebOrigin) {
              _locationError =
                  'Safari blocks live GPS on http:// links. Open over https://192.168.1.12:8080 (or mobile app) to allow SOS GPS.';
            } else {
              _locationError = permission == LocationPermission.deniedForever
                  ? 'Location permission permanently denied. Please enable it in device settings.'
                  : 'Location permission denied. Please grant location access for SOS.';
            }
            _isLocating = false;
          });
        }
        return null;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 8));

      if (mounted) {
        setState(() {
          _currentPosition = pos;
          _isLocating = false;
        });
      }
      return pos;
    } catch (e) {
      if (mounted) {
        setState(() {
          _locationError = 'Unable to acquire live GPS location ($e).';
          _isLocating = false;
        });
      }
      return null;
    }
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final contacts = await _apiService.fetchEmergencyContacts();
      final history = await _apiService.fetchSOSHistory().catchError((_) => <Map<String, dynamic>>[]);
      final activeEvent = history.cast<Map<String, dynamic>?>().firstWhere(
            (e) => e?['status']?.toString() == 'active',
            orElse: () => null,
          );
      if (mounted) {
        setState(() {
          _contacts = contacts;
          _sosHistory = history;
          if (activeEvent != null) {
            isAlertDispatched = true;
            _activeSosEventId = activeEvent['id']?.toString();
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
    await _resolveLiveLocation();
  }

  Future<void> _triggerEmergencyDispatch() async {
    setState(() => _isLoading = true);
    try {
      final pos = _currentPosition ?? await _resolveLiveLocation();
      if (pos == null) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                _locationError ?? 'Live GPS coordinates are required to dispatch SOS. Please enable location access.',
              ),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 5),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      final res = await _apiService.triggerSOS(
        latitude: pos.latitude,
        longitude: pos.longitude,
        approximateAddress:
            'GPS (${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)})',
      );

      final history = await _apiService.fetchSOSHistory().catchError((_) => <Map<String, dynamic>>[]);

      setState(() {
        isAlertDispatched = true;
        _activeSosEventId = res['sos_event_id']?.toString();
        _alertedContactsCount = (res['notified_contacts_count'] as num?)?.toInt() ?? _contacts.length;
        _sosHistory = history;
        _isLoading = false;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'EMERGENCY ALERT BROADCAST DISPATCHED!\n${res['message'] ?? 'Alert sent to contacts and emergency services.'}',
            ),
            backgroundColor: AppColors.coralRed,
            duration: const Duration(seconds: 6),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to trigger SOS: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _resolveActiveSOS() async {
    if (_activeSosEventId == null) {
      setState(() => isAlertDispatched = false);
      return;
    }

    try {
      await _apiService.resolveSOS(_activeSosEventId!, 'resolved', notes: 'Senior tapped I am safe in app');
      final history = await _apiService.fetchSOSHistory().catchError((_) => <Map<String, dynamic>>[]);
      setState(() {
        isAlertDispatched = false;
        _activeSosEventId = null;
        _sosHistory = history;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Emergency incident marked as resolved.'), backgroundColor: AppColors.mintGreen),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not resolve SOS: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: AppColors.coralRed,
          ),
        );
      }
    }
  }

  void _showEditContactDialog(SOSContactModel contact) {
    final nameCtrl = TextEditingController(text: contact.name);
    final phoneCtrl = TextEditingController(text: contact.phoneNumber);
    final relCtrl = TextEditingController(text: contact.role);
    int selectedPriority = contact.isPrimary ? 1 : 2;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Edit Emergency Contact', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Contact Name *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone Number *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: relCtrl,
                  decoration: const InputDecoration(labelText: 'Relationship'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: selectedPriority,
                  decoration: const InputDecoration(labelText: 'Priority'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('Primary (1)')),
                    DropdownMenuItem(value: 2, child: Text('Secondary (2)')),
                    DropdownMenuItem(value: 3, child: Text('Backup (3)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setModalState(() => selectedPriority = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty || phoneCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                try {
                  final updated = await _apiService.updateEmergencyContact(
                    contactId: contact.id,
                    name: nameCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    relationship: relCtrl.text.trim().isEmpty ? 'Family' : relCtrl.text.trim(),
                    priority: selectedPriority,
                  );
                  if (!mounted) return;
                  setState(() {
                    final idx = _contacts.indexWhere((c) => c.id == contact.id);
                    if (idx != -1) _contacts[idx] = updated;
                  });
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Emergency contact updated.'), backgroundColor: AppColors.mintGreen),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Update failed: $e'), backgroundColor: AppColors.coralRed),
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

  void _showAddContactDialog() {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    String selectedRel = 'Family Member';
    int selectedPriority = 2;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.person_add_rounded, color: AppColors.coralRed),
              SizedBox(width: 10),
              Text('Add Emergency Contact', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Contact Name *',
                    hintText: 'e.g. Ramesh (Son)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number *',
                    hintText: 'e.g. +91 98112 33445',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedRel,
                  decoration: const InputDecoration(labelText: 'Relationship'),
                  items: const [
                    DropdownMenuItem(value: 'Family Member', child: Text('Family Member')),
                    DropdownMenuItem(value: 'Son', child: Text('Son')),
                    DropdownMenuItem(value: 'Daughter', child: Text('Daughter')),
                    DropdownMenuItem(value: 'Doctor', child: Text('Doctor')),
                    DropdownMenuItem(value: 'Neighbor', child: Text('Neighbor')),
                    DropdownMenuItem(value: 'Ambulance / Helpline', child: Text('Ambulance / Helpline')),
                  ],
                  onChanged: (val) {
                    if (val != null) setModalState(() => selectedRel = val);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.coralRed),
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty || phoneCtrl.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx);
                try {
                  await _apiService.addEmergencyContact(
                    name: nameCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    relationship: selectedRel,
                    priority: selectedPriority,
                  );
                  await _loadData();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Added ${nameCtrl.text.trim()} to emergency contacts!'),
                        backgroundColor: AppColors.mintGreen,
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed to add contact: $e'), backgroundColor: Colors.red),
                    );
                  }
                }
              },
              child: const Text('Add Contact', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteContact(SOSContactModel contact) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${contact.name}?'),
        content: const Text('Are you sure you want to remove this contact from emergency dispatch?'),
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
      await _apiService.deleteEmergencyContact(contact.id);
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Emergency contact removed.'), backgroundColor: AppColors.navy),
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

  void _callContact(SOSContactModel contact) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.phone_in_talk_rounded, color: AppColors.coralRed),
            SizedBox(width: 10),
            Text('Emergency Call', style: AppTextStyles.titleMedium),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Direct offline emergency call to:\n', style: AppTextStyles.bodyMedium),
            Text(
              contact.name,
              style: AppTextStyles.titleMedium.copyWith(color: AppColors.navy),
            ),
            const SizedBox(height: 4),
            Text(
              contact.phoneNumber,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.coralRed,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Instant 1-tap dialing to connect with help immediately.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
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
              backgroundColor: AppColors.coralRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await ExternalActionHelper.launchPhoneCall(
                context,
                contact.phoneNumber,
                contactName: contact.name,
              );
            },
            child: const Text('Call Now'),
          ),
        ],
      ),
    );
  }

  Future<void> _sendSmsWithGps([SOSContactModel? specificContact]) async {
    final target = specificContact ?? (_contacts.isNotEmpty ? _contacts.first : null);
    if (target == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Add an emergency contact first to send an SOS SMS.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    final pos = _currentPosition ?? await _resolveLiveLocation();
    if (!mounted) return;
    final body = pos != null
        ? 'EMERGENCY SOS! I need urgent help. My live GPS location: https://www.google.com/maps/search/?api=1&query=${pos.latitude.toStringAsFixed(6)},${pos.longitude.toStringAsFixed(6)}'
        : 'EMERGENCY SOS! I need urgent help right now. Please call me immediately.';

    await ExternalActionHelper.launchSmsMessage(
      context,
      target.phoneNumber,
      recipientName: target.name,
      body: body,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          backgroundColor: const Color(0xFFFFF5F5),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
              onPressed: () => Navigator.pop(context),
            ),
            title: const Text(
              'Emergency Assistance',
              style: TextStyle(
                color: AppColors.coralRed,
                fontWeight: FontWeight.w900,
                fontSize: 22,
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'Add Emergency Contact',
                icon: const Icon(Icons.person_add_alt_1_rounded, color: AppColors.coralRed, size: 26),
                onPressed: _showAddContactDialog,
              ),
            ],
          ),
          body: _isLoading
              ? const Center(child: CircularProgressIndicator(color: AppColors.coralRed))
              : RefreshIndicator(
                  onRefresh: _loadData,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Column(
                      children: [
                    // Prominent Circular SOS Hero Banner
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: AppColors.coralRed.withValues(alpha:0.3), width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.coralRed.withValues(alpha:0.12),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          // Perfectly circular hero SOS trigger
                          GestureDetector(
                            onTap: _triggerEmergencyDispatch,
                            child: Container(
                              width: 115,
                              height: 115,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.coralRed,
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.coralRed.withValues(alpha:0.45),
                                    blurRadius: 22,
                                    spreadRadius: 6,
                                  ),
                                ],
                                border: Border.all(color: Colors.white, width: 4),
                              ),
                              child: const Center(
                                child: Text(
                                  'SOS',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 34,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 2,
                                  ),
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 16),
                          const Text(
                            'Tap SOS to Alert Family & Responders',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.navy,
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Push Notifications (when configured) and GPS Coordinates sent to registered contacts.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),

                          if (isAlertDispatched) ...[
                            const SizedBox(height: 16),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: AppColors.mintBg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: AppColors.mintGreen),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.check_circle_rounded, color: AppColors.mintGreen, size: 20),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Alert Dispatched to $_alertedContactsCount Contacts!',
                                        style: const TextStyle(
                                          color: AppColors.mintGreen,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.coralRed,
                                          foregroundColor: Colors.white,
                                          minimumSize: const Size(120, 36),
                                        ),
                                        onPressed: () => _sendSmsWithGps(),
                                        icon: const Icon(Icons.sms_rounded, size: 16),
                                        label: const Text('Send GPS SMS', style: TextStyle(fontSize: 12)),
                                      ),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.navy,
                                          minimumSize: const Size(120, 36),
                                        ),
                                        onPressed: _resolveActiveSOS,
                                        child: const Text('I am Safe (Dismiss Alert)', style: TextStyle(color: Colors.white, fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Automatic Fall Detection Status & Safe Demo Test
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: AppColors.mintBg,
                            child: const Icon(Icons.personal_injury_rounded, color: AppColors.mintGreen),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _fallDetectionService.isFallDetectionActive
                                      ? 'Fall Detection: Active'
                                      : 'Fall Detection: Standby',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.navy,
                                  ),
                                ),
                                const Text(
                                  'Monitors sudden drop & impact with 10s cancel countdown',
                                  style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: _fallDetectionService.simulateFallAlert,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.coralRed,
                              side: const BorderSide(color: AppColors.coralRed),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('Test Alert', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Emergency Location & Address
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Row(
                        children: [
                          const CircleAvatar(
                            backgroundColor: AppColors.coralLight,
                            child: Icon(Icons.location_on_rounded, color: AppColors.coralRed),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Current Recorded Location',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _currentPosition != null
                                      ? 'Live GPS Location Ready'
                                      : (_isLocating ? 'Acquiring live GPS...' : 'GPS Location Unavailable'),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.navy,
                                  ),
                                ),
                                Text(
                                  _currentPosition != null
                                      ? '${_currentPosition!.latitude.toStringAsFixed(4)}, ${_currentPosition!.longitude.toStringAsFixed(4)} (Accuracy: ±${_currentPosition!.accuracy.toStringAsFixed(0)}m)'
                                      : (_locationError ?? 'Tap refresh to fetch device GPS coordinates'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _locationError != null ? AppColors.coralRed : AppColors.textLight,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh GPS location',
                            icon: const Icon(Icons.my_location_rounded, color: AppColors.primaryBlue),
                            onPressed: _resolveLiveLocation,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // DIRECT 1-TAP EMERGENCY CALLS
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Direct Emergency Calling',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _showAddContactDialog,
                          icon: const Icon(Icons.add_rounded, size: 18, color: AppColors.coralRed),
                          label: const Text('+ Add', style: TextStyle(color: AppColors.coralRed)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (_contacts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No emergency contacts found. Add one above.'),
                      )
                    else
                      ..._contacts.map((contact) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: contact.isPrimary
                                  ? AppColors.coralRed.withValues(alpha:0.5)
                                  : AppColors.cardBorder,
                              width: contact.isPrimary ? 1.5 : 1.0,
                            ),
                          ),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                            leading: CircleAvatar(
                              backgroundColor: contact.isPrimary
                                  ? AppColors.coralRed
                                  : AppColors.primaryLight,
                              child: Icon(
                                contact.icon,
                                color: contact.isPrimary ? Colors.white : AppColors.primaryBlue,
                              ),
                            ),
                            title: Text(
                              contact.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: AppColors.navy,
                              ),
                            ),
                            subtitle: Text(
                              '${contact.role} • ${contact.phoneNumber}',
                              style: AppTextStyles.bodySmall,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.sms_rounded, color: AppColors.primaryBlue, size: 20),
                                  tooltip: 'Send SOS GPS via SMS',
                                  onPressed: () => _sendSmsWithGps(contact),
                                ),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: contact.isPrimary
                                        ? AppColors.coralRed
                                        : AppColors.primaryBlue,
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size(80, 38),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                  ),
                                  onPressed: () => _callContact(contact),
                                  icon: const Icon(Icons.call_rounded, size: 16),
                                  label: const Text('Call', style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, color: AppColors.primaryBlue, size: 20),
                                  tooltip: 'Edit Contact',
                                  onPressed: () => _showEditContactDialog(contact),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.grey, size: 20),
                                  tooltip: 'Delete Contact',
                                  onPressed: () => _deleteContact(contact),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),

                    const SizedBox(height: 16),

                    // Siren / Sound alarm for home
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isSirenActive ? AppColors.coralLight : Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isSirenActive ? AppColors.coralRed : AppColors.cardBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isSirenActive
                                ? Icons.volume_up_rounded
                                : Icons.volume_off_rounded,
                            color: AppColors.coralRed,
                            size: 28,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Visual Room Beacon (Device Flash/Alert)',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.navy,
                                  ),
                                ),
                                Text(
                                  isSirenActive
                                      ? 'High-visibility SOS beacon banner active on screen'
                                      : 'Shows high-contrast visual SOS banner while active (no hardware siren)',
                                  style: AppTextStyles.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: isSirenActive,
                            activeThumbColor: AppColors.coralRed,
                            onChanged: (val) {
                              setState(() {
                                isSirenActive = val;
                              });
                            },
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),

                    // Live SOS History from PostgreSQL
                    if (_sosHistory.isNotEmpty) ...[
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Recent Emergency SOS Logs',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.navy,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      ..._sosHistory.take(5).map((ev) {
                        final isAct = ev['status'] == 'active';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isAct ? AppColors.coralRed.withValues(alpha:0.5) : AppColors.cardBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isAct ? Icons.warning_rounded : Icons.check_circle_rounded,
                                color: isAct ? AppColors.coralRed : AppColors.mintGreen,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'SOS Alert - ${ev['status'].toString().toUpperCase()}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: isAct ? AppColors.coralRed : AppColors.navy,
                                      ),
                                    ),
                                    Text(
                                      '${ev['address']} (${ev['latitude']}, ${ev['longitude']})',
                                      style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                ev['triggered_at'] != null && ev['triggered_at'].toString().length >= 16
                                    ? ev['triggered_at'].toString().substring(11, 16)
                                    : '',
                                style: const TextStyle(fontSize: 11, color: AppColors.textLight),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 20),
                    ],
                  ],
                ),
              ),
            ),
        ),
        // Fall Detection Overlay
        if (_isFallOverlayVisible)
          FallDetectionOverlay(
            countdownSeconds: _fallCountdownSeconds,
            onCancelSOS: _cancelFallSOS,
            onConfirmSOS: _confirmFallSOS,
          ),
      ],
    );
  }
}
