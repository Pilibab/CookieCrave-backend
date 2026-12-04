# backend/app/repository/__init__.py

# Expose your repositories cleanly from the folder level
from .customer_repo import CustomerRepository
from .orders_repo import OrderRepository
from .inventory_repo import InventoryRepository
from .bom_repo import BOMRepository
from .product_repo import ProductRepository
from .cart_repo import CartRepository
from .staff_repo import StaffRepository
from .gcash_repo import GCashRepository
from .rider_repo import RiderRepository

from .fullfillment_repo import (
    FulfillmentRepository,
    DeliveryRepository,
    PickUpRepository
)
# Now anything outside this folder can import them all in one single line!
__all__ = [
    "CustomerRepository",
    "OrderRepository",
    "InventoryRepository",
    "BOMRepository",
    "ProductRepository",
    "CartRepository",
    "StaffRepository",
    "GCashRepository", 
    "FulfillmentRepository",
    "DeliveryRepository", 
    "PickUpRepository", 
    "RiderRepository"
]