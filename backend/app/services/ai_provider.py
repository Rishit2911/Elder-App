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
    "dawa", "dawai", "le", "li", "kha", "madad", "batao", "bataiye", "suno",
    "bhai", "aaya", "theek", "dard", "dikhao", "de", "do", "kaun", "konsi", "kon",
    "beta", "beti", "pariwar", "aaj", "maine", "aap", "aapka", "aapki", "mujhe",
    "karo", "raha", "rahi", "ho", "gaya", "gayi"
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


def detect_intent(text: str) -> str:
    """
    Classify intent of user query.
    """
    t = text.lower()

    # Family & Emergency Contacts check before general emergency pattern
    if "emergency contact" in t or "emergency contacts" in t or "आपातकालीन संपर्क" in t:
        return "family_contacts"

    # Emergency SOS distress
    emergency_patterns = [
        "sos", "emergency", "help me", "save me", "bachao", "madad karo",
        "chest pain", "heart attack", "chhati me dard", "saans nahi", "fall down",
        "gir gaya", "behosh", "चक्कर", "मदद", "बचाओ", "छाती में दर्द", "सीने में दर्द"
    ]
    if any(p in t for p in emergency_patterns):
        return "emergency_distress"

    # Medicine intake logging
    medicine_log_keywords = ["took", "taken", "kha li", "le li", "ले ली", "खा ली"]
    medicine_nouns = ["medicine", "medicines", "dawa", "dawai", "tablet", "tablets", "pill", "pills", "dose", "दवा", "दवाई", "गोली"]
    if any(k in t for k in medicine_log_keywords) and any(n in t for n in medicine_nouns):
        return "log_medicine_taken"

    # Medicines query
    medicine_patterns = [
        "medicine", "medicines", "dawa", "dawai", "tablet", "tablets", "pill",
        "dosage", "schedule", "दवाई", "दवा", "गोली", "खुराक"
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

    # Medical documents / reports
    doc_patterns = [
        "report", "reports", "document", "prescription", "parchi", "lab report",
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

    # Doctor directory
    doctor_patterns = [
        "doctor", "dr", "physician", "specialist", "clinic", "chikitsak",
        "डॉक्टर", "चिकित्सक", "क्लिनिक"
    ]
    if any(p in t for p in doctor_patterns):
        return "doctor_directory"

    # Family & Emergency Contacts
    family_patterns = [
        "family", "son", "daughter", "child", "beta", "beti", "pariwar",
        "phone number", "call my", "परिवार", "बेटा", "बेटी"
    ]
    if any(p in t for p in family_patterns):
        return "family_contacts"

    return "general_query"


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

        if intent == "emergency_distress":
            tool_calls.append({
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

        elif intent == "log_medicine_taken":
            tool_calls.append({
                "name": "log_medicine_taken",
                "arguments": {
                    "medicine_name": "Scheduled Medicine",
                    "notes": last_user_message
                }
            })
            if lang == "hi":
                content = "क्या आप पुष्टि करते हैं कि आपने अपनी निर्धारित दवा ले ली है? कृपया नीचे दिए गए बटन से पुष्टि करें।"
            elif lang == "hinglish":
                content = "Kya aap confirm karte hain ki aapne scheduled dawai le li hai? Kripya niche diye button se confirm karein."
            else:
                content = "Would you like me to record that you have taken your scheduled medicine? Please confirm below."

        elif intent == "check_medicines":
            tool_calls.append({
                "name": "get_today_medicines",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपकी आज की दवाइयों की सूची देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapki aaj ki dawaiyo ki list check kar raha hoon..."
            else:
                content = "Let me check today's medicine schedule for you..."

        elif intent == "check_vitals":
            tool_calls.append({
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
            tool_calls.append({
                "name": "get_doctor_contact",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपके डॉक्टर और क्लिनिक के संपर्क विवरण देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke doctor aur clinic ke contact details nikaal raha hoon..."
            else:
                content = "Looking up your doctor and clinic contact details..."

        elif intent == "family_contacts":
            tool_calls.append({
                "name": "get_family_contacts",
                "arguments": {}
            })
            if lang == "hi":
                content = "मैं आपके परिवार के सदस्यों और आपातकालीन संपर्कों के फोन नंबर देख रहा हूँ..."
            elif lang == "hinglish":
                content = "Main aapke parivar ke contacts aur emergency numbers check kar raha hoon..."
            else:
                content = "Checking your family and emergency contacts for you..."

        else:
            # Polite elderly-friendly conversational reply
            if lang == "hi":
                content = "नमस्ते! मैं आपका वरिष्ठ सेवा सहायक हूँ। मैं आपकी दवाइयों, स्वास्थ्य रिकॉर्ड, केयरगिवर या किसी भी सहायता में मदद कर सकता हूँ। आप क्या जानना चाहते हैं?"
            elif lang == "hinglish":
                content = "Namaste! Main aapka SeniorCare assistant hoon. Main aapki dawaiyo, health reports, caregiver bookings ya kisi bhi zaroorat me madad kar sakta hoon. Batayein main kya kar sakta hoon?"
            else:
                content = "Hello! I am your SeniorCare assistant. I can assist you with your medicines, vitals, health records, caregiver visits, or connect you with family. How may I help you today?"

        return {
            "content": content,
            "tool_calls": tool_calls,
            "detected_language": lang,
            "detected_intent": intent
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

        try:
            async with httpx.AsyncClient(timeout=20.0) as client:
                response = await client.post(self.endpoint, json=payload, headers=headers)
                if response.status_code != 200:
                    logger.error(f"OpenAI API error {response.status_code}: {response.text}")
                    mock = MockLLMProvider()
                    return await mock.generate_response(messages, tools, temperature)

                data = response.json()
                choice = data["choices"][0]["message"]
                content = choice.get("content") or ""
                raw_tool_calls = choice.get("tool_calls") or []

                parsed_tool_calls = []
                for tc in raw_tool_calls:
                    fn = tc.get("function", {})
                    fn_name = fn.get("name")
                    try:
                        args = json.loads(fn.get("arguments", "{}"))
                    except Exception:
                        args = {}
                    parsed_tool_calls.append({
                        "name": fn_name,
                        "arguments": args
                    })

                return {
                    "content": content,
                    "tool_calls": parsed_tool_calls,
                    "detected_language": lang,
                    "detected_intent": intent
                }
        except Exception as e:
            logger.warning(f"Failed to communicate with OpenAI ({e}); falling back to mock provider.")
            mock = MockLLMProvider()
            return await mock.generate_response(messages, tools, temperature)


_global_provider: Optional[BaseLLMProvider] = None


def get_ai_provider() -> BaseLLMProvider:
    """
    Factory resolving the active LLM provider.
    Uses OpenAIProvider when API key is provided and AI_PROVIDER=='openai',
    otherwise falls back to MockLLMProvider.
    """
    global _global_provider
    if _global_provider is not None:
        return _global_provider

    api_key = settings.AI_API_KEY or settings.OPENAI_API_KEY
    if api_key and settings.AI_PROVIDER.lower() == "openai":
        return OpenAIProvider(api_key=api_key, model_name=settings.AI_MODEL_NAME)
    return MockLLMProvider()


def set_ai_provider(provider: Optional[BaseLLMProvider]) -> None:
    """Override provider for testing."""
    global _global_provider
    _global_provider = provider
