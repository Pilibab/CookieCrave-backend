from typing import List, Optional
from typing_extensions import TypedDict
from pydantic import BaseModel
from app.dto.enums import PaymentMethod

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
    total_amount: float
    order_status: str
    cart: List[RawCartItem]


# ==========================================
# TARGET API RESPONSES (Pydantic Models)
# ==========================================


class CartItemTarget(TypedDict):
    prod_id: int
    prod_name: str
    quantity: int
    prod_price_per_item: float
    subtotal: float

# ! highest
class OrderResponse(TypedDict):
    ord_id: int
    ord_time: str
    total_amount: float
    order_status: str
    cart_items: List[CartItemTarget]

class CreateOrderRequest(BaseModel):
    total_amount: float
    ord_pay_meth: PaymentMethod           # "GCash" | "Cash"
    ord_f_type: str             # "Delivery" | "Pick_Up"
    prod_ids: List[int]
    reference_no: Optional[str] = None   # required only if GCash
    