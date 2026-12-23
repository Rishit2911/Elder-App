import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/data/services/speech_service.dart';
import 'package:elderly_seva/features/senior/assistant/ai_assistant_screen.dart';

class FakeSpeechService implements SpeechService {
  FakeSpeechService();

  final List<String> spokenTexts = [];
  bool simulateMicPermissionDenied = false;

  @override
  bool get isListening => false;

  @override
  bool get isSpeaking => false;

  @override
  bool get hasMicPermission => !simulateMicPermissionDenied;

  @override
  bool get isInitialized => !simulateMicPermissionDenied;

  @override
  VoidCallback? onSpeakingStarted;

  @override
  VoidCallback? onSpeakingCompleted;

  @override
  VoidCallback? onListeningStopped;

  @override
  Future<bool> initialize() async => !simulateMicPermissionDenied;

  @override
  Future<bool> startListening({
    required Function(String words) onResult,
    required Function(String error) onError,
  }) async {
    if (simulateMicPermissionDenied) {
      onError('Microphone permission or speech recognition is not available. You can type your message below.');
      return false;
    }
    onResult('मेरी दवाई कब है?');
    return true;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> speak(String text, {String? languageCode}) async {
    spokenTexts.add(text);
  }

  @override
  Future<void> stopSpeaking() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late ApiService apiService;
  late FakeSpeechService fakeSpeech;

  setUp(() {
    apiService = ApiService();
    apiService.testHttpClient = null;
    fakeSpeech = FakeSpeechService();
  });

  tearDown(() {
    apiService.testHttpClient = null;
  });

  test('ApiService chatWithAssistant, getChatHistory, and clearChatHistory parse backend payloads', () async {
    apiService.testHttpClient = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/assistant/history')) {
        return http.Response(
          jsonEncode({
            'session_id': 'sess-1',
            'messages': [
              {
                'id': 'm1',
                'role': 'user',
                'text': 'What is my BP?',
                'detected_intent': 'vital_signs_query',
                'created_at': '2026-12-01T10:00:00Z',
              },
            ],
            'count': 1,
          }),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path.endsWith('/assistant/chat')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'reply_text': 'Echo: ${body['message']}',
            'response_text': 'Echo: ${body['message']}',
            'detected_intent': 'greeting',
            'session_id': 'sess-1',
          }),
          200,
        );
      }
      if (request.method == 'DELETE' && request.url.path.endsWith('/assistant/history')) {
        return http.Response(jsonEncode({'success': true, 'deleted_count': 1}), 200);
      }
      return http.Response('Not found', 404);
    });

    final hist = await apiService.getChatHistory();
    expect(hist['count'], equals(1));

    final chat = await apiService.chatWithAssistant(message: 'Namaste RAM', language: 'en');
    expect(chat['reply_text'], equals('Echo: Namaste RAM'));

    final cleared = await apiService.clearChatHistory();
    expect(cleared['success'], isTrue);
  });

  testWidgets('AIAssistantScreen loads persistent history on open and speaks replies', (tester) async {
    apiService.testHttpClient = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/assistant/history')) {
        return http.Response(
          jsonEncode({
            'session_id': 'sess-1',
            'messages': [
              {
                'id': 'hist-1',
                'role': 'user',
                'text': 'Previous medicine question',
                'created_at': '2026-12-01T09:00:00Z',
              },
              {
                'id': 'hist-2',
                'role': 'assistant',
                'text': 'Previous grounded reply',
                'created_at': '2026-12-01T09:00:02Z',
              },
            ],
            'count': 2,
          }),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path.endsWith('/assistant/chat')) {
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'reply_text': 'आपकी अगली दवाई रात 8 बजे है।',
            'detected_intent': 'medicine_schedule_query',
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AIAssistantScreen(apiService: apiService, speechService: fakeSpeech),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Previous medicine question'), findsOneWidget);
    expect(find.text('Previous grounded reply'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'मेरी दवाई कब है?');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('आपकी अगली दवाई रात 8 बजे है।'), findsOneWidget);
    expect(fakeSpeech.spokenTexts, contains('आपकी अगली दवाई रात 8 बजे है।'));
  });

  testWidgets('AIAssistantScreen offline fallback does not fabricate health insights', (tester) async {
    apiService.testHttpClient = MockClient((request) async {
      throw Exception('Network unreachable');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AIAssistantScreen(apiService: apiService, speechService: fakeSpeech),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.enterText(find.byType(TextField), 'What was my last BP reading?');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.textContaining('120/80'), findsNothing);
    expect(find.textContaining('Metformin'), findsNothing);
    expect(find.textContaining('Alok Sharma'), findsNothing);
  });

  testWidgets('AIAssistantScreen shows Microphone Notice dialog when mic permission fails', (tester) async {
    fakeSpeech.simulateMicPermissionDenied = true;
    apiService.testHttpClient = MockClient((request) async {
      return http.Response(jsonEncode({'session_id': 's1', 'messages': [], 'count': 0}), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AIAssistantScreen(apiService: apiService, speechService: fakeSpeech),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byIcon(Icons.mic_none_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Microphone Notice'), findsOneWidget);
  });
}
