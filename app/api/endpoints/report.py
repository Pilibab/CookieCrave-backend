from datetime import date
from fastapi import APIRouter, HTTPException, Depends # 👈 1. Import Depends
from typing import Optional
from app.dto.report import WeeklySummary 
from app.service.report_service import ReportService
from app.api.deps import get_report_service

router = APIRouter(
    prefix="/reports",
    tags=["reports"]
)


@router.get(
    "/weekly",
    response_model=WeeklySummary,
    summary="Get weekly order and revenue summary"
)
def get_weekly_summary(
    week_start: Optional[str] = None,
    service: ReportService = Depends(get_report_service)
) -> WeeklySummary:
    parsed_date: date | None = None

    if week_start is not None:
        try:
            parsed_date = date.fromisoformat(week_start)
        except ValueError:
            raise HTTPException(
                status_code=422,
                detail="Invalid date format. Use YYYY-MM-DD (e.g. 2026-05-26)."
            )

    return service.get_weekly_summary(week_start=parsed_date) 