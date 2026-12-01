# SeniorCare / Elderly Seva — Phase 5 Flutter API Contract
## Bilingual AI Voice Assistant, Tool Calling, Action Confirmations & Speech Services

**Target Audience:** Person 1 (Flutter & Mobile Frontend Developer)  
**Author:** Person 2 (Backend & AI Architect)  
**API Prefix:** `/api/v1/assistant`  
**Authentication:** Standard `Bearer <JWT_TOKEN>` header on all endpoints.  
**Tested & Verified Base URL:** `http://localhost:8000/api/v1`

---

## 1. Overview & Architecture

Phase 5 introduces a conversational, multimodal AI Assistant specifically designed for senior citizens. It understands **Hindi (Devanagari)**, **English**, and conversational **Hinglish** (*e.g., "meri aaj ki dawai batao"*, *"maine BP ki dawai le li"*).

### Key Frontend Capabilities Enabled:
1. **Push-to-Talk Voice Interaction:** Senior speaks into microphone, backend transcribes with Whisper, processes safety & tools, and replies with synthesized warm audio (`shimmer` voice).
2. **Text Chat:** Keyboard interaction for seniors or family members reviewing care.
3. **Action Cards with Two-Step Confirmation:** State-changing actions (*e.g., logging medicine intake*) return an interactive `action_card` with a unique `confirmation_token`. The UI renders **"Confirm"** and **"Cancel"** buttons.
4. **Emergency Distress Fast-Path:** When acute distress keywords are detected (*e.g., "heart attack", "सीने में दर्द", "madad karo"*), the backend bypasses confirmation, triggers an immediate `SOSEvent`, alerts family members via FCM, and returns urgent audio reassurance.
5. **Session History:** Multi-turn persistence allowing seniors to review past queries.

---

## 2. API Endpoints Specification

### 2.1 Text Chat Interaction
- **Method:** `POST`
- **Path:** `/api/v1/assistant/chat`
- **Content-Type:** `application/json`

#### Request Body
```json
{
  "senior_id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
  "message": "मेरी आज की दवाइयाँ कौन सी हैं?",
  "conversation_id": null,
  "language_preference": "auto",
  "include_audio": true
}
```
*Parameters:*
- `senior_id` (UUID, required): Senior Profile ID for ReBAC context.
- `message` (string, required): User query in Hindi, English, or Hinglish (1–2000 chars).
- `conversation_id` (UUID, optional): Existing session ID. If omitted, backend starts a new session.
- `language_preference` (string, optional, default `"auto"`): `"auto"`, `"hi"`, `"en"`, or `"hinglish"`.
- `include_audio` (bool, optional, default `false`): Set `true` if Flutter wants backend to synthesize TTS audio.

#### Response Body (`200 OK`)
```json
{
  "conversation_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "senior_id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
  "response_text": "आपकी आज की दवाइयाँ:\nMetformin (500mg) - 14:00 (pending)",
  "detected_language": "hi",
  "detected_intent": "check_medicines",
  "audio_url": "/api/v1/assistant/audio/tts_7c9e6679.mp3",
  "action_card": null,
  "latency_ms": 285
}
```

---

### 2.2 Voice Interaction (End-to-End Speech-In, Speech-Out)
- **Method:** `POST`
- **Path:** `/api/v1/assistant/voice/interact`
- **Content-Type:** `multipart/form-data`

#### Form Fields
| Field Name | Type | Required | Description |
|---|---|---|---|
| `audio_file` | Binary File | Yes | Audio recording (`.wav`, `.m4a`, `.mp3`, `.ogg`, `.webm`, max 25MB) |
| `senior_id` | UUID string | Yes | Target Senior Profile ID |
| `conversation_id` | UUID string | No | Existing session ID if continuing a session |
| `language_preference` | string | No | `"auto"` (default), `"hi"`, `"en"`, `"hinglish"` |
| `synthesize_response_audio`| boolean | No | `true` (default) to generate TTS audio reply |

