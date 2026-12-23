import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/services/api_service.dart';
import '../../data/services/speech_service.dart';
import 'voice_navigation_helper.dart';

enum WakeWordPhase {
  off,
  standby,
  awakeListening,
  processing,
}

class WakeWordParseResult {
  final bool wakeWordDetected;
  final String commandText;

  const WakeWordParseResult({
    required this.wakeWordDetected,
    required this.commandText,
  });

  bool get hasCommand => commandText.isNotEmpty;
}

class WakeWordHelper {
  // Matches standalone wake words in English, Hinglish, and Hindi Devanagari:
  // "Ram", "Hey Ram", "Hi Ram", "Hello Ram", "OK Ram", "Ram ji", "हे राम", "राम जी", "राम", etc.
  // Strict boundaries prevent false positives on words like "paracetamol", "program", "diagram", or "ramnagar".
  static final RegExp _wakePattern = RegExp(
    r'(?:^|[\s,।.!?])(?:(?:hey|hi|hello|ok|okay|listen|suno|arey|oye|namaste)\s+)?(?:ram(?:\s+ji)?|ramji|raam(?:\s+ji)?)(?=$|[\s,।.!?:;\-])|(?:^|[\s,।.!?])(?:(?:hey|ok|okay)\s+rom)(?=$|[\s,।.!?:;\-])|(?:^|[\s,।.!?])(?:(?:हे|अरे|ओ|सुनो|नमस्ते)\s+)?(?:राम(?:\s*जी)?|रामजी)(?=$|[\s,।.!?:;\-])',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _leadingPunctAndFillers = RegExp(
    r'^[\s,।.!?:;\-]+',
    unicode: true,
  );

  /// Parse an STT utterance to detect whether the "RAM" wake word was spoken
  /// and extract any trailing command in the same sentence.
  static WakeWordParseResult parseUtterance(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return const WakeWordParseResult(wakeWordDetected: false, commandText: '');
    }

    final match = _wakePattern.firstMatch(trimmed);
    if (match == null) {
      return const WakeWordParseResult(wakeWordDetected: false, commandText: '');
    }

    var after = trimmed.substring(match.end).replaceFirst(_leadingPunctAndFillers, '').trim();
    // Strip optional polite filler if someone says "Ram please check..." -> "check..."
    if (after.toLowerCase() == 'ji' || after == 'जी' || after.toLowerCase() == 'please') {
      after = '';
    }
    return WakeWordParseResult(wakeWordDetected: true, commandText: after);
  }

  /// Remove a leading wake word from a manual mic utterance if the user still said "Ram ...".
  static String stripOptionalWakePrefix(String rawText) {
    final parsed = parseUtterance(rawText);
    if (parsed.wakeWordDetected && parsed.hasCommand) {
      return parsed.commandText;
    }
    return rawText.trim();
  }
}

/// App-wide hands-free "Say RAM" wake-word coordinator (like "Hey Siri").
class WakeWordCoordinator extends ChangeNotifier {
  static final WakeWordCoordinator _instance = WakeWordCoordinator._internal();
  factory WakeWordCoordinator() => _instance;
  WakeWordCoordinator._internal();

  SpeechService _speech = SpeechService();
  ApiService _api = ApiService();

  WakeWordPhase _phase = WakeWordPhase.off;
  String _heardPreview = '';
  String _lastReply = '';
  String? _lastError;
  bool _restartScheduled = false;
  bool _suppressStopRestart = false;
  int _transitionGen = 0;
  Timer? _restartTimer;
  Timer? _commandCommitTimer;
  Timer? _awakeTimeoutTimer;
  DateTime? _lastExecutedAt;
  String? _lastExecutedCmd;

  BuildContext? _activeContext;
  ValueChanged<int>? _onSelectSeniorTab;
  Function(String query, Map<String, dynamic> response)? _onCustomChatResult;

  WakeWordPhase get phase => _phase;
  bool get isEnabled => _phase != WakeWordPhase.off;
  String get heardPreview => _heardPreview;
  String get lastReply => _lastReply;
  String? get lastError => _lastError;

  void attachUi({
    required BuildContext context,
    SpeechService? speechService,
    ApiService? apiService,
    ValueChanged<int>? onSelectSeniorTab,
    Function(String query, Map<String, dynamic> response)? onCustomChatResult,
  }) {
    _activeContext = context;
    if (speechService != null) _speech = speechService;
    if (apiService != null) _api = apiService;
    _onSelectSeniorTab = onSelectSeniorTab;
    _onCustomChatResult = onCustomChatResult;
  }

