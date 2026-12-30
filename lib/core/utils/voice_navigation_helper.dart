import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../../data/services/api_service.dart';
import '../../data/services/speech_service.dart';
import 'wake_word_helper.dart';
import '../../features/emergency/emergency_sos_screen.dart';
import '../../features/notifications/notifications_activity_screen.dart';
import '../../features/senior/assistant/ai_assistant_screen.dart';
import '../../features/senior/caregiver_booking/book_caregiver_screen.dart';
import '../../features/senior/doctor/doctor_consultation_screen.dart';
import '../../features/senior/health_records/health_records_screen.dart';
import '../../features/senior/hospitals/nearby_hospitals_screen.dart';
import '../../features/senior/medicines/medicines_screen.dart';
import '../../features/senior/profile/senior_settings_screen.dart';
import '../../features/senior/subscriptions/subscription_plans_screen.dart';

class VoiceNavigationHelper {
  /// Executes an explicit voice navigation target returned by RAM AI Assistant
  /// across any screen in the application.
  static Future<bool> navigateToTarget(
    BuildContext context,
    String? target, {
    ValueChanged<int>? onSelectSeniorTab,
  }) async {
    if (target == null || target.isEmpty || !context.mounted) return false;

    switch (target.toLowerCase()) {
      case 'medicines':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const MedicinesScreen()));
        return true;
      case 'health_records':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const HealthRecordsScreen()));
        return true;
      case 'book_caregiver':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const BookCaregiverScreen()));
        return true;
      case 'doctors':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const DoctorConsultationScreen()));
        return true;
      case 'hospitals':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const NearbyHospitalsScreen()));
        return true;
      case 'subscriptions':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionPlansScreen()));
        return true;
      case 'profile':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const SeniorSettingsScreen()));
        return true;
      case 'home':
        if (onSelectSeniorTab != null) {
          onSelectSeniorTab(0);
          return true;
        }
        return false;
      case 'reminders':
        if (onSelectSeniorTab != null) {
          onSelectSeniorTab(1);
          return true;
        }
        return false;
      case 'notifications':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const NotificationsActivityScreen(initialTab: 0)),
        );
        return true;
      case 'activity':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const NotificationsActivityScreen(initialTab: 1)),
        );
        return true;
      case 'sos':
      case 'show_sos':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const EmergencySosScreen()));
        return true;
      case 'family':
        if (onSelectSeniorTab != null) {
          onSelectSeniorTab(3);
          return true;
        }
        return false;
      default:
        return false;
    }
  }
}

/// Global senior-friendly voice navigation & command launcher accessible across screens.
class VoiceCommandButton extends StatelessWidget {
  final ValueChanged<int>? onSelectSeniorTab;
  final ApiService? apiService;
  final SpeechService? speechService;

  const VoiceCommandButton({
    super.key,
    this.onSelectSeniorTab,
    this.apiService,
    this.speechService,
  });

