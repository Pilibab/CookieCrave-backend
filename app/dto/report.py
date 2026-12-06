from pydantic import BaseModel
from datetime import date
from typing import Dict

from app.dto.enums import OrderStatus

from decimal import Decimal

class WeeklySummary(BaseModel):
    week_start: date
    week_end: date
    total_orders: int
    completed_orders: int
    total_revenue: Decimal = Decimal("0.00")  
    # number of instances oer nember
    orders_by_status: Dict[OrderStatus, int]