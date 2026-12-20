from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Query
import psycopg

from ..db import get_db
from ..schemas import BookingCreate, ServiceOrder

router = APIRouter(prefix="/bookings", tags=["bookings"])

_ALLOWED_ORDER_COLS = {
    "booking_id", "date_in", "date_out", "status", "total_price", "created_at",
}


@router.post("/", status_code=201)
def create_booking(payload: BookingCreate, conn=Depends(get_db)):
    """Сценарий 1: бронирование номера. Атомарно через book_room()."""
    with conn.cursor() as cur:
        cur.execute(
            "SELECT book_room(%s, %s, %s, %s) AS booking_id",
            (payload.guest_id, payload.room_id, payload.date_in, payload.date_out),
        )
        booking_id = cur.fetchone()["booking_id"]
        cur.execute(
            "SELECT booking_id, guest_id, date_in, date_out, status, "
            "       payment_status, total_price, created_at "
            "FROM bookings WHERE booking_id = %s",
            (booking_id,),
        )
        return cur.fetchone()


@router.get("/")
def list_bookings(
    status: Optional[str] = None,
    page: int = Query(1, ge=1),
    size: int = Query(20, ge=1, le=100),
    order_by: str = Query("booking_id"),
    order: str = Query("desc"),
    conn=Depends(get_db),
):
    """Пагинация + фильтр + сортировка."""
    if order_by not in _ALLOWED_ORDER_COLS:
        raise HTTPException(400, f"order_by must be one of {sorted(_ALLOWED_ORDER_COLS)}")
    order = order.lower()
    if order not in ("asc", "desc"):
        raise HTTPException(400, "order must be 'asc' or 'desc'")

    where, params = "", []
    if status:
        where = "WHERE status = %s"
        params.append(status)

    offset = (page - 1) * size
    sql = f"""
        SELECT booking_id, guest_id, date_in, date_out, status,
               payment_status, total_price, created_at
        FROM bookings
        {where}
        ORDER BY {order_by} {order}
        LIMIT %s OFFSET %s
    """
    params += [size, offset]
    with conn.cursor() as cur:
        cur.execute(sql, params)
        return cur.fetchall()


@router.get("/{booking_id}")
def get_booking(booking_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT booking_id, guest_id, date_in, date_out, status, "
            "       payment_status, total_price, created_at "
            "FROM bookings WHERE booking_id = %s",
            (booking_id,),
        )
        row = cur.fetchone()
        if not row:
            raise HTTPException(404, "Booking not found")
        return row


@router.post("/{booking_id}/cancel")
def cancel_booking(booking_id: int, conn=Depends(get_db)):
    """Сценарий 2: отмена брони. Статус меняется через cancel_booking()."""
    with conn.cursor() as cur:
        cur.execute("SELECT cancel_booking(%s)", (booking_id,))
        cur.execute(
            "SELECT booking_id, status, payment_status FROM bookings WHERE booking_id = %s",
            (booking_id,),
        )
        row = cur.fetchone()
        if not row:
            raise HTTPException(404, "Booking not found")
        return row


@router.post("/{booking_id}/services", status_code=201)
def order_service(booking_id: int, payload: ServiceOrder, conn=Depends(get_db)):
    """Сценарий 3: заказ услуги. Проверки Б2 внутри add_service_to_booking()."""
    with conn.cursor() as cur:
        cur.execute(
            "SELECT add_service_to_booking(%s, %s, %s, %s) AS usage_id",
            (booking_id, payload.service_id, payload.service_date, payload.quantity),
        )
        usage_id = cur.fetchone()["usage_id"]
        cur.execute(
            "SELECT usage_id, service_id, guest_id, booking_id, service_date, "
            "       quantity, price_at_use "
            "FROM service_history WHERE usage_id = %s",
            (usage_id,),
        )
        return cur.fetchone()