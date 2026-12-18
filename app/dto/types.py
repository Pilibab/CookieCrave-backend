from decimal import Decimal
from typing import Annotated
from pydantic import Field



# product prices, order amount 
Decimal10_2 = Annotated[Decimal, Field(max_digits=10, decimal_places=2,  ge=0.00)]
