import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:elderly_seva/core/utils/voice_navigation_helper.dart';
import 'package:elderly_seva/core/utils/wake_word_helper.dart';
import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/data/services/speech_service.dart';
import 'package:elderly_seva/features/senior/assistant/ai_assistant_screen.dart';

class MockWakeSpeechService implements SpeechService {
  bool _listening = false;
  bool _speaking = false;
  bool _initialized = true;
  bool simulatePermissionDenied = false;

  Function(String words)? _activeOnResult;
  Function(String error)? _activeOnError;
  final List<String> spokenTexts = [];
  int listenCalls = 0;

  @override
  bool get isListening => _listening;

  @override
  bool get isSpeaking => _speaking;

  @override
  bool get hasMicPermission => !simulatePermissionDenied;

  @override
  bool get isInitialized => _initialized && !simulatePermissionDenied;

  @override
  String? get lastErrorMessage =>
      simulatePermissionDenied ? 'Microphone permission or speech recognition is not available.' : null;

  @override
  VoidCallback? onSpeakingStarted;

  @override
  VoidCallback? onSpeakingCompleted;

  @override
  VoidCallback? onListeningStopped;

  @override
  Function(String finalWords)? onFinalResult;

  @override
  Future<bool> initialize() async {
    _initialized = !simulatePermissionDenied;
    return _initialized;
  }

  @override
  Future<bool> startListening({
    required Function(String words) onResult,
    required Function(String error) onError,
  }) async {
    if (simulatePermissionDenied) {
      onError(lastErrorMessage!);
      return false;
    }
    listenCalls++;
    _listening = true;
    _activeOnResult = onResult;
    _activeOnError = onError;
    return true;
  }

  void simulateSpeech(String words) {
    _activeOnResult?.call(words);
  }

  void simulateError(String err) {
    _listening = false;
    _activeOnError?.call(err);
  }

  @override
  Future<void> stopListening() async {
    final wasListening = _listening;
    _listening = false;
    if (wasListening) {
      onListeningStopped?.call();
    }
  }

  @override
  Future<void> speak(String text, {String? languageCode}) async {
    spokenTexts.add(text);
    _speaking = true;
    onSpeakingStarted?.call();
    _speaking = false;
    onSpeakingCompleted?.call();
  }

  @override
  Future<void> stopSpeaking() async {
    _speaking = false;
  }

  @override
  void dispose() {}
}

