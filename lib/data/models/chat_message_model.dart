import 'dart:convert';

enum MessageSender { user, assistant, system }

enum MessageDeliveryStatus { sending, sent, failed }

class ChatMessageModel {
  final String id;
  final String text;
  final MessageSender sender;
  final DateTime timestamp;
  final MessageDeliveryStatus status;
  final String? intent;
  final String? audioTtsUrl;
  final bool isSpeaking;
  final Map<String, dynamic>? actionCard;
  final bool actionHandled;

  const ChatMessageModel({
    required this.id,
    required this.text,
    required this.sender,
    required this.timestamp,
    this.status = MessageDeliveryStatus.sent,
    this.intent,
    this.audioTtsUrl,
    this.isSpeaking = false,
    this.actionCard,
    this.actionHandled = false,
  });

  ChatMessageModel copyWith({
    String? id,
    String? text,
    MessageSender? sender,
    DateTime? timestamp,
    MessageDeliveryStatus? status,
    String? intent,
    String? audioTtsUrl,
    bool? isSpeaking,
    Map<String, dynamic>? actionCard,
    bool? actionHandled,
  }) {
    return ChatMessageModel(
      id: id ?? this.id,
      text: text ?? this.text,
      sender: sender ?? this.sender,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      intent: intent ?? this.intent,
      audioTtsUrl: audioTtsUrl ?? this.audioTtsUrl,
      isSpeaking: isSpeaking ?? this.isSpeaking,
      actionCard: actionCard ?? this.actionCard,
      actionHandled: actionHandled ?? this.actionHandled,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'text': text,
      'sender': sender.name,
      'timestamp': timestamp.toIso8601String(),
      'status': status.name,
      'intent': intent,
      'audioTtsUrl': audioTtsUrl,
    };
  }

  factory ChatMessageModel.fromMap(Map<String, dynamic> map) {
    MessageSender sender = MessageSender.assistant;
    final senderStr = (map['sender'] ?? map['role'] ?? 'assistant').toString().toLowerCase();
    if (senderStr == 'user') {
      sender = MessageSender.user;
    } else if (senderStr == 'system') {
      sender = MessageSender.system;
    }

    MessageDeliveryStatus status = MessageDeliveryStatus.sent;
    if (map['status'] == 'sending') {
      status = MessageDeliveryStatus.sending;
    } else if (map['status'] == 'failed') {
      status = MessageDeliveryStatus.failed;
    }

    DateTime timestamp = DateTime.now();
    if (map['timestamp'] != null) {
      timestamp = DateTime.tryParse(map['timestamp'].toString()) ?? DateTime.now();
    } else if (map['created_at'] != null) {
      timestamp = DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now();
    }

    return ChatMessageModel(
      id: map['id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
      text: map['text']?.toString() ?? map['message_text']?.toString() ?? map['reply_text']?.toString() ?? '',
      sender: sender,
      timestamp: timestamp,
      status: status,
      intent: map['intent']?.toString() ?? map['detected_intent']?.toString(),
      audioTtsUrl: map['audioTtsUrl']?.toString() ?? map['audio_tts_url']?.toString(),
    );
  }

  String toJson() => jsonEncode(toMap());

  factory ChatMessageModel.fromJson(String source) =>
      ChatMessageModel.fromMap(jsonDecode(source) as Map<String, dynamic>);
}
