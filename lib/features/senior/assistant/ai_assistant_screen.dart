import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../core/utils/wake_word_helper.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/chat_message_model.dart';
import '../../../data/services/api_service.dart';
import '../../../data/services/speech_service.dart';

class AIAssistantScreen extends StatefulWidget {
  final ApiService? apiService;
  final SpeechService? speechService;

  const AIAssistantScreen({
    super.key,
    this.apiService,
    this.speechService,
  });

  @override
  State<AIAssistantScreen> createState() => _AIAssistantScreenState();
}

class _AIAssistantScreenState extends State<AIAssistantScreen> with SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final ApiService _api;
  late final SpeechService _speech;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  bool _isLoading = false;
  bool _isListening = false;
  bool _autoReadoutEnabled = true;
  String? _currentlySpeakingId;
  String? _conversationId;
  String? _selectedSeniorId;
  String? _lastClarificationPrompt;
  List<Map<String, dynamic>> _candidateSeniors = [];
  Timer? _voiceAutoSendTimer;
  final WakeWordCoordinator _wakeCoordinator = WakeWordCoordinator();

  final List<ChatMessageModel> _messages = [];

  final List<String> _quickPrompts = [
    'Did I take my morning medicine?',
    'What was my last BP reading?',
    'When is my next doctor visit?',
    'Emergency helpline numbers',
    'कॉल परिवार (Call family)',
  ];

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _speech = widget.speechService ?? SpeechService();
    _initPulseAnimation();
    _initSpeechEngine();
    _loadInitialHistory();
  }

  void _initPulseAnimation() {
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.25).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  Future<void> _initSpeechEngine() async {
    if (!kIsWeb) {
      await _speech.initialize();
    }

    _speech.onSpeakingStarted = () {
      if (mounted) setState(() {});
    };

    _speech.onSpeakingCompleted = () {
      if (mounted) {
        setState(() {
          _currentlySpeakingId = null;
        });
      }
    };

    _speech.onListeningStopped = () {
      if (mounted && _isListening) {
        setState(() {
          _isListening = false;
        });
      }
    };

    _wakeCoordinator.attachUi(
      context: context,
      speechService: _speech,
      apiService: _api,
      onCustomChatResult: _onWakeWordCommandResult,
    );
  }

  void _onWakeWordCommandResult(String spokenCommand, Map<String, dynamic> res) {
    if (!mounted) return;
    if (res['conversation_id'] != null) {
      _conversationId = res['conversation_id'].toString();
    } else if (res['session_id'] != null) {
      _conversationId = res['session_id'].toString();
    }
    final replyText = (res['reply_text'] ?? res['response_text'] ?? 'Done.').toString();
    final intent = res['detected_intent']?.toString();
    final audioUrl = res['audio_tts_url']?.toString();
    final actionCard = res['action_card'] as Map<String, dynamic>?;
    final navTarget = (res['navigation_target'] ?? res['action_triggered'])?.toString();

    final userMsg = ChatMessageModel(
      id: 'user-wake-${DateTime.now().millisecondsSinceEpoch}',
      text: spokenCommand,
      sender: MessageSender.user,
      timestamp: DateTime.now(),
      status: MessageDeliveryStatus.sent,
    );
    final assistantMsg = ChatMessageModel(
      id: 'ram-wake-${DateTime.now().millisecondsSinceEpoch}',
      text: replyText,
      sender: MessageSender.assistant,
      timestamp: DateTime.now(),
      intent: intent,
      audioTtsUrl: audioUrl,
      actionCard: actionCard,
    );

    setState(() {
      _messages.add(userMsg);
      _messages.add(assistantMsg);
    });
    _scrollToBottom();

    if (_autoReadoutEnabled) {
      _speakMessage(assistantMsg);
    }
    if (actionCard == null && navTarget != null && navTarget.isNotEmpty) {
      VoiceNavigationHelper.navigateToTarget(context, navTarget);
    }
  }

  void _addWelcomeGreeting() {
    _messages.add(
      ChatMessageModel(
        id: 'msg-welcome-0',
        text: 'नमस्ते! I am Beta, your personal AI healthcare companion. '
            'You can ask me about your medicines, blood pressure, doctor visits, '
            'or press the microphone to talk to me in Hindi or English.',
        sender: MessageSender.assistant,
        timestamp: DateTime.now().subtract(const Duration(minutes: 1)),
        intent: 'greeting',
      ),
    );
  }

  Future<void> _loadInitialHistory() async {
    _addWelcomeGreeting();
    try {
      final res = await _api.getChatHistory();
      final rawMessages = res['messages'];
      if (rawMessages is List && rawMessages.isNotEmpty) {
        final loaded = <ChatMessageModel>[];
        for (int i = 0; i < rawMessages.length; i++) {
          final item = rawMessages[i];
          if (item is Map<String, dynamic>) {
            final roleStr = (item['role'] ?? 'assistant').toString();
            loaded.add(
              ChatMessageModel(
                id: (item['id'] ?? 'hist-$i').toString(),
                text: (item['text'] ?? '').toString(),
                sender: roleStr == 'user' ? MessageSender.user : MessageSender.assistant,
                timestamp: DateTime.tryParse(
                      (item['timestamp'] ?? item['created_at'] ?? '').toString(),
                    ) ??
                    DateTime.now(),
                intent: item['detected_intent']?.toString(),
              ),
            );
          }
        }
        if (loaded.isNotEmpty && mounted) {
          setState(() {
            _messages
              ..clear()
              ..addAll(loaded);
          });
          _scrollToBottom();
        }
      }
    } catch (e) {
      debugPrint('[AIAssistantScreen] History load skipped/offline: $e');
    }
  }

  @override
  void dispose() {
    _voiceAutoSendTimer?.cancel();
    _wakeCoordinator.detachUi(customHandler: _onWakeWordCommandResult);
    _pulseController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _speech.stopSpeaking();
    _speech.stopListening();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 60,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendQuery(String query) async {
    _voiceAutoSendTimer?.cancel();
    final cleanQuery = WakeWordHelper.stripOptionalWakePrefix(query);
    if (cleanQuery.isEmpty) return;

    // Stop active TTS or STT
    await _speech.stopSpeaking();
    if (_isListening) {
      await _speech.stopListening();
      setState(() => _isListening = false);
    }

    final userMsg = ChatMessageModel(
      id: 'user-${DateTime.now().millisecondsSinceEpoch}',
      text: cleanQuery,
      sender: MessageSender.user,
      timestamp: DateTime.now(),
      status: MessageDeliveryStatus.sent,
    );

    setState(() {
      _messages.add(userMsg);
      _textController.clear();
      _isLoading = true;
    });
    _scrollToBottom();

    try {
      // 1. Call Backend FastAPI Assistant Endpoint: POST /api/v1/assistant/chat
      final detectedLang = RegExp(r'[\u0900-\u097F]').hasMatch(cleanQuery) ? 'hi' : 'auto';
      final res = await _api.chatWithAssistant(
        message: cleanQuery,
        seniorId: _selectedSeniorId,
        conversationId: _conversationId,
        language: detectedLang,
      );
      if (res['conversation_id'] != null) {
        _conversationId = res['conversation_id'].toString();
      } else if (res['session_id'] != null) {
        _conversationId = res['session_id'].toString();
      }
      final candidates = (res['candidate_seniors'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList() ??
          const [];
      final needsClarification = res['requires_clarification'] == true && candidates.isNotEmpty;
      final replyText = res['reply_text'] ??
          res['response_text'] ??
          'Your request has been recorded.';
      final intent = res['detected_intent']?.toString();
      final audioUrl = res['audio_tts_url']?.toString();
      final actionCard = res['action_card'] as Map<String, dynamic>?;
      final navTarget = (res['navigation_target'] ?? res['action_triggered'])?.toString();

      final assistantMsg = ChatMessageModel(
        id: 'ram-${DateTime.now().millisecondsSinceEpoch}',
        text: replyText.toString(),
        sender: MessageSender.assistant,
        timestamp: DateTime.now(),
        intent: intent,
        audioTtsUrl: audioUrl,
        actionCard: actionCard,
      );

      if (!mounted) return;
      setState(() {
        _messages.add(assistantMsg);
        _isLoading = false;
        _candidateSeniors = needsClarification ? candidates : [];
        _lastClarificationPrompt = needsClarification ? cleanQuery : null;
      });
      _scrollToBottom();

      // Read aloud automatically if enabled for senior convenience
      if (_autoReadoutEnabled) {
        _speakMessage(assistantMsg);
      }

      if (actionCard == null && navTarget != null && navTarget.isNotEmpty) {
        await VoiceNavigationHelper.navigateToTarget(context, navTarget);
      }
    } catch (e) {
      debugPrint('[AIAssistantScreen] Backend chat error: $e');

      // Honest offline fallback: never fabricate medicines, vitals, or doctor visits
      final qLower = cleanQuery.toLowerCase();
      final isDevanagari = RegExp(r'[\u0900-\u097F]').hasMatch(cleanQuery);
      String fallbackAnswer;
      String fallbackIntent = 'offline_error';

      if (qLower.contains('emergency') || qLower.contains('sos') || qLower.contains('मदद') || qLower.contains('ambulance')) {
        fallbackIntent = 'emergency_query';
        fallbackAnswer = isDevanagari
            ? 'आप अभी ऑफ़लाइन हैं, लेकिन आपातकालीन सहायता के लिए कृपया नीचे दिया गया लाल SOS बटन दबाएं या 112 / 108 डायल करें।'
            : 'You appear to be offline. For immediate emergency help, press the red SOS button below or dial 112 / 108.';
      } else {
        fallbackAnswer = isDevanagari
            ? 'मैं अभी सर्वर से जुड़ नहीं पा रहा हूँ (ऑफ़लाइन)। आपका स्वास्थ्य डेटा देखने के लिए कृपया इंटरनेट कनेक्शन जांचें और पुनः प्रयास करें।'
            : 'I cannot reach the server right now (offline), so I cannot check your live health records. Please check your internet connection and try again.';
      }

      final fallbackMsg = ChatMessageModel(
        id: 'ram-offline-${DateTime.now().millisecondsSinceEpoch}',
        text: fallbackAnswer,
        sender: MessageSender.assistant,
        timestamp: DateTime.now(),
        intent: fallbackIntent,
      );

      if (!mounted) return;
      setState(() {
        _messages.add(fallbackMsg);
        _isLoading = false;
      });
      _scrollToBottom();

      if (_autoReadoutEnabled) {
        _speakMessage(fallbackMsg);
      }
    }
  }

  Future<void> _toggleVoiceRecording() async {
    _voiceAutoSendTimer?.cancel();
    if (_isListening) {
      await _speech.stopListening();
      setState(() => _isListening = false);
      if (_textController.text.trim().isNotEmpty) {
        await _sendQuery(_textController.text);
      }
      return;
    }

    if (_wakeCoordinator.isEnabled) {
      await _wakeCoordinator.stop();
    }
    _speech.onListeningStopped = () {
      if (mounted) setState(() => _isListening = false);
    };

    final success = await _speech.startListening(
      onResult: (spokenText) {
        if (!mounted) return;
        setState(() {
          _textController.text = spokenText;
        });
        _voiceAutoSendTimer?.cancel();
        _voiceAutoSendTimer = Timer(const Duration(milliseconds: 1400), () {
          if (mounted && _isListening && _textController.text.trim().isNotEmpty && !_isLoading) {
            _sendQuery(_textController.text);
          }
        });
      },
      onError: (errorMsg) {
        _voiceAutoSendTimer?.cancel();
        if (!mounted) return;
        setState(() => _isListening = false);
        _showPermissionOrErrorDialog(errorMsg);
      },
    );

    if (success && mounted) {
      setState(() => _isListening = true);
    }
  }

  void _speakMessage(ChatMessageModel msg) {
    if (_currentlySpeakingId == msg.id && _speech.isSpeaking) {
      _speech.stopSpeaking();
      setState(() => _currentlySpeakingId = null);
    } else {
      setState(() => _currentlySpeakingId = msg.id);
      _speech.speak(msg.text);
    }
  }

  void _showPermissionOrErrorDialog(String message) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.mic_off_rounded, color: AppColors.coralRed, size: 28),
            SizedBox(width: 10),
            Text('Microphone Notice', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 15, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  void _confirmClearConversation() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: AppColors.coralRed, size: 26),
            SizedBox(width: 8),
            Text('Clear Conversation?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ],
        ),
        content: const Text(
          'Do you want to clear your conversation history with Beta? This will reset the current screen.',
          style: TextStyle(fontSize: 15, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.coralRed,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                // Call backend clear endpoint if available
                await _api.clearChatHistory();
              } catch (_) {}

              if (!mounted) return;
              setState(() {
                _messages.clear();
                _addWelcomeGreeting();
                _speech.stopSpeaking();
              });

              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Conversation cleared successfully'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            child: const Text('Clear', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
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
        backgroundColor: Colors.white,
        elevation: 1,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.navy),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Stack(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.mintBg,
                    border: Border.all(color: AppColors.mintGreen, width: 2),
                  ),
                  child: const Center(
                    child: Icon(Icons.psychology_rounded, color: AppColors.mintGreen, size: 26),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: AppColors.mintGreen,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Beta AI Assistant',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: AppColors.navy,
                    ),
                  ),
                  SizedBox(height: 1),
                  Text(
                    'Senior Care • Voice & Vernacular Companion',
                    style: TextStyle(fontSize: 11.5, color: AppColors.mintGreen, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          AnimatedBuilder(
            animation: _wakeCoordinator,
            builder: (context, _) {
              final wakeOn = _wakeCoordinator.isEnabled;
              return Padding(
                padding: const EdgeInsets.only(right: 4),
                child: ActionChip(
                  backgroundColor: wakeOn ? AppColors.mintGreen : AppColors.primaryLight,
                  side: BorderSide(color: wakeOn ? AppColors.mintGreen : AppColors.primaryBlue.withAlpha(80)),
                  avatar: Icon(
                    wakeOn ? Icons.record_voice_over_rounded : Icons.hearing_rounded,
                    size: 16,
                    color: wakeOn ? Colors.white : AppColors.primaryBlue,
                  ),
                  label: Text(
                    wakeOn ? 'Beta ON' : 'Say Beta',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: wakeOn ? Colors.white : AppColors.primaryBlue,
                    ),
                  ),
                  onPressed: () async {
                    final ok = await _wakeCoordinator.toggle(
                      context: context,
                      speechService: _speech,
                      apiService: _api,
                      onCustomChatResult: _onWakeWordCommandResult,
                    );
                    if (!ok && _wakeCoordinator.lastError != null && context.mounted) {
                      _showPermissionOrErrorDialog(_wakeCoordinator.lastError!);
                    }
                  },
                ),
              );
            },
          ),
          IconButton(
            tooltip: _autoReadoutEnabled ? 'Voice readout enabled' : 'Voice readout muted',
            icon: Icon(
              _autoReadoutEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              color: _autoReadoutEnabled ? AppColors.primaryBlue : AppColors.textLight,
            ),
            onPressed: () {
              setState(() {
                _autoReadoutEnabled = !_autoReadoutEnabled;
                if (!_autoReadoutEnabled) {
                  _speech.stopSpeaking();
                }
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(_autoReadoutEnabled ? 'Voice readout enabled' : 'Voice readout muted'),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: AppColors.navy),
            onSelected: (val) {
              if (val == 'clear') {
                _confirmClearConversation();
              } else if (val == 'stop_audio') {
                _speech.stopSpeaking();
              }
            },
            itemBuilder: (context) => [
              if (_speech.isSpeaking)
                const PopupMenuItem(
                  value: 'stop_audio',
                  child: Row(
                    children: [
                      Icon(Icons.stop_circle_rounded, color: AppColors.coralRed, size: 20),
                      SizedBox(width: 10),
                      Text('Stop Voice Readout'),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'clear',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline_rounded, color: AppColors.coralRed, size: 20),
                    SizedBox(width: 10),
                    Text('Clear Conversation'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Active voice readout banner
              if (_speech.isSpeaking)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: AppColors.mintBg,
                  child: Row(
                    children: [
                      const Icon(Icons.volume_up_rounded, color: AppColors.mintGreen, size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Beta is speaking to you...',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF1E6C47),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          backgroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          _speech.stopSpeaking();
                          setState(() => _currentlySpeakingId = null);
                        },
                        icon: const Icon(Icons.stop_rounded, color: AppColors.coralRed, size: 18),
                        label: const Text('Stop', style: TextStyle(color: AppColors.coralRed, fontWeight: FontWeight.w800, fontSize: 13)),
                      ),
                    ],
                  ),
                ),

              // Hands-free "Say RAM" Wake-Word status banner
              AnimatedBuilder(
                animation: _wakeCoordinator,
                builder: (context, _) {
                  if (!_wakeCoordinator.isEnabled) return const SizedBox.shrink();
                  final phase = _wakeCoordinator.phase;
                  final isAwake = phase == WakeWordPhase.awakeListening;
                  final isProc = phase == WakeWordPhase.processing;
                  String statusLabel = 'Hands-Free Active: Say "Beta" or "Hey Beta" followed by your question';
                  if (isAwake) {
                    statusLabel = _wakeCoordinator.heardPreview.isNotEmpty
                        ? 'Beta heard: "${_wakeCoordinator.heardPreview}"'
                        : 'Beta is listening... Speak your command now';
                  } else if (isProc) {
                    statusLabel = 'Processing your voice request...';
                  }
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    color: isAwake ? AppColors.warmAmberBg : AppColors.mintBg,
                    child: Row(
                      children: [
                        Icon(
                          isAwake ? Icons.graphic_eq_rounded : Icons.hearing_rounded,
                          size: 18,
                          color: isAwake ? const Color(0xFFB45309) : const Color(0xFF1E6C47),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isAwake ? const Color(0xFFB45309) : const Color(0xFF1E6C47),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _wakeCoordinator.stop(),
                          child: const Text('Stop', style: TextStyle(color: AppColors.coralRed, fontWeight: FontWeight.w800, fontSize: 12)),
                        ),
                      ],
                    ),
                  );
                },
              ),

              // Active voice listening banner
              if (_isListening)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  color: AppColors.warmAmberBg,
                  child: Row(
                    children: [
                      ScaleTransition(
                        scale: _pulseAnimation,
                        child: Container(
                          width: 14,
                          height: 14,
                          decoration: const BoxDecoration(
                            color: AppColors.warmAmber,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Listening... Please speak clearly दादाजी',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: Color(0xFFB45309),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppColors.warmAmber),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () {
                          _speech.stopListening();
                          setState(() => _isListening = false);
                        },
                        child: const Text('Done', style: TextStyle(color: AppColors.warmAmber, fontWeight: FontWeight.w800, fontSize: 12)),
                      ),
                    ],
                  ),
                ),

              // Loading progress indicator
              if (_isLoading)
                const LinearProgressIndicator(
                  color: AppColors.primaryBlue,
                  backgroundColor: AppColors.primaryLight,
                  minHeight: 3,
                ),

              // Message conversation list
              Expanded(
                child: _messages.isEmpty
                    ? _buildEmptyState()
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) {
                          final msg = _messages[index];
                          return _buildMessageBubble(msg);
                        },
                      ),
              ),

              // Quick prompt chips
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: _quickPrompts.length,
                  itemBuilder: (context, i) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        backgroundColor: AppColors.backgroundWarm,
                        side: const BorderSide(color: Color(0xFFF3E5C7), width: 1),
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        label: Text(
                          _quickPrompts[i],
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF8C5800),
                          ),
                        ),
                        onPressed: () => _sendQuery(_quickPrompts[i]),
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 4),

              if (_candidateSeniors.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  color: AppColors.primaryLight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        const Text(
                          'Select Senior: ',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                        ),
                        ..._candidateSeniors.map((cand) {
                          final cId = cand['senior_id']?.toString() ?? '';
                          final cName = cand['full_name']?.toString() ?? 'Senior';
                          final rel = cand['relation_type']?.toString() ?? '';
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              backgroundColor: Colors.white,
                              label: Text(rel.isNotEmpty ? '$cName ($rel)' : cName),
                              onPressed: () {
                                final prompt = _lastClarificationPrompt ?? 'Check medicines for $cName';
                                setState(() {
                                  _selectedSeniorId = cId;
                                  _conversationId = null;
                                  _candidateSeniors = [];
                                  _lastClarificationPrompt = null;
                                });
                                _sendQuery(prompt);
                              },
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),

              // Elderly-accessible input bar
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x12000000),
                      blurRadius: 10,
                      offset: Offset(0, -2),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Voice Mic Button
                    GestureDetector(
                      onTap: _toggleVoiceRecording,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: _isListening ? AppColors.warmAmber : AppColors.mintBg,
                          shape: BoxShape.circle,
                          boxShadow: _isListening
                              ? [
                                  BoxShadow(
                                    color: AppColors.warmAmber.withAlpha(100),
                                    blurRadius: 10,
                                    spreadRadius: 2,
                                  ),
                                ]
                              : null,
                        ),
                        child: Icon(
                          _isListening ? Icons.mic_rounded : Icons.mic_none_rounded,
                          color: _isListening ? Colors.white : AppColors.mintGreen,
                          size: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),

                    // Text Input
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.inputBackground,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: AppColors.inputBorder),
                        ),
                        child: TextField(
                          controller: _textController,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.navy),
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: _sendQuery,
                          decoration: InputDecoration(
                            hintText: _isListening ? 'Listening to voice...' : 'Ask Beta anything (हिंदी / Eng)...',
                            hintStyle: const TextStyle(fontSize: 14.5, color: AppColors.textLight),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Send Button
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryBlue,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.send_rounded, color: Colors.white, size: 22),
                        onPressed: () => _sendQuery(_textController.text),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Accessible floating SOS button
          Positioned(
            right: 18,
            bottom: 96,
            child: const CircularSOSButton(),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                color: AppColors.mintBg,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.mintGreen, width: 3),
              ),
              child: const Icon(Icons.psychology_rounded, size: 50, color: AppColors.mintGreen),
            ),
            const SizedBox(height: 18),
            const Text(
              'Meet Beta, Your AI Companion',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: AppColors.navy,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tap the microphone or choose a question below. '
              'Beta speaks Hindi and English, and can check your medicine timings, '
              'vitals, or connect you to family and doctors.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleActionDecision(ChatMessageModel msg, bool confirm) async {
    final card = msg.actionCard;
    if (card == null || msg.actionHandled) return;
    final actionId = card['action_id']?.toString() ?? '';
    final token = card['confirmation_token']?.toString() ?? '';
    if (actionId.isEmpty || token.isEmpty) return;

    try {
      final result = await _api.confirmAssistantAction(
        actionId: actionId,
        confirmationToken: token,
        decision: confirm ? 'confirm' : 'cancel',
      );
      if (!mounted) return;
      final idx = _messages.indexWhere((m) => m.id == msg.id);
      final bool isFailed = result['confirmation_status'] == 'failed' ||
          (result['error_message']?.toString().isNotEmpty == true);
      final bool isExecuted = confirm &&
          !isFailed &&
          (result['confirmation_status'] == 'executed' ||
              result['success'] == true ||
              result['message'] != null);
      final String displayMsg = !confirm
          ? (result['result_summary']?.toString() ?? 'Action cancelled.')
          : (isExecuted
              ? (result['result_summary'] ?? result['message'] ?? 'Action completed.').toString()
              : (result['error_message'] ?? result['result_summary'] ?? 'Action could not be completed.').toString());
      setState(() {
        if (idx >= 0) {
          _messages[idx] = msg.copyWith(actionHandled: true);
        }
        _messages.add(
          ChatMessageModel(
            id: 'ram-act-${DateTime.now().millisecondsSinceEpoch}',
            text: displayMsg,
            sender: MessageSender.assistant,
            timestamp: DateTime.now(),
            intent: confirm ? (isExecuted ? 'action_executed' : 'action_failed') : 'action_cancelled',
          ),
        );
      });
      _scrollToBottom();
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

  Widget _buildMessageBubble(ChatMessageModel msg) {
    final isUser = msg.sender == MessageSender.user;
    final timeStr = DateFormat('hh:mm a').format(msg.timestamp);
    final isCurrentSpeaking = _currentlySpeakingId == msg.id && _speech.isSpeaking;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isUser) ...[
                Container(
                  width: 34,
                  height: 34,
                  margin: const EdgeInsets.only(right: 8, top: 4),
                  decoration: const BoxDecoration(
                    color: AppColors.mintGreen,
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(Icons.graphic_eq_rounded, color: Colors.white, size: 18),
                  ),
                ),
              ],
              Flexible(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.78,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: isUser ? AppColors.primaryBlue : Colors.white,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(20),
                      topRight: const Radius.circular(20),
                      bottomLeft: isUser ? const Radius.circular(20) : const Radius.circular(4),
                      bottomRight: isUser ? const Radius.circular(4) : const Radius.circular(20),
                    ),
                    border: Border.all(
                      color: isUser ? AppColors.primaryBlue : AppColors.cardBorder,
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withAlpha(8),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Assistant Intent badge if present
                      if (!isUser && msg.intent != null && msg.intent!.isNotEmpty) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primaryLight,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            msg.intent!.replaceAll('_', ' ').toUpperCase(),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryBlue,
                            ),
                          ),
                        ),
                      ],

                      // Message Body
                      Text(
                        msg.text,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.45,
                          fontWeight: isUser ? FontWeight.w600 : FontWeight.w500,
                          color: isUser ? Colors.white : AppColors.textPrimary,
                        ),
                      ),

                      if (!isUser && msg.actionCard != null && !msg.actionHandled) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.primaryBlue.withAlpha(80)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                msg.actionCard!['title']?.toString() ?? 'Confirm Action',
                                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
                              if ((msg.actionCard!['description']?.toString() ?? '').isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  msg.actionCard!['description'].toString(),
                                  style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => _handleActionDecision(msg, false),
                                      child: Text(msg.actionCard!['cancel_label']?.toString() ?? 'Cancel'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: ElevatedButton(
                                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                                      onPressed: () => _handleActionDecision(msg, true),
                                      child: Text(msg.actionCard!['confirm_label']?.toString() ?? 'Confirm'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 6),

                      // Footer: Timestamp + Readout button for assistant
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            timeStr,
                            style: TextStyle(
                              fontSize: 11,
                              color: isUser ? Colors.white.withAlpha(190) : AppColors.textLight,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!isUser) ...[
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () => _speakMessage(msg),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.all(2),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isCurrentSpeaking ? Icons.stop_circle_rounded : Icons.volume_up_rounded,
                                      size: 16,
                                      color: isCurrentSpeaking ? AppColors.coralRed : AppColors.primaryBlue,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      isCurrentSpeaking ? 'Stop' : 'Listen',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isCurrentSpeaking ? AppColors.coralRed : AppColors.primaryBlue,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
