import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../data/services/health_api_service.dart';
import '../emergency/services/fall_detection_service.dart';
import '../emergency/widgets/fall_detection_overlay.dart';
import 'tabs/home_tab.dart';
import 'tabs/reminders_tab.dart';
import 'tabs/insights_tab.dart';
import 'tabs/family_tab.dart';
import 'tabs/more_tab.dart';

class SeniorDashboardScreen extends StatefulWidget {
  final int initialTab;

  const SeniorDashboardScreen({
    super.key,
    this.initialTab = 0,
  });

  @override
  State<SeniorDashboardScreen> createState() => _SeniorDashboardScreenState();
}

class _SeniorDashboardScreenState extends State<SeniorDashboardScreen> {
  late int _selectedIndex;
  late final FallDetectionService _fallDetectionService;
  bool _isFallOverlayVisible = false;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTab;
    _fallDetectionService = FallDetectionService(
      onFallDetected: _onFallDetected,
      onFallResolved: () {
        if (mounted) {
          setState(() => _isFallOverlayVisible = false);
        }
      },
    )..startFallDetection();
  }

  @override
  void dispose() {
    _fallDetectionService.dispose();
    super.dispose();
  }

  void _onFallDetected(FallEvent event) {
    if (!mounted) return;
    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!routeIsCurrent) return;

    if (event.status == FallStatus.potential) {
      setState(() => _isFallOverlayVisible = true);
    } else if (event.status == FallStatus.detected) {
      _dispatchAutomaticFallSos();
    } else if (event.status == FallStatus.falseAlarm) {
      setState(() => _isFallOverlayVisible = false);
    }
  }

  void _cancelFallAlert() {
    _fallDetectionService.resolveFall();
    if (mounted) {
      setState(() => _isFallOverlayVisible = false);
    }
  }

  Future<void> _confirmFallSos() async {
    _cancelFallAlert();
    await _dispatchAutomaticFallSos();
  }

  Future<void> _dispatchAutomaticFallSos() async {
    try {
      double lat = 0.0;
      double lng = 0.0;
      String approxAddress = 'Automatic Fall Detection Alert';

      try {
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (serviceEnabled) {
          var permission = await Geolocator.checkPermission();
          if (permission == LocationPermission.always ||
              permission == LocationPermission.whileInUse) {
            final pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
            ).timeout(const Duration(seconds: 6));
            lat = pos.latitude;
            lng = pos.longitude;
            approxAddress = 'Fall Alert GPS (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})';
          }
        }
      } catch (_) {}

      await HealthApiService().triggerSOS(
        latitude: lat,
        longitude: lng,
        approximateAddress: approxAddress,
        triggerSource: 'fall_detection',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('FALL DETECTED! Emergency SOS dispatched to your family & responders.'),
            backgroundColor: AppColors.coralRed,
            duration: Duration(seconds: 6),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fall detected, could not reach server: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _onTabTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pages = [
      HomeTab(onNavigateTab: _onTabTapped),
      const RemindersTab(),
      const InsightsTab(),
      const FamilyTab(),
      const MoreTab(),
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          // Background Gradient Tint
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFFEAF5FF),
                  Color(0xFFFFFEF7),
                  Color(0xFFF0F7FF),
                ],
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: IndexedStack(
                index: _selectedIndex,
                children: pages,
              ),
            ),
          ),

          // App-wide Voice Navigation & RAM Command trigger
          Positioned(
            left: 18,
            bottom: 88,
            child: VoiceCommandButton(onSelectSeniorTab: _onTabTapped),
          ),

          // REQUIREMENT 7: Consistent circular floating SOS button across tabs!
          // Positioned above the bottom navigation bar without overlapping content
          Positioned(
            right: 18,
            bottom: 88,
            child: const CircularSOSButton(),
          ),

          if (_isFallOverlayVisible)
            FallDetectionOverlay(
              countdownSeconds: 10,
              onCancelSOS: _cancelFallAlert,
              onConfirmSOS: _confirmFallSos,
            ),
        ],
      ),
      bottomNavigationBar: _buildBottomNavigationBar(),
    );
  }

  Widget _buildBottomNavigationBar() {
    const items = [
      (Icons.home_rounded, 'Home'),
      (Icons.calendar_month_rounded, 'Reminders'),
      (Icons.bar_chart_rounded, 'Insights'),
      (Icons.people_rounded, 'My Family'),
      (Icons.grid_view_rounded, 'More'),
    ];

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [
          BoxShadow(
            color: Color(0x180E2B54),
            blurRadius: 16,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(items.length, (index) {
              final isSelected = _selectedIndex == index;
              final item = items[index];
              final color = isSelected ? AppColors.primaryBlue : const Color(0xFF8192AB);

              return Expanded(
                child: InkWell(
                  onTap: () => _onTabTapped(index),
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: EdgeInsets.symmetric(
                            horizontal: isSelected ? 12 : 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected ? AppColors.primaryLight : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            item.$1,
                            color: color,
                            size: 24,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

