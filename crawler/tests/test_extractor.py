"""Çıkarım çağrısı: çok seanslı sayfada yarım kalan yanıt ve açıklama tekrarının önlenmesi (ağ yok)."""
from types import SimpleNamespace

import pytest
from pydantic import ValidationError

from crawler.extract import extractor
from crawler.models import ExtractionResult, RawItem
from crawler.tests.test_pipeline import _extracted


class FakeClaude:
    def __init__(self, result=None, raw=None):
        self.result, self.raw, self.kwargs = result, raw, {}
        self.messages = self

    def parse(self, **kwargs):
        self.kwargs = kwargs
        if self.raw is not None:
            # SDK, max_tokens'ta kesilen yarım JSON'u stop_reason'dan önce ayrıştırır.
            ExtractionResult.model_validate_json(self.raw)
        return SimpleNamespace(parsed_output=self.result, stop_reason="end_turn",
                               usage=SimpleNamespace(input_tokens=10, output_tokens=5))


ITEM = RawItem(url="https://biletinial.com/tr-tr/egitim/atolye", external_id="x", text="takvim")


def test_yarim_kalan_json_anlasilir_hata_verir():
    claude = FakeClaude(raw='{"events":[{"title":"Mozaik Atölyesi","description":"Uzun')
    with pytest.raises(RuntimeError, match="yarım kaldı") as exc:
        extractor.extract_events(claude, ITEM)
    assert isinstance(exc.value.__cause__.__cause__, ValidationError)


def test_bir_kez_kesilen_yanit_yeniden_denenince_basarili_olur():
    class FlakyClaude(FakeClaude):
        calls = 0

        def parse(self, **kwargs):
            FlakyClaude.calls += 1
            if FlakyClaude.calls == 1:
                ExtractionResult.model_validate_json('{"events":[{"title":"Moz')
            return super().parse(**kwargs)

    events, _ = extractor.extract_events(FlakyClaude(result=ExtractionResult(events=[_extracted()])), ITEM)
    assert len(events) == 1 and FlakyClaude.calls == 2


def test_cok_seansli_sayfaya_yeterli_cikti_siniri_verilir():
    claude = FakeClaude(result=ExtractionResult(events=[]))
    extractor.extract_events(claude, ITEM)
    assert claude.kwargs["max_tokens"] == extractor.MAX_OUTPUT_TOKENS >= 16_000
    assert "description'ı yalnızca ilk gösterimde" in claude.kwargs["system"][0]["text"]


def test_tekrar_eden_seanslara_ilk_aciklama_kopyalanir():
    first = _extracted("Mozaik Atölyesi").model_copy(update={"description": "Cam mozaik çalışması."})
    second = _extracted("mozaik atölyesi ").model_copy(update={"description": None})
    other = _extracted("Mum Atölyesi")
    events, _ = extractor.extract_events(FakeClaude(result=ExtractionResult(events=[first, second, other])), ITEM)
    assert [e.description for e in events] == ["Cam mozaik çalışması.", "Cam mozaik çalışması.", None]
