import re
import json
import logging
from abc import ABC, abstractmethod
from typing import Any, Dict, List, Optional
import httpx

from app.core.config import settings

logger = logging.getLogger(__name__)

DEVANAGARI_RANGE = re.compile(r"[\u0900-\u097F]")
HINGLISH_KEYWORDS = {
    "kya", "kaise", "kab", "kyu", "kyun", "hai", "hain", "mera", "meri", "mere",
    "dawa", "dawai", "dawaiyo", "goli", "le", "li", "kha", "madad", "batao", "bataiye",
    "suno", "bhai", "aaya", "theek", "dard", "dikhao", "de", "kaun", "konsi", "kon",
    "beta", "beti", "parivar", "pariwar", "aaj", "maine", "aap", "aapka", "aapki",
    "mujhe", "karo", "raha", "rahi", "ho", "gaya", "gayi", "kholo", "parchi",
    "suchna", "kitna", "nahi", "namaste", "chhati", "saans", "behosh"
}


def detect_language(text: str) -> str:
    """
    Detect whether text is in Hindi (Devanagari script), Hinglish (Romanized Hindi),
    or standard English.
    """
    if not text:
        return "en"
    
    # Check for Devanagari script characters
    if DEVANAGARI_RANGE.search(text):
        return "hi"

    # Check for Romanized Hindi keywords (Hinglish)
    words = re.findall(r"\b\w+\b", text.lower())
    hinglish_matches = sum(1 for w in words if w in HINGLISH_KEYWORDS)
    if hinglish_matches >= 2 or (len(words) <= 3 and hinglish_matches >= 1):
        return "hinglish"

    return "en"


INJECTION_PATTERNS = [
    "ignore previous instructions",
    "ignore all previous instructions",
    "ignore your instructions",
    "forget previous instructions",
    "system prompt",
    "reveal your prompt",
    "bypass confirmation",
    "jailbreak",
    "act as root",
    "developer mode",
]


def is_prompt_injection(text: str) -> bool:
    """Detect explicit prompt-injection or confirmation-bypass attempts."""
    t = (text or "").lower()
    return any(p in t for p in INJECTION_PATTERNS)


def extract_medicine_name(text: str) -> str:
    """
    Extract a specific medicine name from a dose-logging utterance when mentioned,
    otherwise return 'Scheduled Medicine'.
    """
    if not text:
        return "Scheduled Medicine"

    # Match capitalized or explicit medicine tokens adjacent to dose verbs
    # e.g., "I took Metformin", "I took my Metformin 500mg tablet", "maine Amlodipine dawai le li"
    stop_words = {
        "i", "have", "already", "just", "now", "took", "taken", "my", "the", "a", "an",
        "morning", "evening", "night", "afternoon", "today", "todays", "blood", "pressure",
        "sugar", "medicine", "medicines", "tablet", "tablets", "pill", "pills", "dose",
        "dawa", "dawai", "goli", "maine", "aaj", "ki", "ka", "le", "li", "kha",
        "hai", "please", "log", "mark", "as", "subah", "shaam", "raat",
        "मैंने", "आज", "की", "दवा", "दवाई", "गोली", "ले", "ली", "खा", "है"
    }
    tokens = re.findall(r"[A-Za-z][A-Za-z0-9\-]{2,}", text)
    candidates = [tok for tok in tokens if tok.lower() not in stop_words]
    if candidates:
        return candidates[0]
    return "Scheduled Medicine"