  @override
  Widget build(BuildContext context) {
    final coordinator = WakeWordCoordinator();
    return AnimatedBuilder(
      animation: coordinator,
      builder: (context, _) {
        final phase = coordinator.phase;
        final isAwake = phase == WakeWordPhase.awakeListening;
        final isActive = phase != WakeWordPhase.off;

        String? chipLabel;
        if (phase == WakeWordPhase.standby) {
          chipLabel = 'Say "Beta"...';
        } else if (phase == WakeWordPhase.awakeListening) {
          chipLabel = coordinator.heardPreview.isNotEmpty
              ? 'Heard: "${coordinator.heardPreview}"'
              : 'Beta listening... Speak now';
        } else if (phase == WakeWordPhase.processing) {
          chipLabel = 'Beta processing...';
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isActive && chipLabel != null)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: isAwake ? AppColors.warmAmberBg : AppColors.mintBg,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isAwake ? AppColors.warmAmber : AppColors.mintGreen,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(20),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isAwake ? Icons.graphic_eq_rounded : Icons.hearing_rounded,
                      size: 16,
                      color: isAwake ? const Color(0xFFB45309) : const Color(0xFF1B5E20),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 210),
                      child: Text(
                        chipLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: isAwake ? const Color(0xFFB45309) : const Color(0xFF1B5E20),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.extended(
                  heroTag: null,
                  backgroundColor: AppColors.primaryBlue,
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.mic_rounded),
                  label: const Text('Speak / बोलें', style: TextStyle(fontWeight: FontWeight.w800)),
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                      ),
                      builder: (_) => _GlobalVoiceCommandSheet(
                        parentContext: context,
                        onSelectSeniorTab: onSelectSeniorTab,
                        api: apiService ?? ApiService(),
                        speech: speechService ?? SpeechService(),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 8),
                Material(
                  color: isActive ? AppColors.mintGreen : Colors.white,
                  elevation: 4,
                  borderRadius: BorderRadius.circular(24),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () async {
                      final ok = await coordinator.toggle(
                        context: context,
                        speechService: speechService,
                        apiService: apiService,
                        onSelectSeniorTab: onSelectSeniorTab,
                      );
                      if (!ok && coordinator.lastError != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(coordinator.lastError!),
                            backgroundColor: AppColors.coralRed,
                            duration: const Duration(seconds: 5),
                          ),
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: isActive ? AppColors.mintGreen : AppColors.primaryBlue,
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isActive ? Icons.record_voice_over_rounded : Icons.hearing_rounded,
                            size: 18,
                            color: isActive ? Colors.white : AppColors.primaryBlue,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isActive ? 'Beta ON' : 'Hey Beta',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: isActive ? Colors.white : AppColors.primaryBlue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _GlobalVoiceCommandSheet extends StatefulWidget {
  final BuildContext parentContext;
  final ValueChanged<int>? onSelectSeniorTab;
  final ApiService api;
  final SpeechService speech;

  const _GlobalVoiceCommandSheet({
    required this.parentContext,
    required this.onSelectSeniorTab,
    required this.api,
    required this.speech,
  });

  @override
  State<_GlobalVoiceCommandSheet> createState() => _GlobalVoiceCommandSheetState();
}

class _GlobalVoiceCommandSheetState extends State<_GlobalVoiceCommandSheet> {
  final TextEditingController _cmdController = TextEditingController();
  bool _isListening = false;
  bool _isSending = false;
  String? _statusText;
  String? _replyText;
  Timer? _autoCommitTimer;

  static const _quickCommands = [
    'Show my medicines',
    'Meri medicines dikhao',
    'Show my health records',
    'Book a caregiver',
    'Notifications dikhao',
    'Open profile',
  ];

  @override
  void initState() {
    super.initState();
    widget.speech.onListeningStopped = () {
      if (mounted && _isListening) {
        setState(() => _isListening = false);
      }
    };
    if (!kIsWeb) {
      widget.speech.initialize();
    }
  }

  @override
  void dispose() {
    _autoCommitTimer?.cancel();
    _cmdController.dispose();
    widget.speech.stopListening();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    _autoCommitTimer?.cancel();
    if (_isListening) {
      await widget.speech.stopListening();
      if (mounted) setState(() => _isListening = false);
      if (_cmdController.text.trim().isNotEmpty) {
        await _runCommand(_cmdController.text);
      }
      return;
    }
    if (WakeWordCoordinator().isEnabled) {
      await WakeWordCoordinator().stop();
    }
    widget.speech.onListeningStopped = () {
      if (mounted && _isListening) {
        setState(() => _isListening = false);
      }
    };
    setState(() {
      _isListening = true;
      _statusText = 'Listening... Speak in Hindi or English (say "Beta ..." or command)';
    });
    final ok = await widget.speech.startListening(
      onResult: (text) {
        if (!mounted) return;
        setState(() => _cmdController.text = text);
        _autoCommitTimer?.cancel();
        _autoCommitTimer = Timer(const Duration(milliseconds: 1400), () {
          if (mounted && _isListening && _cmdController.text.trim().isNotEmpty && !_isSending) {
            widget.speech.stopListening();
            setState(() => _isListening = false);
            _runCommand(_cmdController.text);
          }
        });
      },
      onError: (err) {
        _autoCommitTimer?.cancel();
        if (!mounted) return;
        setState(() {
          _isListening = false;
          _statusText = err;
        });
      },
    );
    if (!ok && mounted) {
      setState(() => _isListening = false);
    }
  }

  Future<void> _runCommand(String text) async {
    _autoCommitTimer?.cancel();
    final trimmed = WakeWordHelper.stripOptionalWakePrefix(text);
    if (trimmed.isEmpty) return;
    setState(() {
      _isSending = true;
      _statusText = 'Understanding request...';
    });
    try {
      final lang = RegExp(r'[\u0900-\u097F]').hasMatch(trimmed) ? 'hi' : 'auto';
      final res = await widget.api.chatWithAssistant(message: trimmed, language: lang);
      final reply = (res['reply_text'] ?? res['response_text'] ?? '').toString();
      final navTarget = (res['navigation_target'] ?? res['action_triggered'])?.toString();

      if (mounted) {
        setState(() {
          _isSending = false;
          _replyText = reply;
          _statusText = null;
        });
      }
      if (reply.isNotEmpty) {
        widget.speech.speak(reply);
      }

      final actionCard = res['action_card'] as Map<String, dynamic>?;
      if (actionCard != null && mounted) {
        await _promptActionConfirmation(actionCard);
        return;
      }

      if (navTarget != null && navTarget.isNotEmpty && mounted) {
        Navigator.pop(context);
        await VoiceNavigationHelper.navigateToTarget(
          widget.parentContext,
          navTarget,
          onSelectSeniorTab: widget.onSelectSeniorTab,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSending = false;
          _statusText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _promptActionConfirmation(Map<String, dynamic> card) async {
    final actionId = card['action_id']?.toString() ?? '';
    final token = card['confirmation_token']?.toString() ?? '';
    final title = card['title']?.toString() ?? 'Confirm Action';
    final desc = card['description']?.toString() ?? '';
    if (actionId.isEmpty || token.isEmpty) return;

    await showDialog(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(desc),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(dlgCtx);
              try {
                await widget.api.confirmAssistantAction(
                  actionId: actionId,
                  confirmationToken: token,
                  decision: 'cancel',
                );
                if (mounted) setState(() => _replyText = 'Action cancelled.');
              } catch (e) {
                if (mounted) {
                  setState(() => _statusText = e.toString().replaceFirst('Exception: ', ''));
                }
              }
            },
            child: Text(card['cancel_label']?.toString() ?? 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(dlgCtx);
              try {
                final exec = await widget.api.confirmAssistantAction(
                  actionId: actionId,
                  confirmationToken: token,
                  decision: 'confirm',
                );
                if (!mounted) return;
                final failed = exec['confirmation_status'] == 'failed' ||
                    (exec['error_message']?.toString().isNotEmpty == true);
                final ok = !failed &&
                    (exec['confirmation_status'] == 'executed' ||
                        exec['success'] == true ||
                        exec['message'] != null);
                final msg = ok
                    ? (exec['result_summary'] ?? exec['message'] ?? 'Action completed.')
                    : (exec['error_message'] ?? exec['result_summary'] ?? 'Action failed.');
                setState(() => _replyText = msg.toString());
              } catch (e) {
                if (mounted) {
                  setState(() => _statusText = e.toString().replaceFirst('Exception: ', ''));
                }
              }
            },
            child: Text(card['confirm_label']?.toString() ?? 'Confirm'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.graphic_eq_rounded, color: AppColors.primaryBlue, size: 28),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Voice Navigation & Beta Assistant',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  Navigator.push(
                    widget.parentContext,
                    MaterialPageRoute(builder: (_) => const AIAssistantScreen()),
                  );
                },
                child: const Text('Full Chat'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _quickCommands
                .map(
                  (cmd) => ActionChip(
                    label: Text(cmd, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    onPressed: _isSending ? null : () => _runCommand(cmd),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cmdController,
                  decoration: const InputDecoration(
                    hintText: 'Speak or type ("Meri medicines dikhao")',
                  ),
                  onSubmitted: _runCommand,
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: _isListening ? AppColors.coralRed : AppColors.mintGreen,
                ),
                onPressed: _toggleMic,
                icon: Icon(_isListening ? Icons.stop_rounded : Icons.mic_rounded),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                onPressed: _isSending ? null : () => _runCommand(_cmdController.text),
                icon: _isSending
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
              ),
            ],
          ),
          if (_statusText != null) ...[
            const SizedBox(height: 8),
            Text(_statusText!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          ],
          if (_replyText != null && _replyText!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(_replyText!, style: const TextStyle(fontSize: 14, color: AppColors.navy, fontWeight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }
}
