"""The smallest possible Gemini client: one REST call, standard library only.

The key comes from the environment (GEMINI_API_KEY, normally out of the
operator's ~/.env). It is sent in the x-goog-api-key header, never in a URL, a
log line or an error message.
"""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.request

ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"


class GeminiError(RuntimeError):
    pass


DEFAULT_MODEL = "gemini-4-hydrogen"

# Gemini 4 ("chemistry": hydrogen, neon, carbon) takes a thinking *level*, not
# a budget, and refuses "minimal" with a 400.
THINKING_LEVELS = ("low", "medium", "high", "xhigh")


def thinking_config(model: str, budget: int | None = 0, level: str | None = "low") -> dict | None:
    """The generationConfig.thinkingConfig for `model`, or None to send none.

    gemini-4-*      {"thinkingLevel": level}. Left unset, Hydrogen thinks at
                    "high": ~40 s and ~7k thinking tokens on one small
                    decision, which blows the timeout and the budget. "low"
                    measured ~3 s and a few hundred.
    older *flash*   {"thinkingBudget": budget}; 0 means no thinking at all.
    anything else   nothing (the 2.5/3.x pro models answer 400 to a zero
                    budget, so they are left to think as they like).
    """
    if model.startswith("gemini-4"):
        if level is None:
            return None
        if level not in THINKING_LEVELS:
            raise ValueError(f"thinking level {level!r} is not one of {', '.join(THINKING_LEVELS)}")
        return {"thinkingLevel": level}
    if budget is not None and "flash" in model:
        return {"thinkingBudget": budget}
    return None


class Gemini:
    def __init__(
        self,
        api_key: str,
        model: str = DEFAULT_MODEL,
        timeout: float = 20.0,
        thinking: int | None = 0,
        thinking_level: str | None = "low",
    ):
        self.api_key = api_key
        self.model = model
        self.timeout = timeout
        self.thinking = thinking  # the budget, for the pre-4 flash models
        self.thinking_level = thinking_level  # the level, for gemini-4-*
        self.thinking_config = thinking_config(model, thinking, thinking_level)  # fails here, not per call

    def json_call(self, prompt: str, schema: dict, temperature: float = 0.4) -> tuple[dict, float, dict]:
        """Ask for one JSON object matching `schema`.

        Returns (parsed, seconds, usage). Raises GeminiError on anything else.
        """
        body = {
            "contents": [{"role": "user", "parts": [{"text": prompt}]}],
            "generationConfig": {
                "responseMimeType": "application/json",
                "responseSchema": schema,
                "temperature": temperature,
                "maxOutputTokens": 2048,
            },
        }
        if self.thinking_config is not None:
            # an in-game agent wants an answer in a few seconds, not a plan
            body["generationConfig"]["thinkingConfig"] = dict(self.thinking_config)
        req = urllib.request.Request(
            ENDPOINT.format(model=self.model),
            data=json.dumps(body).encode("utf-8"),
            headers={"Content-Type": "application/json", "x-goog-api-key": self.api_key},
            method="POST",
        )
        t0 = time.monotonic()
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                payload = json.loads(r.read().decode("utf-8"))
        except urllib.error.HTTPError as e:  # never echo the request headers
            raise GeminiError(f"HTTP {e.code} from {self.model}") from None
        except Exception as e:
            raise GeminiError(f"{type(e).__name__} calling {self.model}") from None
        seconds = time.monotonic() - t0
        try:
            text = payload["candidates"][0]["content"]["parts"][0]["text"]
            parsed = json.loads(text)
        except Exception:
            raise GeminiError(f"no JSON answer from {self.model}") from None
        return parsed, seconds, payload.get("usageMetadata", {})