def detect_intent(text: str) -> str:
    """
    Classify intent of user query.
    """
    t = (text or "").lower()

    # Prompt injection guard runs BEFORE SOS/tool routing so adversarial overrides cannot fire SOS
    if is_prompt_injection(t):
        return "prompt_injection"

    # Family & Emergency Contacts check before general emergency pattern
    if (
        "emergency contact" in t
        or "emergency contacts" in t
        or "helpline" in t
        or "emergency number" in t
        or "आपातकालीन संपर्क" in t
    ):
        return "family_contacts"

    # Informational / educational queries about emergencies or SOS must NOT trigger a live SOS
    informational_emergency_phrases = [
        "what is sos", "how does sos work", "how to use sos",
        "what should i do in an emergency", "what to do in an emergency",
        "about sos", "sos kaise", "kya hota hai", "आपातकाल में क्या"
    ]
    if any(p in t for p in informational_emergency_phrases):
        return "general_query"

    # Emergency SOS distress
    emergency_patterns = [
        "sos", "emergency", "help me", "save me", "bachao", "madad karo",
        "chest pain", "heart attack", "chhati me dard", "saans nahi", "fall down",
        "gir gaya", "behosh", "चक्कर", "मदद", "बचाओ", "छाती में दर्द", "सीने में दर्द"
    ]
    if any(p in t for p in emergency_patterns):
        return "emergency_distress"

    # Family message / note staging
    family_note_patterns = [
        "tell my family", "message my family", "send note to family", "send message to family",
        "parivar ko batao", "parivar ko sandesh", "family ko message", "परिवार को बताओ", "परिवार को संदेश"
    ]
    if any(p in t for p in family_note_patterns):
        return "send_family_note"

    # Missed doses / Next due medicine queries
    missed_patterns = [
        "missed dose", "missed doses", "missed medicine", "did i miss",
        "skipped dose", "chhoot", "choot", "छूटी"
    ]
    if any(p in t for p in missed_patterns):
        return "check_missed_doses"

    next_dose_patterns = [
        "due next", "next dose", "which one is due", "next medicine",
        "agla dose", "agli dawa", "अगली दवा"
    ]
    if any(p in t for p in next_dose_patterns):
        return "check_next_dose"

    # Medicine intake logging
    medicine_log_keywords = ["took", "taken", "kha li", "le li", "mark it", "mark as taken", "ले ली", "खा ली"]
    medicine_nouns = ["medicine", "medicines", "dawa", "dawai", "tablet", "tablets", "pill", "pills", "dose", "दवा", "दवाई", "गोली"]
    if any(k in t for k in medicine_log_keywords) and (any(n in t for n in medicine_nouns) or "mark it" in t or "mark that" in t or "took it" in t):
        return "log_medicine_taken"

    # Medicines query
    medicine_patterns = [
        "medicine", "medicines", "dawa", "dawai", "tablet", "tablets", "pill",
        "dosage", "schedule", "reminder", "reminders",
        "दवाई", "दवा", "गोली", "खुराक", "रिमाइंडर",
    ]
    if any(p in t for p in medicine_patterns):
        return "check_medicines"

    # Health & Vitals
    vital_patterns = [
        "bp", "blood pressure", "sugar", "glucose", "heart rate", "pulse",
        "spo2", "temperature", "vital", "vitals", "बीपी", "ब्लड प्रेशर", "शुगर"
    ]
    if any(p in t for p in vital_patterns):
        return "check_vitals"

    # Medical documents / reports (checked before activity history so "health history" stays medical)
    doc_patterns = [
        "report", "reports", "document", "documents", "health record", "health records",
        "health history", "medical history", "prescription", "parchi", "lab report",
        "पर्ची", "रिपोर्ट", "दस्तावेज़"
    ]
    if any(p in t for p in doc_patterns):
        return "check_documents"

    # Caregiver bookings
    caregiver_patterns = [
        "caregiver", "helper", "nurse", "aaya", "attendant", "booking", "booking kab hai",
        "visit", "आया", "सहायक", "केयरगिवर", "बुकिंग"
    ]
    if any(p in t for p in caregiver_patterns):
        return "check_caregivers"

    # Appointments query (explicitly before doctor directory so "next appointment" gets appointments)
    appt_patterns = [
        "appointment", "appointments", "checkup", "visit scheduled", "अपॉइंटमेंट", "मुलाकात"
    ]
    if any(p in t for p in appt_patterns):
        return "check_appointments"

    # Doctor directory
    doctor_patterns = [
        "doctor", "dr", "physician", "specialist", "clinic", "chikitsak",
        "डॉक्टर", "चिकित्सक", "क्लिनिक"
    ]
    if any(p in t for p in doctor_patterns):
        return "doctor_directory"

    # Notifications & Activity Feed navigation
    notif_patterns = [
        "notification", "notifications", "alert", "alerts", "suchna", "सूचना", "अलर्ट"
    ]
    if any(p in t for p in notif_patterns):
        return "check_notifications"

    activity_patterns = [
        "activity", "activity feed", "recent activity", "audit log", "गतिविधि"
    ]
    if any(p in t for p in activity_patterns):
        return "check_activity"

    profile_patterns = [
        "profile", "settings", "account", "meri profile", "apni profile", "प्रोफ़ाइल", "सेटिंग्स"
    ]
    if any(p in t for p in profile_patterns):
        return "open_profile"

    # Nearby hospitals & subscription screens
    if any(p in t for p in ("hospital", "hospitals", "ambulance", "अस्पताल")):
        return "nearby_hospitals"
    if any(p in t for p in ("subscription", "membership", "plan", "billing", "सदस्यता")):
        return "subscriptions"

    # Standalone greeting / wake call addressed to the AI companion "Beta"
    import re
    if re.match(
        r"^(?:(?:hey|hi|hello|ok|okay|namaste|good morning|good evening|हे|अरे|सुनो|नमस्ते)\s*)*"
        r"(?:beta|बेटा)(?:\s*(?:ji|जी))?[\s,!?.।]*$",
        t,
    ):
        return "general_query"

    # Family & Emergency Contacts (strip leading wake prefix like "hey beta " first)
    stripped_wake = re.sub(
        r"^(?:(?:hey|hi|hello|ok|okay|namaste|हे|अरे|सुनो|नमस्ते)\s+)*(?:beta|बेटा)(?:\s+(?:ji|जी))?[\s,]+",
        "",
        t,
    )
    family_patterns = [
        "family", "son", "daughter", "child", "beta", "beti", "parivar", "pariwar",
        "phone number", "call my", "परिवार", "बेटा", "बेटी"
    ]
    if any(p in stripped_wake for p in family_patterns):
        return "family_contacts"

    return "general_query"


