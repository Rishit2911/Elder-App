import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import '../../core/utils/location_discovery_helper.dart';

/// Senior-accessible Voice Assistant service managing Speech-to-Text (STT)
/// and Text-to-Speech (TTS) with graceful fallbacks and microphone permission handling.
class SpeechService {
  static final SpeechService _instance = SpeechService._internal();
  factory SpeechService() => _instance;
  SpeechService._internal();

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _flutterTts = FlutterTts();

  bool _ttsConfigured = false;
  bool _isSpeechInitialized = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _hasMicPermission = false;
  bool _isTransitioning = false;
  String? _cachedLocaleId;
  String? _lastErrorMessage;

  bool get isListening => _isListening;
  bool get isSpeaking => _isSpeaking;
  bool get hasMicPermission => _hasMicPermission;
  bool get isInitialized => _isSpeechInitialized;
  String? get lastErrorMessage => _lastErrorMessage;

  VoidCallback? onSpeakingStarted;
  VoidCallback? onSpeakingCompleted;
  VoidCallback? onListeningStopped;
  Function(String finalWords)? onFinalResult;
  Function(String error)? _activeOnError;

  Future<void> _ensureTtsConfigured() async {
    if (_ttsConfigured) return;
    _ttsConfigured = true;
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        await _flutterTts.setSharedInstance(true);
        await _flutterTts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playAndRecord,
          [
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
            IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
          ],
          IosTextToSpeechAudioMode.spokenAudio,
        );
      }
      if (!kIsWeb) {
        await _flutterTts.awaitSpeakCompletion(true);
      }
      await _flutterTts.setLanguage('hi-IN');
      await _flutterTts.setSpeechRate(0.42);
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
    } catch (e) {
      debugPrint('[SpeechService] TTS setup warning: $e');
    }
  }

  static bool _isBusyRecognitionError(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('already started') ||
        lower.contains('invalidstateerror') ||
        lower.contains('recognizer busy') ||
        lower.contains('error_busy');
  }

  String _diagnoseUnavailableMic([String? rawDetail]) {
    final lower = (rawDetail ?? '').toLowerCase();
    if (_isBusyRecognitionError(lower)) {
      return 'Voice recognizer was busy restarting. Please tap the mic again.';
    }
    if (kIsWeb && LocationDiscoveryHelper.isInsecureWebOrigin) {
      return 'Microphone requires HTTPS on mobile browsers. Open https://${Uri.base.host}:8080 (with CA trusted) or use the mobile app.';
    }
    if (!kIsWeb) {
      if (lower.contains('permission') || lower.contains('denied')) {
        return 'Microphone or Speech Recognition permission is disabled. Please enable Microphone and Speech permissions in your phone Settings.';
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        return 'Speech recognition is unavailable. Please allow Microphone & Speech Recognition in iOS Settings -> Elderly Seva.';
      }
      return 'Speech recognition is unavailable. Please allow Microphone permission in Android Settings and ensure Google Speech Services is enabled.';
    }
    if (lower.contains('not-allowed') || lower.contains('service-not-allowed') || lower.contains('permission')) {
      return 'Microphone or Speech Recognition permission was blocked. Please allow Microphone access and try again.';
    }
    final extra = (rawDetail != null && rawDetail.isNotEmpty) ? ' ($rawDetail)' : '';
    return 'Microphone or browser Speech Recognition is unavailable$extra. You can type your message below or use the iOS/Android mobile app.';
  }

  /// Initialize STT & TTS engines with senior-friendly presets.
  /// Keeps STT first so browser user-gesture activation is never consumed by TTS awaits.
  Future<bool> initialize() async {
    _lastErrorMessage = null;
    try {
      _isSpeechInitialized = await _speech.initialize(
        onStatus: (status) {
          debugPrint('[SpeechService] STT status: $status');
          if (status == 'notListening' || status == 'done') {
            _isListening = false;
            onListeningStopped?.call();
          }
        },
        onError: (errorNotification) {
          debugPrint('[SpeechService] STT error: ${errorNotification.errorMsg}');
          _isListening = false;
          onListeningStopped?.call();
          final msg = errorNotification.errorMsg;
          // Browser/OS abort happens during normal cancel/restart teardown
          if (msg.toLowerCase().contains('aborted')) {
            return;
          }
          _lastErrorMessage = msg;
          _activeOnError?.call('Voice recognition error: $msg');
        },
      );

      _hasMicPermission = _isSpeechInitialized;
      if (!_isSpeechInitialized) {
        _lastErrorMessage = _diagnoseUnavailableMic();
      }
      unawaited(_ensureTtsConfigured());
      return _isSpeechInitialized;
    } catch (e) {
      debugPrint('[SpeechService] Init failed: $e');
      _isSpeechInitialized = false;
      _lastErrorMessage = _diagnoseUnavailableMic(e.toString());
      unawaited(_ensureTtsConfigured());
      return false;
    }
  }

  Future<void> _warmLocaleCache() async {
    if (_cachedLocaleId != null) return;
    try {
      final locales = await _speech.locales().timeout(const Duration(milliseconds: 500));
      final hasHindi = locales.any((l) => l.localeId.startsWith('hi'));
      if (hasHindi) {
        _cachedLocaleId = 'hi_IN';
      } else {
        final hasIndianEnglish = locales.any((l) => l.localeId == 'en_IN');
        _cachedLocaleId = hasIndianEnglish
            ? 'en_IN'
            : (locales.isNotEmpty ? locales.first.localeId : 'en_IN');
      }
    } catch (_) {
      _cachedLocaleId = 'en_IN';
    }
  }

  /// Start recording voice input from senior user
  Future<bool> startListening({
    required Function(String words) onResult,
    required Function(String error) onError,
  }) async {
    if (_isTransitioning) {
      // Wait briefly for an in-flight start/stop transition to settle
      for (var i = 0; i < 6 && _isTransitioning; i++) {
        await Future.delayed(const Duration(milliseconds: 60));
      }
      if (_isTransitioning) return false;
    }

    _isTransitioning = true;
    _activeOnError = onError;
    try {
      if (_isSpeaking) {
        await stopSpeaking();
      }

      if (!_isSpeechInitialized) {
        final initialized = await initialize();
        if (!initialized) {
          onError(_lastErrorMessage ?? _diagnoseUnavailableMic());
          return false;
        }
      }

      // Ensure any prior native/web speech session has completely stopped
      // before starting a new one (prevents Android ERROR_RECOGNIZER_BUSY,
      // iOS AVAudioEngine tap crashes, and Web InvalidStateError).
      if (_isListening || _speech.isListening) {
        try {
          await _speech.cancel();
        } catch (_) {}
        _isListening = false;
        await Future.delayed(Duration(milliseconds: kIsWeb ? 220 : 140));
      }

      // Avoid slow locale enumeration before listen() on Web so user tap stays valid
      final localeId = _cachedLocaleId ?? (kIsWeb ? 'en_IN' : 'hi_IN');
      unawaited(_warmLocaleCache());

      Future<void> beginListen() {
        _isListening = true;
        return _speech.listen(
          onResult: (result) {
            if (result.recognizedWords.isNotEmpty) {
              onResult(result.recognizedWords);
              if (result.finalResult) {
                onFinalResult?.call(result.recognizedWords);
              }
            }
          },
          listenOptions: stt.SpeechListenOptions(
            listenMode: stt.ListenMode.dictation,
            pauseFor: const Duration(seconds: 4),
            cancelOnError: false,
            partialResults: true,
          ),
          localeId: localeId,
        );
      }

      try {
        await beginListen();
        return true;
      } catch (firstErr) {
        _isListening = false;
        if (_isBusyRecognitionError(firstErr.toString())) {
          debugPrint('[SpeechService] Recognizer busy, resetting and retrying once...');
          try {
            await _speech.cancel();
          } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 280));
          try {
            await beginListen();
            return true;
          } catch (retryErr) {
            _isListening = false;
            debugPrint('[SpeechService] Retry startListening error: $retryErr');
            onError(_diagnoseUnavailableMic(retryErr.toString()));
            return false;
          }
        }
        debugPrint('[SpeechService] startListening error: $firstErr');
        onError(_diagnoseUnavailableMic(firstErr.toString()));
        return false;
      }
    } finally {
      _isTransitioning = false;
    }
  }

  /// Stop voice listening
  Future<void> stopListening() async {
    try {
      _isListening = false;
      if (!_isSpeechInitialized && !_speech.isListening) {
        return;
      }
      if (_speech.isListening) {
        await _speech.stop();
      } else {
        await _speech.cancel();
      }
    } catch (e) {
      debugPrint('[SpeechService] stopListening error: $e');
    }
  }

  /// Read aloud response text using Text-to-Speech
  Future<void> speak(String text, {String? languageCode}) async {
    if (text.trim().isEmpty) return;

    try {
      await _ensureTtsConfigured();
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
