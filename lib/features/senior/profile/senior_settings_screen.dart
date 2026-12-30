import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/user_model.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../core/utils/auth_navigation_helper.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../subscriptions/subscription_management_screen.dart';

class SeniorSettingsScreen extends StatefulWidget {
  const SeniorSettingsScreen({super.key});

  @override
  State<SeniorSettingsScreen> createState() => _SeniorSettingsScreenState();
}

class _SeniorSettingsScreenState extends State<SeniorSettingsScreen> {
  bool _largeTextEnabled = true;
  bool _voiceAnnouncements = true;
  bool _emergencyReminders = true;
  String _selectedLanguage = 'English / हिंदी';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _largeTextEnabled = prefs.getBool('pref_large_text') ?? true;
        _voiceAnnouncements = prefs.getBool('pref_voice_announcements') ?? true;
        _emergencyReminders = prefs.getBool('pref_emergency_reminders') ?? true;
        _selectedLanguage = prefs.getString('pref_app_language') ?? 'English / हिंदी';
      });
    } catch (_) {}
  }

  Future<void> _savePref(String key, Object value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is String) {
        await prefs.setString(key, value);
      }
    } catch (_) {}
  }

  Future<void> _pickLanguage() async {
    const options = ['English / हिंदी', 'English', 'हिंदी (Hindi)', 'Hinglish'];
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Select Preferred Language', style: TextStyle(fontWeight: FontWeight.w800)),
        children: options
            .map(
              (opt) => SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, opt),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(opt, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    if (opt == _selectedLanguage)
                      const Icon(Icons.check_circle_rounded, color: AppColors.primaryBlue, size: 18),
                  ],
                ),
              ),
            )
            .toList(),
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _selectedLanguage = chosen);
      await _savePref('pref_app_language', chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Profile & Settings', style: AppTextStyles.titleLarge),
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
                // Senior User Profile Card
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.cardBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(10),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.primaryBlue, width: 3),
                        ),
                        child: ClipOval(
                          child: Image.asset(
                            'assets/images/dadaji_profile.png',
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.elderly_rounded,
                              size: 44,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AuthApiService().currentUser?.fullName.isNotEmpty == true
                                  ? AuthApiService().currentUser!.fullName
                                  : 'SeniorCare Member',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppColors.navy,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              AuthApiService().currentUser?.phoneNumber.isNotEmpty == true
                                  ? AuthApiService().currentUser!.phoneNumber
                                  : (AuthApiService().currentUser?.email ?? 'Authenticated Account'),
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Role: ${(AuthApiService().currentUser?.role.name ?? 'senior').toUpperCase()}',
                              style: const TextStyle(fontSize: 12, color: AppColors.primaryBlue, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),

                // Accessibility Settings
                const Text(
                  'Senior Accessibility & Preferences',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 10),

                Material(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: AppColors.cardBorder),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SwitchListTile(
                        value: _largeTextEnabled,
                        activeThumbColor: AppColors.primaryBlue,
                        title: const Text('Senior Large Text Mode', style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: const Text('Enlarges text elements across all views for comfortable reading'),
                        onChanged: (val) {
                          setState(() {
                            _largeTextEnabled = val;
                          });
                          _savePref('pref_large_text', val);
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        value: _voiceAnnouncements,
                        activeThumbColor: AppColors.primaryBlue,
                        title: const Text('Voice Reminders & Readout', style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: const Text('Reads aloud medication timings and appointments via Beta'),
                        onChanged: (val) {
                          setState(() {
                            _voiceAnnouncements = val;
                          });
                          _savePref('pref_voice_announcements', val);
                        },
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        value: _emergencyReminders,
                        activeThumbColor: AppColors.coralRed,
                        title: const Text('Emergency Quick Access Reminders', style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: const Text('Keeps high-visibility SOS shortcut and missed-dose checkups enabled'),
                        onChanged: (val) {
                          setState(() {
                            _emergencyReminders = val;
                          });
                          _savePref('pref_emergency_reminders', val);
                        },
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.workspace_premium_rounded, color: Color(0xFFD97706)),
                        title: const Text('Care Membership & Billing', style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: const Text('View active plan, renewals, and receipts'),
                        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const SubscriptionManagementScreen()),
                          );
                        },
                      ),
                      const Divider(height: 1),
                      ListTile(
                        title: const Text('App Language', style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(_selectedLanguage),
                        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                        onTap: _pickLanguage,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 22),

                // Log out button
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.coralRed,
                      side: const BorderSide(color: AppColors.coralRed),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: () async {
                      await performSignOut(
                        context,
                        initialRole: AuthApiService().currentUser?.role ?? UserRole.senior,
                      );
                    },
                    icon: const Icon(Icons.logout_rounded),
                    label: const Text('Sign Out', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  ),
                ),
              ],
            ),
          ),

          const Positioned(
            left: 18,
            bottom: 30,
            child: VoiceCommandButton(),
          ),
          // Floating circular SOS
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
