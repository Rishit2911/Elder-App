import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

/// Senior-accessible Voice Assistant service managing Speech-to-Text (STT)
/// and Text-to-Speech (TTS) with graceful fallbacks and microphone permission handling.
class SpeechService {
  static final SpeechService _instance = SpeechService._internal();
  factory SpeechService() => _instance;
  SpeechService._internal();

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _flutterTts = FlutterTts();

  bool _isSpeechInitialized = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _hasMicPermission = false;

  bool get isListening => _isListening;
  bool get isSpeaking => _isSpeaking;
  bool get hasMicPermission => _hasMicPermission;
  bool get isInitialized => _isSpeechInitialized;

  VoidCallback? onSpeakingStarted;
  VoidCallback? onSpeakingCompleted;

  /// Initialize TTS and STT engines with senior-friendly presets
  Future<bool> initialize() async {
    try {
      // 1. Configure Senior TTS: slower rate (0.42), clear pitch, warm cadence
      await _flutterTts.setLanguage('hi-IN');
      await _flutterTts.setSpeechRate(0.42); // 42% speed for elderly comprehension
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);

      _flutterTts.setStartHandler(() {
        _isSpeaking = true;
        onSpeakingStarted?.call();
      });

      _flutterTts.setCompletionHandler(() {
        _isSpeaking = false;
        onSpeakingCompleted?.call();
      });

      _flutterTts.setCancelHandler(() {
        _isSpeaking = false;
        onSpeakingCompleted?.call();
      });

      _flutterTts.setErrorHandler((msg) {
        debugPrint('[SpeechService] TTS error: $msg');
        _isSpeaking = false;
        onSpeakingCompleted?.call();
      });

      // 2. Initialize STT with error resilience
      _isSpeechInitialized = await _speech.initialize(
        onStatus: (status) {
          debugPrint('[SpeechService] STT status: $status');
          if (status == 'notListening' || status == 'done') {
            _isListening = false;
          }
        },
        onError: (errorNotification) {
          debugPrint('[SpeechService] STT error: ${errorNotification.errorMsg}');
          _isListening = false;
        },
      );

      _hasMicPermission = _isSpeechInitialized;
      return _isSpeechInitialized;
    } catch (e) {
      debugPrint('[SpeechService] Init failed: $e');
      _isSpeechInitialized = false;
      return false;
    }
  }

  /// Start recording voice input from senior user
  Future<bool> startListening({
    required Function(String words) onResult,
    required Function(String error) onError,
  }) async {
    // If speaking, stop TTS first to prevent audio loop feedback
    if (_isSpeaking) {
      await stopSpeaking();
    }

    if (!_isSpeechInitialized) {
      final initialized = await initialize();
      if (!initialized) {
        onError('Microphone permission or speech recognition is not available. You can type your message below.');
        return false;
      }
    }

    try {
      _isListening = true;
      final locales = await _speech.locales();
      String localeId = 'hi_IN';
      // Fallback to en_IN or first available if hi_IN is missing on device
      final hasHindi = locales.any((l) => l.localeId.startsWith('hi'));
      if (!hasHindi) {
        final hasIndianEnglish = locales.any((l) => l.localeId == 'en_IN');
        localeId = hasIndianEnglish ? 'en_IN' : (locales.isNotEmpty ? locales.first.localeId : 'en_US');
      }

      await _speech.listen(
        onResult: (result) {
          if (result.recognizedWords.isNotEmpty) {
            onResult(result.recognizedWords);
          }
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.confirmation,
          pauseFor: const Duration(seconds: 3),
          cancelOnError: true,
          partialResults: true,
        ),
        localeId: localeId,
      );
      return true;
    } catch (e) {
      _isListening = false;
      debugPrint('[SpeechService] startListening error: $e');
      onError('Unable to access microphone. Please check app permissions.');
      return false;
    }
  }

  /// Stop voice listening
  Future<void> stopListening() async {
    try {
      _isListening = false;
      await _speech.stop();
    } catch (e) {
      debugPrint('[SpeechService] stopListening error: $e');
    }
  }

  /// Read aloud response text using Text-to-Speech
  Future<void> speak(String text, {String? languageCode}) async {
    if (text.trim().isEmpty) return;

    try {
      if (_isListening) {
        await stopListening();
      }

      // Check text script to automatically choose Hindi or English voice
      final isDevanagari = RegExp(r'[\u0900-\u097F]').hasMatch(text);
      final lang = languageCode ?? (isDevanagari ? 'hi-IN' : 'en-IN');
      await _flutterTts.setLanguage(lang);

      _isSpeaking = true;
      onSpeakingStarted?.call();
      await _flutterTts.speak(text);
    } catch (e) {
      debugPrint('[SpeechService] speak error: $e');
      _isSpeaking = false;
      onSpeakingCompleted?.call();
    }
  }

  /// Stop TTS audio output
  Future<void> stopSpeaking() async {
    try {
      _isSpeaking = false;
      await _flutterTts.stop();
      onSpeakingCompleted?.call();
    } catch (e) {
      debugPrint('[SpeechService] stopSpeaking error: $e');
    }
  }

  void dispose() {
    _speech.stop();
    _flutterTts.stop();
  }
}
