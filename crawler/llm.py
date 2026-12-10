"""Claude yapılandırılmış çıktı çağrısı için ortak yardımcı.

SDK'nın messages.parse'ı yanıtı stop_reason'a bakmadan şemaya göre ayrıştırır. Yarım
kalan JSON (çıktı sınırı ya da ara sıra erken kesilen yanıt) pydantic ValidationError
olarak gelir. Bu kesilmeler kalıcı değildir; bir kez yeniden denenir.
"""
from __future__ import annotations

import logging
from typing import Any

from pydantic import ValidationError

log = logging.getLogger(__name__)


class IncompleteResponse(RuntimeError):
    """Yanıt denemelerin hepsinde ayrıştırılamadı."""


def parse_with_retry(client: Any, *, attempts: int = 2, label: str = "", **kwargs: Any) -> Any:
    for attempt in range(1, attempts + 1):
        try:
            return client.messages.parse(**kwargs)
        except ValidationError as exc:
            last = exc
            log.warning("%s: Claude yanıtı ayrıştırılamadı (deneme %d/%d): %s",
                        label or kwargs.get("output_format"), attempt, attempts, exc.errors()[0].get("msg"))
    raise IncompleteResponse(f"{label}: Claude yanıtı yarım kaldı ({attempts} deneme)") from last