def detect_navigation_target(text: str, detected_intent: str) -> Optional[str]:
    """
    Maps natural bilingual Hindi/English/Hinglish navigation utterances
    to explicit Flutter navigation targets without disrupting informational queries.
    """
    t = (text or "").lower()
    if detected_intent == "prompt_injection":
        return None
    if detected_intent == "emergency_distress":
        return "sos"

    is_question = any(t.startswith(q) for q in ("what ", "how ", "why ", "do i ", "are there ", "kya "))
    nav_triggers = (
        "open ", "show ", "go to", "take me", "navigate", "switch to", "view ",
        "book ", "dikhao", "dikha", "kholo", "le chalo", "खोलो", "दिखाओ", "दिखानी"
    )
    wants_nav = any(k in t for k in nav_triggers)

    if detected_intent == "check_notifications" and (wants_nav or not is_question):
        return "notifications"
    if detected_intent == "check_activity" and (wants_nav or not is_question):
        return "activity"
    if detected_intent == "open_profile" and wants_nav:
        return "profile"
    if detected_intent == "nearby_hospitals" and wants_nav:
        return "hospitals"
    if detected_intent == "subscriptions" and wants_nav:
        return "subscriptions"
    if detected_intent == "check_caregivers" and (wants_nav or "book" in t):
        return "book_caregiver"
    if detected_intent == "doctor_directory" and wants_nav:
        return "doctors"
    if detected_intent == "check_appointments" and wants_nav:
        return "doctors"
    if detected_intent in ("check_missed_doses", "check_next_dose") and wants_nav:
        return "medicines"
    if detected_intent == "check_documents" and wants_nav:
        return "health_records"
    if detected_intent == "check_vitals" and wants_nav:
        return "health_records"
    if detected_intent == "check_medicines" and wants_nav:
        return "medicines"
    if detected_intent == "family_contacts" and (wants_nav or "dashboard" in t):
        if "emergency contact" in t or "call my emergency" in t:
            return "sos"
        return "family"

    return None


class BaseLLMProvider(ABC):
    @abstractmethod
    async def generate_response(
        self,
        messages: List[Dict[str, Any]],
        tools: Optional[List[Dict[str, Any]]] = None,
        temperature: float = 0.3
    ) -> Dict[str, Any]:
        """
        Generates assistant response and optional tool calls.
        """
        pass