  void detachUi({Function(String query, Map<String, dynamic> response)? customHandler}) {
    if (customHandler != null && _onCustomChatResult == customHandler) {
      _onCustomChatResult = null;
    }
  }

  Future<bool> toggle({
    required BuildContext context,
    SpeechService? speechService,
    ApiService? apiService,
    ValueChanged<int>? onSelectSeniorTab,
    Function(String query, Map<String, dynamic> response)? onCustomChatResult,
  }) async {
    attachUi(
      context: context,
      speechService: speechService,
      apiService: apiService,
      onSelectSeniorTab: onSelectSeniorTab,
      onCustomChatResult: onCustomChatResult,
    );
    if (isEnabled) {
      await stop();
      return false;
    }
    return start();
  }

  Future<bool> start() async {
    _transitionGen++;
    _suppressStopRestart = false;
    _cancelTimers();
    _lastError = null;
    _heardPreview = '';
    _phase = WakeWordPhase.standby;
    notifyListeners();

    _speech.onSpeakingCompleted = () {
      if (isEnabled && _phase != WakeWordPhase.processing && !_suppressStopRestart) {
        _scheduleListenRestart(delayMs: 500);
      }
    };
    _speech.onListeningStopped = () {
      if (_suppressStopRestart) return;
      if (isEnabled && !_speech.isSpeaking && _phase != WakeWordPhase.processing) {
        if (_phase == WakeWordPhase.awakeListening && _heardPreview.trim().isNotEmpty) {
          _commitCapturedCommand(_heardPreview.trim());
        } else {
          _scheduleListenRestart(delayMs: 550);
        }
      }
    };

    final ok = await _beginListeningCycle();
    if (!ok) {
      _phase = WakeWordPhase.off;
      notifyListeners();
    }
    return ok;
  }

  Future<void> stop() async {
    _transitionGen++;
    _suppressStopRestart = true;
    _cancelTimers();
    _phase = WakeWordPhase.off;
    _heardPreview = '';
    notifyListeners();
    await _speech.stopListening();
    _suppressStopRestart = false;
  }

  void _cancelTimers() {
    _restartScheduled = false;
    _restartTimer?.cancel();
    _restartTimer = null;
    _commandCommitTimer?.cancel();
    _commandCommitTimer = null;
    _awakeTimeoutTimer?.cancel();
    _awakeTimeoutTimer = null;
  }

  void _scheduleListenRestart({int delayMs = 450}) {
    if (_restartScheduled || !isEnabled) return;
    _restartScheduled = true;
    _restartTimer?.cancel();
    _restartTimer = Timer(Duration(milliseconds: delayMs), () async {
      _restartScheduled = false;
      if (!isEnabled || _speech.isSpeaking || _phase == WakeWordPhase.processing) {
        return;
      }
      final ok = await _beginListeningCycle();
      if (!ok && isEnabled) {
        _phase = WakeWordPhase.off;
        notifyListeners();
      }
    });
  }

  Future<bool> _beginListeningCycle() async {
    if (!isEnabled) return false;
    _restartScheduled = false;
    _restartTimer?.cancel();
    _restartTimer = null;
    return _speech.startListening(
      onResult: _handleSpeechWords,
      onError: _handleSpeechError,
    );
  }

  void _handleSpeechError(String error) {
    final lower = error.toLowerCase();
    // Transient timeout/no-match/abort/busy blips restart standby cleanly
    if (lower.contains('no_match') ||
        lower.contains('speech_timeout') ||
        lower.contains('no-speech') ||
        lower.contains('error_speech_timeout') ||
        lower.contains('aborted') ||
        lower.contains('busy')) {
      if (isEnabled && !_speech.isSpeaking && _phase != WakeWordPhase.processing) {
        _scheduleListenRestart(delayMs: 650);
      }
      return;
    }

    _cancelTimers();
    _lastError = error;
    _phase = WakeWordPhase.off;
    notifyListeners();
  }

