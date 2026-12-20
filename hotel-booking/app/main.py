from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
import psycopg

from .errors import map_db_error
from .routers import bookings, guests, hotels, reports, rooms, services

app = FastAPI(
    title="Hotel Booking API",
    version="1.0.0",
    description="Курсовой проект: бронирование номеров и услуг отеля.",
)


@app.exception_handler(psycopg.Error)
async def psycopg_exception_handler(request: Request, exc: psycopg.Error):
    """Любая ошибка PostgreSQL -> корректный HTTP-ответ."""
    http = map_db_error(exc)
    return JSONResponse(status_code=http.status_code, content={"detail": http.detail})


app.include_router(hotels.router)
app.include_router(rooms.router)
app.include_router(guests.router)
app.include_router(services.router)
app.include_router(bookings.router)
app.include_router(reports.router)


@app.get("/health", tags=["meta"])
def health():
    return {"status": "ok"}