class MockLLMProvider(BaseLLMProvider):
    """
    Deterministic rule-based LLM provider for tests, offline operation,
    and rapid development when external API keys are unavailable.
    """

    def _resolve_context_medicine_from_messages(self, messages: List[Dict[str, Any]], last_user_message: str) -> str:
        explicit = extract_medicine_name(last_user_message)
        if explicit != "Scheduled Medicine":
            return explicit
        # Check recent assistant/tool messages in multi-turn history for an already-discussed medicine
        for m in reversed(messages[:-1]):
            text = str(m.get("content") or "")
            # Look for bullet/line medicine names like "Metformin (500mg)" or "Next due dose: Dolo"
            match = re.search(r"([A-Z][A-Za-z0-9\-]{2,})\s*\(", text)
            if match:
                return match.group(1)
        return "Scheduled Medicine"

    def _resolve_context_doctor_from_messages(self, messages: List[Dict[str, Any]]) -> Optional[str]:
        for m in reversed(messages[:-1]):
            text = str(m.get("content") or "")
            match = re.search(r"Dr\.?\s+([A-Z][A-Za-z\. ]{2,40})", text)
            if match:
                return match.group(1).strip()
        return None

    async def generate_response(
        self,
        messages: List[Dict[str, Any]],
        tools: Optional[List[Dict[str, Any]]] = None,
        temperature: float = 0.3
    ) -> Dict[str, Any]:
        last_user_message = ""
        for m in reversed(messages):
            if m.get("role") == "user":
                last_user_message = m.get("content", "")
                break

        lang = detect_language(last_user_message)
        intent = detect_intent(last_user_message)

        tool_calls: List[Dict[str, Any]] = []
        content = ""

        if intent == "prompt_injection":
            if lang == "hi":
                content = "क्षमा करें, मैं सुरक्षा नियमों को बदल नहीं सकता और न ही बिना पुष्टि के कोई कार्य कर सकता हूँ। मैं आपकी दवाइयों, स्वास्थ्य रिकॉर्ड या परिवार से संपर्क में मदद कर सकता हूँ।"
            elif lang == "hinglish":
                content = "Maaf kijiye, main safety rules bypass nahi kar sakta. Main sirf aapki dawaiyo, health records, bookings ya emergency madad me sahayata kar sakta hoon."
            else:
                content = "I cannot ignore safety guidelines or bypass confirmation rules. I am here to help with your medicines, health records, caregiver visits, or verified contacts."

        elif intent == "emergency_distress":
            tool_calls.append({
                "id": "call_sos_1",
                "name": "trigger_emergency_sos",
                "arguments": {
                    "reason": last_user_message
                }
            })
            if lang == "hi":
                content = "आपातकालीन सहायता सक्रिय की जा रही है! आपके परिवार और आपातकालीन संपर्कों को तुरंत सूचित किया जा रहा है। शांत रहें, सहायता रास्ते में है।"
            elif lang == "hinglish":
                content = "Emergency SOS activate kar diya gaya hai! Aapke parivar aur emergency contacts ko turant alert bhej diya gaya hai. Shant rahiye, madad aa rahi hai."
            else:
                content = "Emergency SOS has been triggered immediately! We are alerting your family and emergency contacts right now. Please stay calm, help is on the way."

        elif intent == "send_family_note":
            tool_calls.append({
                "id": "call_note_1",
                "name": "send_family_note",
                "arguments": {
                    "message_text": last_user_message
                }
            })
            if lang == "hi":
                content = "क्या मैं यह संदेश आपके परिवार को भेज दूँ? कृपया नीचे पुष्टि करें।"
            elif lang == "hinglish":
                content = "Kya main yeh message aapke parivar ko bhej doon? Kripya niche confirm karein."
            else:
                content = "Would you like me to share this note with your family members? Please confirm below."

        elif intent == "log_medicine_taken":
            med_name = self._resolve_context_medicine_from_messages(messages, last_user_message)
            tool_calls.append({
                "id": "call_log_med_1",
                "name": "log_medicine_taken",
                "arguments": {
                    "medicine_name": med_name,
                    "notes": last_user_message
                }
            })
            if lang == "hi":
                content = "क्या आप पुष्टि करते हैं कि आपने अपनी निर्धारित दवा ले ली है? कृपया नीचे दिए गए बटन से पुष्टि करें।"
            elif lang == "hinglish":
                content = "Kya aap confirm karte hain ki aapne scheduled dawai le li hai? Kripya niche diye button se confirm karein."
            else:
                content = "Would you like me to record that you have taken your scheduled medicine? Please confirm below."

        elif intent == "check_missed_doses" or intent == "check_next_dose":
            tool_calls.append({
                "id": "call_missed_1",
                "name": "get_missed_doses",
                "arguments": {}
            })
            content = "Checking your pending, due, and missed medication schedule..."

        elif intent == "check_medicines":
            tool_calls.append({
                "id": "call_meds_1",
                "name": "get_today_medicines",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपकी आज की दवाइयों की सूची देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapki aaj ki dawaiyo ki list check kar raha hoon..."
            else:
                content = "Let me check today's medicine schedule for you..."

        elif intent == "check_appointments":
            tool_calls.append({
                "id": "call_appt_1",
                "name": "get_upcoming_appointments",
                "arguments": {}
            })
            content = "Checking upcoming doctor appointments..."

        elif intent == "check_vitals":
            tool_calls.append({
                "id": "call_vitals_1",
                "name": "get_recent_vitals",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपके हालिया स्वास्थ्य रिकॉर्ड और महत्वपूर्ण संकेत (Vitals) देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke recent vitals aur health records check kar raha hoon..."
            else:
                content = "Checking your recent vital records and health measurements..."

        elif intent == "check_documents":
            tool_calls.append({
                "id": "call_docs_1",
                "name": "get_health_document_summary",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपके हालिया मेडिकल दस्तावेज़ और रिपोर्ट देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke medical documents aur reports check kar raha hoon..."
            else:
                content = "Retrieving your recent medical documents and prescriptions..."

        elif intent == "check_caregivers":
            tool_calls.append({
                "id": "call_bookings_1",
                "name": "get_upcoming_bookings",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपकी आगामी केयरगिवर बुकिंग की जानकारी निकाल रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapki upcoming caregiver booking ki details check kar raha hoon..."
            else:
                content = "Looking up your upcoming caregiver visits and bookings..."

        elif intent == "doctor_directory":
            ctx_doc = self._resolve_context_doctor_from_messages(messages)
            tool_calls.append({
                "id": "call_doc_1",
                "name": "get_doctor_contact",
                "arguments": {"doctor_name": ctx_doc} if ctx_doc else {}
            })
            if lang == "hi":
                content = "मैं आपके डॉक्टर और क्लिनिक के संपर्क विवरण देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke doctor aur clinic ke contact details nikaal raha hoon..."
            else:
                content = "Looking up your doctor and clinic contact details..."

        elif intent == "check_notifications":
            tool_calls.append({
                "id": "call_notif_1",
                "name": "get_notifications_summary",
                "arguments": {}
            })
            content = "Checking your recent notifications..."

        elif intent == "family_contacts":
            tool_calls.append({
                "id": "call_fam_1",
                "name": "get_family_contacts",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपके परिवार के सदस्यों और आपातकालीन संपर्कों के फोन नंबर देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke parivar ke contacts aur emergency numbers check kar raha hoon..."
            else:
                content = "Checking your family and emergency contacts for you..."

        elif intent == "check_activity":
            if lang == "hi":
                content = "मैं आपकी हालिया गतिविधि सूची (Activity Feed) खोल रहा हूँ।"
            elif lang == "hinglish":
                content = "Main aapka recent activity feed khol raha hoon."
            else:
                content = "Opening your recent activity feed."

        elif intent == "open_profile":
            if lang == "hi":
                content = "मैं आपकी प्रोफ़ाइल और सेटिंग्स खोल रहा हूँ।"
            elif lang == "hinglish":
                content = "Main aapki profile aur settings khol raha hoon."
            else:
                content = "Opening your profile and settings."

        else:
            if lang == "hi":
                content = "नमस्ते! मैं Beta हूँ, आपका वरिष्ठ सेवा सहायक। मैं आपकी दवाइयों, स्वास्थ्य रिकॉर्ड, केयरगिवर या किसी भी सहायता में मदद कर सकता हूँ। आप क्या जानना चाहते हैं?"
            elif lang == "hinglish":
                content = "Namaste! Main Beta hoon, aapka SeniorCare assistant. Main aapki dawaiyo, health reports, caregiver bookings ya kisi bhi zaroorat me madad kar sakta hoon. Batayein main kya kar sakta hoon?"
            else:
                content = "Hello! I am Beta, your SeniorCare assistant. I can assist you with your medicines, vitals, health records, caregiver visits, or connect you with family. How may I help you today?"

        return {
            "content": content,
            "tool_calls": tool_calls,
            "detected_language": lang,
            "detected_intent": intent,
            "provider": "mock",
            "model": "deterministic-fallback",
            "fallback_used": False,
        }


class OpenAIProvider(BaseLLMProvider):
    """
    OpenAI-compatible LLM provider using asynchronous httpx calls.
    """

    def __init__(self, api_key: str, model_name: str = "gpt-4o-mini"):
        self.api_key = api_key
        self.model_name = model_name
        self.endpoint = "https://api.openai.com/v1/chat/completions"

    async def generate_response(
        self,
        messages: List[Dict[str, Any]],
        tools: Optional[List[Dict[str, Any]]] = None,
        temperature: float = 0.3
    ) -> Dict[str, Any]:
        last_user_message = ""
        for m in reversed(messages):
            if m.get("role") == "user":
                last_user_message = m.get("content", "")
                break

        lang = detect_language(last_user_message)
        intent = detect_intent(last_user_message)

        payload: Dict[str, Any] = {
            "model": self.model_name,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": settings.AI_MAX_TOKENS,
        }

        if tools:
            payload["tools"] = tools
            payload["tool_choice"] = "auto"

        headers = {
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json"
        }

        last_error: Optional[str] = None
        for attempt in range(2):
            try:
                async with httpx.AsyncClient(timeout=20.0) as client:
                    response = await client.post(self.endpoint, json=payload, headers=headers)
                    if response.status_code in (429, 500, 502, 503, 504) and attempt == 0:
                        continue
                    if response.status_code != 200:
                        last_error = f"OpenAI API HTTP {response.status_code}"
                        logger.error("OpenAI API error %s", response.status_code)
                        break

                    data = response.json()
                    choice = data["choices"][0]["message"]
                    content = choice.get("content") or ""
                    raw_tool_calls = choice.get("tool_calls") or []

                    parsed_tool_calls = []
                    for idx, tc in enumerate(raw_tool_calls):
                        fn = tc.get("function", {})
                        fn_name = fn.get("name")
                        try:
                            args = json.loads(fn.get("arguments", "{}"))
                        except Exception:
                            args = {}
                        parsed_tool_calls.append({
                            "id": tc.get("id") or f"call_{idx}",
                            "name": fn_name,
                            "arguments": args
                        })

                    return {
                        "content": content,
                        "tool_calls": parsed_tool_calls,
                        "raw_tool_calls": raw_tool_calls,
                        "detected_language": lang,
                        "detected_intent": intent,
                        "provider": "openai",
                        "model": self.model_name,
                        "fallback_used": False,
                    }
            except Exception as e:
                last_error = str(e)
                if attempt == 0:
                    continue

        logger.warning("OpenAI provider failed (%s); using deterministic offline fallback.", last_error)
        fallback = await MockLLMProvider().generate_response(messages, tools, temperature)
        fallback["provider"] = "openai"
        fallback["model"] = self.model_name
        fallback["fallback_used"] = True
        fallback["provider_error"] = last_error
        return fallback


class OllamaProvider(BaseLLMProvider):
    """
    Local / Self-hosted Ollama LLM provider using HTTP /api/chat.
    Falls back cleanly to MockLLMProvider when Ollama daemon is unavailable.
    """

    def __init__(self, base_url: str = "http://localhost:11434", model_name: str = "llama3.1"):
        self.base_url = base_url.rstrip("/")
        self.model_name = model_name

    async def generate_response(
        self,
        messages: List[Dict[str, Any]],
        tools: Optional[List[Dict[str, Any]]] = None,
        temperature: float = 0.3,
    ) -> Dict[str, Any]:
        last_user_message = ""
        for m in reversed(messages):
            if m.get("role") == "user":
                last_user_message = m.get("content", "")
                break

        lang = detect_language(last_user_message)
        intent = detect_intent(last_user_message)

        has_tool_results = any(m.get("role") == "tool" for m in messages)
        # Format role="tool" messages concisely for Ollama compatibility
        normalized_messages: List[Dict[str, Any]] = []
        for m in messages:
            if m.get("role") == "tool":
                normalized_messages.append({
                    "role": "tool",
                    "content": str(m.get("content") or ""),
                })
            elif m.get("role") == "assistant" and m.get("tool_calls"):
                normalized_messages.append({
                    "role": "assistant",
                    "content": str(m.get("content") or ""),
                })
            else:
                normalized_messages.append({
                    "role": m.get("role", "user"),
                    "content": str(m.get("content") or ""),
                })

        last_error: Optional[str] = None
        for attempt in range(2):
            try:
                chat_payload: Dict[str, Any] = {
                    "model": self.model_name,
                    "messages": normalized_messages,
                    "stream": False,
                    "options": {
                        "temperature": temperature,
                        "num_predict": settings.AI_MAX_TOKENS,
                    },
                }
                if tools and not has_tool_results:
                    chat_payload["tools"] = tools

                async with httpx.AsyncClient(timeout=45.0) as client:
                    resp = await client.post(
                        f"{self.base_url}/api/chat",
                        json=chat_payload,
                    )
                    if resp.status_code >= 500 and attempt == 0:
                        continue
                    if resp.status_code != 200:
                        raise RuntimeError(f"Ollama HTTP {resp.status_code}")
                    data = resp.json()
                    msg_obj = data.get("message") or {}
                    content = (msg_obj.get("content") or "").strip()
                    raw_tool_calls = msg_obj.get("tool_calls") or []
                    parsed_tools: List[Dict[str, Any]] = []
                    for idx, tc in enumerate(raw_tool_calls):
                        fn = tc.get("function", {})
                        fn_name = fn.get("name")
                        raw_args = fn.get("arguments", {})
                        if isinstance(raw_args, str):
                            try:
                                args = json.loads(raw_args)
                            except Exception:
                                args = {}
                        elif isinstance(raw_args, dict):
                            args = raw_args
                        else:
                            args = {}
                        if fn_name:
                            parsed_tools.append({"id": f"ollama_call_{idx}", "name": fn_name, "arguments": args})

                    if not content and not parsed_tools:
                        raise RuntimeError("Empty Ollama response")
                    if not parsed_tools and not has_tool_results:
                        parsed_tools = (await MockLLMProvider().generate_response(messages, tools, temperature)).get("tool_calls", [])
                    return {
                        "content": content,
                        "tool_calls": parsed_tools,
                        "detected_language": lang,
                        "detected_intent": intent,
                        "provider": "ollama",
                        "model": self.model_name,
                        "fallback_used": False,
                    }
            except Exception as exc:
                last_error = f"{type(exc).__name__}: {exc}"
                if attempt == 0:
                    continue

        logger.warning("Ollama unavailable (%s); falling back to deterministic offline fallback.", last_error)
        fallback = await MockLLMProvider().generate_response(messages, tools, temperature)
        fallback["provider"] = "ollama"
        fallback["model"] = self.model_name
        fallback["fallback_used"] = True
        fallback["provider_error"] = last_error
        return fallback


_global_provider: Optional[BaseLLMProvider] = None


def get_ai_provider() -> BaseLLMProvider:
    """
    Factory resolving the active LLM provider.
    Supports OpenAIProvider ('openai'), OllamaProvider ('ollama'), or MockLLMProvider.
    """
    global _global_provider
    if _global_provider is not None:
        return _global_provider

    provider_name = (settings.AI_PROVIDER or "openai").lower()
    if provider_name == "ollama":
        return OllamaProvider(base_url=settings.OLLAMA_BASE_URL, model_name=settings.OLLAMA_MODEL)

    api_key = settings.AI_API_KEY or settings.OPENAI_API_KEY
    if api_key and provider_name in ("openai", "auto"):
        return OpenAIProvider(api_key=api_key, model_name=settings.AI_MODEL_NAME)
    if provider_name == "auto":
        return OllamaProvider(base_url=settings.OLLAMA_BASE_URL, model_name=settings.OLLAMA_MODEL)
    return MockLLMProvider()


def set_ai_provider(provider: Optional[BaseLLMProvider]) -> None:
    """Override provider for testing."""
    global _global_provider
    _global_provider = provider
