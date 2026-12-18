from typing import Optional, Literal
from enum import Enum

order_status_transitions = Literal[
    "Pending", "Confirmed", "Baking", 
    "Out for Delivery", "For Pickup", 
    "Completed", "Cancelled"] 

PaymentMethod = Literal["Cash", "GCash"]
StaffRole = Literal['admin', 'manager', 'baker']

fulfillment_type = Literal['Delivery', 'Pick_Up']

class OrderStatus(str, Enum):
    pending = "Pending"
    preparing = "Preparing"
    out_for_delivery = "Out for Delivery"
    completed = "Completed"
    cancelled = "Cancelled"

    def next(self) -> Optional["OrderStatus"]:
        """Return the next linear lifecycle state, or None if terminal."""
        transitions = {
            OrderStatus.pending: OrderStatus.preparing,
            OrderStatus.preparing: OrderStatus.out_for_delivery,
            OrderStatus.out_for_delivery: OrderStatus.completed,
        }
        return transitions.get(self)

    def cancel(self) -> "OrderStatus": 
        if self is OrderStatus.completed:
            raise ValueError("Cannot cancel a completed order.")
        return OrderStatus.cancelled

    def transition(self, target: "OrderStatus") -> "OrderStatus": 
        """for non-linear status progression"""
        # define allowed transition from a to b
        allowed: dict["OrderStatus" , set["OrderStatus"]] = {
            OrderStatus.pending: {OrderStatus.preparing, OrderStatus.cancelled},
            OrderStatus.preparing: {OrderStatus.out_for_delivery, OrderStatus.cancelled},
            OrderStatus.out_for_delivery: {OrderStatus.completed, OrderStatus.cancelled},
            
            # no further transition allowed watch out owner
            OrderStatus.completed: set(),
            OrderStatus.cancelled: set(),
        }
        if target not in allowed[self]:
            # check current status (self) see if target is inside the allowable transition
            raise ValueError(f"Invalid transition from {self.value} to {target.value}")
        else: 
            return target