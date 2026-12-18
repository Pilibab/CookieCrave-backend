from pydantic import BaseModel
from datetime import date
from typing import Dict

from app.dto.enums import OrderStatus
from app.dto.types import Decimal10_2

class WeeklySummary(BaseModel):
    week_start: date
    week_end: date
    total_orders: int
    completed_orders: int
    total_revenue: Decimal10_2
    # number of instances oer nember
    orders_by_status: Dict[OrderStatus, int]