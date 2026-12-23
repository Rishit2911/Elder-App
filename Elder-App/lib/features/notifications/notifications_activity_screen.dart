import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../data/services/health_api_service.dart';

class NotificationsActivityScreen extends StatefulWidget {
  final int initialTab;
  final HealthApiService? healthApiService;

  const NotificationsActivityScreen({
    super.key,
    this.initialTab = 0,
    this.healthApiService,
  });

  @override
  State<NotificationsActivityScreen> createState() => _NotificationsActivityScreenState();
}

class _NotificationsActivityScreenState extends State<NotificationsActivityScreen>
    with SingleTickerProviderStateMixin {
  late final HealthApiService _healthApi;
  late final TabController _tabController;

  bool _isLoadingNotifs = true;
  bool _isLoadingActivity = true;
  String? _notifError;
  String? _activityError;
  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _activities = [];
  int _unreadCount = 0;

  @override
  void initState() {
    super.initState();
    _healthApi = widget.healthApiService ?? HealthApiService();
    _tabController = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadNotifications(), _loadActivity()]);
  }

  Future<void> _loadNotifications() async {
    setState(() {
      _isLoadingNotifs = true;
      _notifError = null;
    });
    try {
      final res = await _healthApi.fetchNotifications();
      final list = (res['notifications'] as List? ?? []).whereType<Map<String, dynamic>>().toList();
      if (mounted) {
        setState(() {
          _notifications = list;
          _unreadCount = (res['unread_count'] as num?)?.toInt() ?? 0;
          _isLoadingNotifs = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _notifError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingNotifs = false;
        });
      }
    }
  }

  Future<void> _loadActivity() async {
    setState(() {
      _isLoadingActivity = true;
      _activityError = null;
    });
    try {
      final res = await _healthApi.fetchActivityFeed();
      final list = (res['data'] as List? ?? []).whereType<Map<String, dynamic>>().toList();
      if (mounted) {
        setState(() {
          _activities = list;
          _isLoadingActivity = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _activityError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingActivity = false;
        });
      }
    }
  }

  IconData _categoryIcon(String category) {
    switch (category) {
      case 'medicine':
      case 'medicine_reminder':
      case 'medicine_missed':
        return Icons.medication_rounded;
      case 'emergency':
      case 'sos':
        return Icons.emergency_rounded;
      case 'health':
        return Icons.favorite_rounded;
      case 'family':
        return Icons.family_restroom_rounded;
      default:
        return Icons.notifications_active_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Notifications & Activity', style: AppTextStyles.titleLarge),
        actions: [
          if (_unreadCount > 0)
            TextButton(
              onPressed: () async {
                try {
                  await _healthApi.markAllNotificationsRead();
                  await _loadNotifications();
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(e.toString().replaceFirst('Exception: ', '')),
                      backgroundColor: AppColors.coralRed,
                    ),
                  );
                }
              },
              child: const Text('Mark All Read', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: _unreadCount > 0 ? 'Notifications ($_unreadCount)' : 'Notifications'),
            const Tab(text: 'Activity Feed'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildNotificationsTab(),
          _buildActivityTab(),
        ],
      ),
      floatingActionButton: const VoiceCommandButton(),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
    );
  }

  Widget _buildNotificationsTab() {
    if (_isLoadingNotifs) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_notifError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: AppColors.coralRed, size: 38),
              const SizedBox(height: 10),
              Text(_notifError!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.navy)),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _loadNotifications, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    if (_notifications.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No notifications yet. Medicine reminders, SOS updates, and care alerts will appear here.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadNotifications,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 140),
        itemCount: _notifications.length,
        itemBuilder: (ctx, idx) {
          final n = _notifications[idx];
          final isRead = n['is_read'] == true;
          final cat = n['category']?.toString() ?? 'general';
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            color: isRead ? Colors.white : AppColors.primaryLight.withAlpha(90),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              leading: CircleAvatar(
                backgroundColor: isRead ? AppColors.background : AppColors.primaryBlue,
                child: Icon(_categoryIcon(cat), color: isRead ? AppColors.primaryBlue : Colors.white, size: 20),
              ),
              title: Text(
                n['title']?.toString() ?? 'Alert',
                style: TextStyle(
                  fontWeight: isRead ? FontWeight.w600 : FontWeight.w800,
                  color: AppColors.navy,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(n['body']?.toString() ?? '', style: const TextStyle(fontSize: 13)),
              ),
              trailing: isRead
                  ? null
                  : TextButton(
                      onPressed: () async {
                        try {
                          await _healthApi.markNotificationRead(n['id'].toString());
                          await _loadNotifications();
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e.toString().replaceFirst('Exception: ', '')),
                              backgroundColor: AppColors.coralRed,
                            ),
                          );
                        }
                      },
                      child: const Text('Read'),
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildActivityTab() {
    if (_isLoadingActivity) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_activityError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: AppColors.coralRed, size: 38),
              const SizedBox(height: 10),
              Text(_activityError!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.navy)),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _loadActivity, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    if (_activities.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No recorded activities yet. Medicine logs, uploads, bookings, and family notes appear here automatically.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadActivity,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 140),
        itemCount: _activities.length,
        itemBuilder: (ctx, idx) {
          final a = _activities[idx];
          final cat = a['event_category']?.toString() ?? 'general';
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              leading: CircleAvatar(
                backgroundColor: AppColors.mintBg,
                child: Icon(_categoryIcon(cat), color: AppColors.mintGreen, size: 20),
              ),
              title: Text(
                a['event_title']?.toString() ?? 'Care Activity',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((a['description']?.toString() ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(a['description'].toString(), style: const TextStyle(fontSize: 13)),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      a['created_at']?.toString() ?? '',
                      style: const TextStyle(fontSize: 11, color: AppColors.textLight),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