#### Response Body (`200 OK`)
```json
{
  "transcription": "maine dawai le li",
  "conversation_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "senior_id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
  "response_text": "Kripya confirm karein ki aapne 'Scheduled Medicine' dawai le li hai.",
  "detected_language": "hinglish",
  "detected_intent": "log_medicine_taken",
  "audio_url": "/api/v1/assistant/audio/tts_3fa85f64.mp3",
  "action_card": {
    "action_id": "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d",
    "action_name": "log_medicine_taken",
    "action_parameters": {
      "medicine_name": "Scheduled Medicine",
      "notes": "maine dawai le li"
    },
    "confirmation_required": true,
    "confirmation_token": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718",
    "confirmation_status": "pending",
    "title": "Dose Intake Confirmation",
    "description": "Kya aapne 'Scheduled Medicine' le li hai?",
    "confirm_label": "Haan, Le Li",
    "cancel_label": "Cancel",
    "expires_at": "2026-11-30T17:40:00Z"
  },
  "latency_ms": 420
}
```

---

### 2.3 Standalone Audio Transcription
- **Method:** `POST`
- **Path:** `/api/v1/assistant/voice/transcribe`
- **Content-Type:** `multipart/form-data`

#### Form Fields
- `audio_file`: Binary File (WAV/MP3/M4A)
- `language`: string (optional, default `"auto"`)

#### Response Body (`200 OK`)
```json
{
  "transcription": "आज मेरा बीपी चेक करो",
  "detected_language": "hi",
  "confidence": 1.0
}
```

---

### 2.4 Action Confirmation & Execution
- **Method:** `POST`
- **Path:** `/api/v1/assistant/actions/{action_id}/confirm`
- **Content-Type:** `application/json`

#### Request Body (To Confirm & Execute)
```json
{
  "confirmation_token": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718",
  "decision": "confirm"
}
```

#### Request Body (To Cancel / Dismiss)
```json
{
  "confirmation_token": "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718",
  "decision": "cancel"
}
```

#### Response Body (`200 OK`)
```json
{
  "action_id": "9b1deb4d-3b7d-4bad-9bdd-2b0d7b3dcb6d",
  "action_name": "log_medicine_taken",
  "confirmation_status": "executed",
  "result_summary": "Successfully recorded dose of Metformin as taken. Remaining pills: 27.",
  "error_message": null,
  "executed_at": "2026-11-30T17:35:12Z"
}
```
*HTTP Error Codes:*
- `400 Bad Request`: Invalid or mismatched `confirmation_token`.
- `409 Conflict`: Action has already been confirmed/executed.
- `410 Gone`: Confirmation token has expired (10-minute lifetime).

---

### 2.5 List Senior Conversational Sessions
- **Method:** `GET`
- **Path:** `/api/v1/assistant/conversations?senior_id={senior_id}`

#### Response Body (`200 OK`)
```json
[
  {
    "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
    "senior_id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
    "title": "Assistance Session",
    "is_active": true,
    "created_at": "2026-11-30T17:30:00Z",
    "updated_at": "2026-11-30T17:34:00Z",
    "message_count": 4
  }
]
```

---

### 2.6 Get Conversation Message History
- **Method:** `GET`
- **Path:** `/api/v1/assistant/conversations/{conversation_id}`

#### Response Body (`200 OK`)
```json
{
  "id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
  "senior_id": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
  "title": "Assistance Session",
  "is_active": true,
  "created_at": "2026-11-30T17:30:00Z",
  "updated_at": "2026-11-30T17:34:00Z",
  "messages": [
    {
      "id": "d1c2b3a4-1111-2222-3333-444455556666",
      "role": "user",
      "content": "आज की दवाइयाँ बताओ",
      "detected_language": "hi",
      "detected_intent": "check_medicines",
      "audio_url": null,
      "latency_ms": null,
      "created_at": "2026-11-30T17:30:05Z"
    },
    {
      "id": "e2d3c4b5-2222-3333-4444-555566667777",
      "role": "assistant",
      "content": "आपकी आज की दवाइयाँ: Metformin 500mg दोपहर 2:00 बजे।",
      "detected_language": "hi",
      "detected_intent": "check_medicines",
      "audio_url": "/api/v1/assistant/audio/tts_sample.mp3",
      "latency_ms": 280,
      "created_at": "2026-11-30T17:30:06Z"
    }
  ]
}
```

