from typing import List, Optional
from typing_extensions import TypedDict
from pydantic import BaseModel
from uuid import UUID 
from datetime import datetime
from decimal import Decimal
from pydantic import BaseModel, ConfigDict, field_validator, Field


from app.dto.enums import PaymentMethod, fulfillment_type
from app.dto.types import Decimal10_2
# ==========================================
# RAW DB SHAPES (TypedDict for dict access .get() or [])
# ==========================================


class RawProduct(TypedDict):
    prod_id: int
    prod_name: str
    prod_price_per_item: float

class RawCartItem(TypedDict):
    quantity: int
    products: RawProduct

# ! highest
class RawOrder(TypedDict):
    ord_id: int
    ord_time: str
    total_amount: Decimal10_2
    order_status: str
    cart: List[RawCartItem]


# ==========================================
# TARGET API RESPONSES (Pydantic Models)
# ==========================================
class CartItemTarget(TypedDict):
    prod_id: int
    prod_name: str
    quantity: int
    prod_price_per_item: Decimal10_2
    subtotal: Decimal10_2

# ! highest
class OrderResponse(TypedDict):
    ord_id: int
    ord_time: str
    total_amount: Decimal10_2
    order_status: str
    cart_items: List[CartItemTarget]


class CreateCartLine(BaseModel): 
    prod_id: int
    prod_name: str
    quantity: int 


class CreateOrderRequest(BaseModel):
    ord_pay_meth: PaymentMethod           # "GCash" | "Cash"
    ord_f_type: fulfillment_type             # "Delivery" | "Pick_Up"
    prod_ids: List[int]
    reference_no: Optional[str] = Field(default=None, max_length=13)   # required only if GCash


class OrderLookupRequest(BaseModel):
    """
        query from user to get the order status 
    """
    ord_code : str          # short order id made for the user as opposed to UUID
    contact_detail : str        # contact no. i.e. 09-----

    @field_validator("ord_code", mode="after")
    @classmethod
    def normalize_short_id(cls, v: str) -> str:
        cleaned = v.strip().upper()
        if not cleaned:
            raise ValueError("Order code cannot be empty.")
        return cleaned

    @field_validator("contact_detail", mode="after")
    @classmethod
    def normalize_contact(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Contact detail cannot be empty.")
        return cleaned

class OrderPublicRead(BaseModel):
    """Safe response shape returned after verifying ownership."""

    ord_id: UUID
    order_code: str
    status: str
    total_amount: Decimal
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)