  void _handleSpeechWords(String words) {
    if (!isEnabled || _phase == WakeWordPhase.processing) return;

    if (_phase == WakeWordPhase.standby) {
      final parsed = WakeWordHelper.parseUtterance(words);
      if (!parsed.wakeWordDetected) {
        return;
      }

      if (parsed.hasCommand) {
        _heardPreview = parsed.commandText;
        notifyListeners();
        _commandCommitTimer?.cancel();
        _commandCommitTimer = Timer(const Duration(milliseconds: 1100), () {
          if (isEnabled && _phase == WakeWordPhase.standby) {
            _commitCapturedCommand(_heardPreview);
          }
        });
      } else {
        // Two-step wake: user said "Ram" / "Hey Ram" — wake up and capture next spoken phrase
        _enterAwakeCommandListening();
      }
      return;
    }

    if (_phase == WakeWordPhase.awakeListening) {
      final cleaned = WakeWordHelper.stripOptionalWakePrefix(words);
      if (cleaned.isEmpty) return;
      _heardPreview = cleaned;
      notifyListeners();

      _commandCommitTimer?.cancel();
      _commandCommitTimer = Timer(const Duration(milliseconds: 1200), () {
        if (isEnabled && _phase == WakeWordPhase.awakeListening) {
          _commitCapturedCommand(_heardPreview);
        }
      });
    }
  }

  Future<void> _enterAwakeCommandListening() async {
    final gen = ++_transitionGen;
    _cancelTimers();
    _phase = WakeWordPhase.awakeListening;
    _heardPreview = '';
    notifyListeners();

    _suppressStopRestart = true;
    await _speech.stopListening();
    await _speech.speak('Ji, boliye');
    _suppressStopRestart = false;

    if (!isEnabled || gen != _transitionGen) return;
    // Wait briefly so TTS echo clears before listening for command
    await Future.delayed(const Duration(milliseconds: 350));
    if (!isEnabled || gen != _transitionGen) return;

    _awakeTimeoutTimer = Timer(const Duration(seconds: 9), () {
      if (isEnabled && _phase == WakeWordPhase.awakeListening) {
        if (_heardPreview.trim().isNotEmpty) {
          _commitCapturedCommand(_heardPreview.trim());
        } else {
          _phase = WakeWordPhase.standby;
          notifyListeners();
          _scheduleListenRestart(delayMs: 350);
        }
      }
    });

    await _beginListeningCycle();
  }

  Future<void> _commitCapturedCommand(String rawCommand) async {
    final cmd = rawCommand.trim();
    if (cmd.isEmpty) return;

    final now = DateTime.now();
    if (_lastExecutedCmd == cmd.toLowerCase() &&
        _lastExecutedAt != null &&
        now.difference(_lastExecutedAt!).inSeconds < 2) {
      return;
    }
    _lastExecutedCmd = cmd.toLowerCase();
    _lastExecutedAt = now;

    final gen = ++_transitionGen;
    _cancelTimers();
    _phase = WakeWordPhase.processing;
    _heardPreview = cmd;
    notifyListeners();

    _suppressStopRestart = true;
    await _speech.stopListening();

    try {
      final lang = RegExp(r'[\u0900-\u097F]').hasMatch(cmd) ? 'hi' : 'auto';
      final res = await _api.chatWithAssistant(message: cmd, language: lang);
      final reply = (res['reply_text'] ?? res['response_text'] ?? 'Done.').toString();
      final navTarget = (res['navigation_target'] ?? res['action_triggered'])?.toString();
      _lastReply = reply;

      if (_onCustomChatResult != null) {
        _onCustomChatResult!(cmd, res);
      } else if (reply.isNotEmpty) {
        await _speech.speak(reply);
      }

      final ctx = _activeContext;
      if (_onCustomChatResult == null &&
          navTarget != null &&
          navTarget.isNotEmpty &&
          ctx != null &&
          ctx.mounted) {
        await VoiceNavigationHelper.navigateToTarget(
          ctx,
          navTarget,
          onSelectSeniorTab: _onSelectSeniorTab,
        );
      }
    } catch (e) {
      _lastError = e.toString().replaceFirst('Exception: ', '');
      _lastReply = '';
    } finally {
      _suppressStopRestart = false;
      if (isEnabled && gen == _transitionGen) {
        _phase = WakeWordPhase.standby;
        _heardPreview = '';
        notifyListeners();
        if (!_speech.isSpeaking) {
          _scheduleListenRestart(delayMs: 550);
        }
      }
    }
  }
}