void main() {
  tearDown(() async {
    await WakeWordCoordinator().stop();
  });

  test('WakeWordHelper detects Beta in English, Hinglish, Hindi and ignores false substrings', () {
    final standalone1 = WakeWordHelper.parseUtterance('Hey Beta');
    expect(standalone1.wakeWordDetected, isTrue);
    expect(standalone1.hasCommand, isFalse);

    final standaloneHi = WakeWordHelper.parseUtterance('हे बेटा जी');
    expect(standaloneHi.wakeWordDetected, isTrue);
    expect(standaloneHi.hasCommand, isFalse);

    final oneShotEn = WakeWordHelper.parseUtterance('Hey Beta show my medicines');
    expect(oneShotEn.wakeWordDetected, isTrue);
    expect(oneShotEn.hasCommand, isTrue);
    expect(oneShotEn.commandText, 'show my medicines');

    final oneShotHi = WakeWordHelper.parseUtterance('बेटा मेरी दवाई कब है');
    expect(oneShotHi.wakeWordDetected, isTrue);
    expect(oneShotHi.hasCommand, isTrue);
    expect(oneShotHi.commandText, 'मेरी दवाई कब है');

    // Non-wake substrings must NOT false trigger
    expect(WakeWordHelper.parseUtterance('take paracetamol 500mg').wakeWordDetected, isFalse);
    expect(WakeWordHelper.parseUtterance('check my diabetes level').wakeWordDetected, isFalse);
    expect(WakeWordHelper.parseUtterance('improve metabolism').wakeWordDetected, isFalse);
    expect(WakeWordHelper.parseUtterance('learn the alphabet').wakeWordDetected, isFalse);
  });

  testWidgets('AIAssistantScreen Say Beta wake-word mode hears Hey Beta command, calls API, and speaks reply', (tester) async {
    final mockSpeech = MockWakeSpeechService();
    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    String? sentMessage;

    api.testHttpClient = MockClient((req) async {
      if (req.url.path.endsWith('/assistant/history')) {
        return http.Response(jsonEncode({'messages': [], 'count': 0}), 200);
      }
      if (req.url.path.endsWith('/assistant/chat')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sentMessage = body['message']?.toString();
        return http.Response(
          jsonEncode({
            'reply_text': 'Your morning Metformin 500mg is scheduled at 8:00 AM.',
            'detected_intent': 'medicine_schedule_query',
            'conversation_id': 'conv-wake-1',
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AIAssistantScreen(
          apiService: api,
          speechService: mockSpeech,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Turn ON "Say Beta" wake word mode
    await tester.tap(find.text('Say Beta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Beta ON'), findsOneWidget);
    expect(WakeWordCoordinator().phase, WakeWordPhase.standby);

    // 1. Two-step wake: user says just "Hey Beta"
    mockSpeech.simulateSpeech('Hey Beta');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(WakeWordCoordinator().phase, WakeWordPhase.awakeListening);
    expect(mockSpeech.spokenTexts, contains('Ji, boliye'));

    // 2. User speaks actual command -> auto-commits after 1.2s pause
    mockSpeech.simulateSpeech('What is my morning medicine?');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump(const Duration(milliseconds: 200));

    expect(sentMessage, 'What is my morning medicine?');
    expect(find.text('What is my morning medicine?'), findsOneWidget);
    expect(find.text('Your morning Metformin 500mg is scheduled at 8:00 AM.'), findsOneWidget);
    expect(mockSpeech.spokenTexts.last, 'Your morning Metformin 500mg is scheduled at 8:00 AM.');

    // Stop wake-word mode cleanly
    await tester.tap(find.text('Stop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(WakeWordCoordinator().isEnabled, isFalse);
  });

  testWidgets('VoiceCommandButton displays Hey Beta toggle alongside Speak / बोलें', (tester) async {
    final mockSpeech = MockWakeSpeechService();
    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    api.testHttpClient = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'reply_text': 'Opening your nearby hospitals now.',
          'detected_intent': 'navigation',
        }),
        200,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          floatingActionButton: VoiceCommandButton(
            apiService: api,
            speechService: mockSpeech,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Speak / बोलें'), findsOneWidget);
    expect(find.text('Hey Beta'), findsOneWidget);

    await tester.tap(find.text('Hey Beta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Beta ON'), findsOneWidget);
    expect(find.text('Say "Beta"...'), findsOneWidget);

    // One-shot command while standby
    mockSpeech.simulateSpeech('Beta open my hospitals');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump(const Duration(milliseconds: 200));

    expect(mockSpeech.spokenTexts.last, 'Opening your nearby hospitals now.');
    await WakeWordCoordinator().stop();
    await tester.pump();
  });

  testWidgets('WakeWordCoordinator recovers from transient error_busy without duplicate starts', (tester) async {
    final mockSpeech = MockWakeSpeechService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          floatingActionButton: VoiceCommandButton(
            speechService: mockSpeech,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Hey Beta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(WakeWordCoordinator().phase, WakeWordPhase.standby);
    final initialCalls = mockSpeech.listenCalls;

    // Simulate OS transient recognizer busy error; should stay enabled and recover cleanly
    mockSpeech.simulateError('Voice recognition error: error_busy');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(WakeWordCoordinator().isEnabled, isTrue);
    expect(mockSpeech.listenCalls, initialCalls + 1);

    // Two-step wake should not trigger duplicate concurrent startListening calls
    final callsBeforeWake = mockSpeech.listenCalls;
    mockSpeech.simulateSpeech('Hey Beta');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(WakeWordCoordinator().phase, WakeWordPhase.awakeListening);
    expect(mockSpeech.listenCalls, callsBeforeWake + 1);

    await WakeWordCoordinator().stop();
    await tester.pump();
  });
}
