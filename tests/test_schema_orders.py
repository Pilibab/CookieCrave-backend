"""Pure-Pydantic schema tests for order lookup normalization and public read parsing.

Covers:
- ``OrderLookupRequest.normalize_short_id``: strip/uppercase and reject blank.
- ``OrderPublicRead.ord_id: UUID`` parsing.

No database, ``.env``, or ``app.config`` imports are required.
"""

from datetime import datetime
from decimal import Decimal
from uuid import UUID, uuid4

import pytest
from pydantic import ValidationError

from app.schema.orders import OrderLookupRequest, OrderPublicRead


class TestNormalizeShortId:
    def test_strips_and_uppercases(self):
        req = OrderLookupRequest(ord_code="  ab12cd  ", contact_detail="09171234567")
        assert req.ord_code == "AB12CD"

    def test_preserves_already_normalized_code(self):
        req = OrderLookupRequest(ord_code="AB12CD", contact_detail="09171234567")
        assert req.ord_code == "AB12CD"

    @pytest.mark.parametrize("blank", ["", "   ", "\t\n"])
    def test_rejects_blank_code(self, blank):
        with pytest.raises(ValidationError):
            OrderLookupRequest(ord_code=blank, contact_detail="09171234567")


class TestOrderPublicRead:
    @staticmethod
    def _payload(ord_id):
        return {
            "ord_id": ord_id,
            "order_code": "AB12CD",
            "status": "Pending",
            "total_amount": "145.00",
            "created_at": "2026-12-30T10:15:30",
        }

    def test_parses_uuid_string(self):
        raw = str(uuid4())
        read = OrderPublicRead(**self._payload(raw))
        assert isinstance(read.ord_id, UUID)
        assert str(read.ord_id) == raw

    def test_parses_uuid_instance(self):
        raw = uuid4()
        read = OrderPublicRead(**self._payload(raw))
        assert read.ord_id == raw
        assert read.total_amount == Decimal("145.00")
        assert isinstance(read.created_at, datetime)

    def test_rejects_non_uuid_string(self):
        with pytest.raises(ValidationError):
            OrderPublicRead(**self._payload("42"))