---

### 2.7 Delete Conversation Session
- **Method:** `DELETE`
- **Path:** `/api/v1/assistant/conversations/{conversation_id}`

#### Response Body (`200 OK`)
```json
{
  "detail": "Conversation session deleted successfully."
}
```

---

### 2.8 Stream Synthesized Audio
- **Method:** `GET`
- **Path:** `/api/v1/assistant/audio/{filename}`
- **Response Headers:** `Content-Type: audio/mpeg`
- **Description:** Can be passed directly to Flutter's `audioplayers` or `just_audio` package URL player.

---

## 3. Flutter UI Implementation Guidelines for Person 1

### 3.1 Push-to-Talk Button State Machine
1. **Idle State:** Show microphone icon with label: *"दबाकर बोलें / Hold to Talk"*.
2. **Recording State:** Senior presses down; display gentle pulsing ripple animation; record audio in AAC or WAV at 16kHz mono.
3. **Processing State:** Senior releases button; display spinner with text: *"सुन रहा हूँ... / Processing..."*.
4. **Playback State:** Response arrives; automatically stream `audio_url` using `just_audio` while displaying `response_text` in large, accessible font (min 18sp).

### 3.2 Action Card Widget
When `action_card != null`:
- Render an elevated card with high-contrast buttons.
- Display `title` and `description`.
- **Primary Button (Green):** Displays `confirm_label`. On tap $\to$ calls `POST /api/v1/assistant/actions/{id}/confirm` with `decision: "confirm"`.
- **Secondary Button (Grey/Red):** Displays `cancel_label`. On tap $\to$ calls `POST /api/v1/assistant/actions/{id}/confirm` with `decision: "cancel"`.

### 3.3 Emergency SOS Alert Screen
When `detected_intent == "emergency_distress"`:
- Instantly switch screen to full-screen Emergency Red UI.
- Play alarm tone and play the soothing guidance audio (`audio_url`).
- Show emergency contact cards with one-tap native phone dialers (`tel:+91...`).

---

## 4. Flutter Dart Model Snippet

```dart
class AssistantChatResponse {
  final String conversationId;
  final String seniorId;
  final String responseText;
  final String detectedLanguage;
  final String detectedIntent;
  final String? audioUrl;
  final ActionCardResponse? actionCard;
  final int latencyMs;

  AssistantChatResponse({
    required this.conversationId,
    required this.seniorId,
    required this.responseText,
    required this.detectedLanguage,
    required this.detectedIntent,
    this.audioUrl,
    this.actionCard,
    required this.latencyMs,
  });

  factory AssistantChatResponse.fromJson(Map<String, dynamic> json) {
    return AssistantChatResponse(
      conversationId: json['conversation_id'],
      seniorId: json['senior_id'],
      responseText: json['response_text'],
      detectedLanguage: json['detected_language'],
      detectedIntent: json['detected_intent'],
      audioUrl: json['audio_url'],
      actionCard: json['action_card'] != null 
          ? ActionCardResponse.fromJson(json['action_card']) 
          : null,
      latencyMs: json['latency_ms'] ?? 0,
    );
  }
}

class ActionCardResponse {
  final String actionId;
  final String actionName;
  final String? confirmationToken;
  final String confirmationStatus;
  final String title;
  final String description;
  final String confirmLabel;
  final String cancelLabel;
  final String? expiresAt;

  ActionCardResponse({
    required this.actionId,
    required this.actionName,
    this.confirmationToken,
    required this.confirmationStatus,
    required this.title,
    required this.description,
    required this.confirmLabel,
    required this.cancelLabel,
    this.expiresAt,
  });

  factory ActionCardResponse.fromJson(Map<String, dynamic> json) {
    return ActionCardResponse(
      actionId: json['action_id'],
      actionName: json['action_name'],
      confirmationToken: json['confirmation_token'],
      confirmationStatus: json['confirmation_status'],
      title: json['title'],
      description: json['description'],
      confirmLabel: json['confirm_label'] ?? 'Confirm',
      cancelLabel: json['cancel_label'] ?? 'Cancel',
      expiresAt: json['expires_at'],
    );
  }
}
```
