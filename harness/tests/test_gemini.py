"""The Gemini client's request body and the price table. No network: urlopen is replaced."""

from __future__ import annotations

import io
import json
import pathlib
import sys

import pytest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

from nanda_harness import gemini  # noqa: E402
from nanda_harness.gemini import Gemini, thinking_config  # noqa: E402
from nanda_harness.limits import DEFAULT_PRICE, prices_for  # noqa: E402


def test_gemini_4_gets_a_thinking_level_and_never_a_budget():
    for model in ("gemini-4-hydrogen", "gemini-4-neon", "gemini-4-carbon"):
        assert thinking_config(model) == {"thinkingLevel": "low"}
        assert thinking_config(model, budget=0, level="medium") == {"thinkingLevel": "medium"}
    # None: send nothing, and let the model use its own default
    assert thinking_config("gemini-4-hydrogen", level=None) is None


def test_gemini_4_refuses_minimal_here_before_google_does():
    with pytest.raises(ValueError):
        thinking_config("gemini-4-hydrogen", level="minimal")
    with pytest.raises(ValueError):
        Gemini("k", model="gemini-4-hydrogen", thinking_level="minimal")


def test_older_flash_models_keep_the_zero_budget_and_pro_gets_nothing():
    assert thinking_config("gemini-2.5-flash") == {"thinkingBudget": 0}
    assert thinking_config("gemini-3.5-flash-lite") == {"thinkingBudget": 0}
    assert thinking_config("gemini-2.5-flash", budget=None) is None
    assert thinking_config("gemini-2.5-pro") is None
    assert thinking_config("gemini-3.1-pro-preview") is None


def _sent_body(monkeypatch, client: Gemini) -> dict:
    sent = {}

    def fake_urlopen(req, timeout):
        sent["body"] = json.loads(req.data.decode("utf-8"))
        sent["url"] = req.full_url
        answer = {
            "candidates": [{"content": {"parts": [{"text": '{"quote_pct": 95}'}]}}],
            "usageMetadata": {"promptTokenCount": 10, "candidatesTokenCount": 5, "thoughtsTokenCount": 40},
        }
        return io.BytesIO(json.dumps(answer).encode("utf-8"))

    monkeypatch.setattr(gemini.urllib.request, "urlopen", fake_urlopen)
    parsed, _, usage = client.json_call("p", {"type": "object"})
    assert parsed == {"quote_pct": 95}
    assert usage["thoughtsTokenCount"] == 40
    return sent


def test_the_default_client_is_hydrogen_thinking_low(monkeypatch):
    sent = _sent_body(monkeypatch, Gemini("k"))
    assert "/models/gemini-4-hydrogen:generateContent" in sent["url"]
    assert sent["body"]["generationConfig"]["thinkingConfig"] == {"thinkingLevel": "low"}


def test_a_flash_client_still_sends_a_zero_budget(monkeypatch):
    sent = _sent_body(monkeypatch, Gemini("k", model="gemini-2.5-flash"))
    assert sent["body"]["generationConfig"]["thinkingConfig"] == {"thinkingBudget": 0}


def test_a_pro_client_sends_no_thinking_config(monkeypatch):
    sent = _sent_body(monkeypatch, Gemini("k", model="gemini-2.5-pro"))
    assert "thinkingConfig" not in sent["body"]["generationConfig"]


def test_gemini_4_has_its_own_prices():
    assert prices_for("gemini-4-hydrogen") == (1.50, 7.50)
    assert prices_for("gemini-4-neon") == (3.00, 15.00)
    assert prices_for("gemini-4-carbon") == (4.00, 20.00)
    assert prices_for("gemini-4-hydrogen-preview-12-2026") == (1.50, 7.50)
    # the longest prefix wins: flash-lite is not priced as flash
    assert prices_for("gemini-2.5-flash-lite-001") == (0.10, 0.40)
    assert prices_for("gemini-2.5-flash-002") == (0.30, 2.50)
    assert prices_for("something-else") == DEFAULT_PRICE
