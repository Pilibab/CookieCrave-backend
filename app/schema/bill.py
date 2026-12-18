from pydantic import BaseModel, Field
from datetime import datetime
from typing import List

from app.dto.types import Decimal10_2


class BillItemDetail(BaseModel):
    product: str = Field(..., description="The name of the cookie product")
    quantity: int = Field(..., description="The number of units ordered")
    prod_price: Decimal10_2 = Field(..., description="The unit price of the product")
    subtotal: Decimal10_2 = Field(..., description="The combined line total price (quantity * price)")

class FinalBillResponse(BaseModel):
    order_no: int = Field(..., description="The unique database tracking primary ID of the order")
    date: datetime = Field(..., description="The timestamp when the order was created")
    total: Decimal10_2 = Field(..., description="The calculated absolute grand total amount of the invoice")
    items: List[BillItemDetail] = Field(..., description="Collection of items itemized in the cart")

    class Config:
        # Allows Pydantic to read standard database attributes or ORM instances directly
        from_attributes = True
