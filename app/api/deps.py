from fastapi import Depends
from supabase.client import Client

# client supabase
from app.db.supabase_client import supabase

# repository stuff
from app.repository import *

from app.service.order_service import OrderService
from app.service.supply_chain_service import SupplyChainService
from app.service.report_service import ReportService


def get_supabase():
    """Returns the globally initialized supabase client."""
    return supabase

def get_bom_repository(supabase: Client = Depends(get_supabase)) -> BOMRepository:
    """Provides an instance of the BOMRepository with the database connection injected."""
    return BOMRepository(supabase)


def get_cart_repository(supabase: Client = Depends(get_supabase)) -> CartRepository:
    """Provides an instance of the CartRepository with the database connection injected."""
    return CartRepository(supabase)

def get_customer_repository(supabase: Client = Depends(get_supabase)) -> CustomerRepository:
    """Provides an instance of the CustomerRepository with the database connection injected."""
    return CustomerRepository(supabase)


# Helper to provide the repository instance
def get_staff_repository(supabase_client: Client = Depends(get_supabase)) -> StaffRepository:
    return StaffRepository(supabase_client)


def get_order_service(supabase: Client = Depends(get_supabase)) -> OrderService:
    return OrderService(
        order_repo=OrderRepository(supabase),
        prod_repo=ProductRepository(supabase),
        cart_repo=CartRepository(supabase),
        fulfillment_repo=FulfillmentRepository(supabase),
        gcash_repo=GCashRepository(supabase),
    )


def get_order_repository(supabase: Client = Depends(get_supabase)) -> OrderRepository:
    """Provides an instance of the OrderRepository with the database connection injected."""
    return OrderRepository(supabase)


def get_fulfillment_repository(supabase: Client = Depends(get_supabase)) -> FulfillmentRepository:
    """Provides an instance of the FulfillmentRepository."""
    return FulfillmentRepository(supabase)


def get_delivery_repository(supabase: Client = Depends(get_supabase)) -> DeliveryRepository:
    """Provides an instance of the DeliveryRepository."""
    return DeliveryRepository(supabase)

def get_pickup_repository(supabase: Client = Depends(get_supabase)) -> PickUpRepository:
    """Provides an instance of the PickUpRepository."""
    return PickUpRepository(supabase)


def get_inventory_repository(supabase: Client = Depends(get_supabase)) -> InventoryRepository:
    """Provides an instance of the InventoryRepository with the database connection injected."""
    return InventoryRepository(supabase)


def get_supply_chain_service(
    bom_repo: BOMRepository = Depends(get_bom_repository),
    inventory_repo: InventoryRepository = Depends(get_inventory_repository),
    cart_repo: CartRepository = Depends(get_cart_repository)
) -> SupplyChainService:
    return SupplyChainService(bom_repo, inventory_repo, cart_repo)

def get_product_repository(supabase: Client = Depends(get_supabase)) -> ProductRepository:
    """Provides an instance of the CustomerRepository with the database connection injected."""
    return ProductRepository(supabase)

def get_report_service(
    repo: OrderRepository = Depends(get_order_repository)
) -> ReportService:
    return ReportService(repo=repo)


def get_rider_repository(supabase: Client = Depends(get_supabase)) -> RiderRepository:
    """Provides an instance of the RiderRepository with the database connection injected."""
    return RiderRepository(supabase)