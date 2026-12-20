from datetime import date
from fastapi import APIRouter, Depends, Query
import psycopg

from ..db import get_db

router = APIRouter(prefix="/reports", tags=["reports"])


@router.get("/available-rooms")
def available_rooms(
    hotel_id: int,
    date_in: date,
    date_out: date,
    conn: psycopg.Connection = Depends(get_db),
):
    """Q1: свободные номера отеля на даты."""
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT r.room_id, r.room_number, r.price, r.capacity
            FROM rooms r
            WHERE r.hotel_id = %s
              AND NOT EXISTS (
                  SELECT 1
                  FROM booking_rooms br
                  JOIN bookings b ON b.booking_id = br.booking_id
                  WHERE br.room_id = r.room_id
                    AND b.status <> 'cancelled'
                    AND daterange(br.date_in, br.date_out, '[)')
                        && daterange(%s::date, %s::date, '[)')
              )
            ORDER BY r.price
            """,
            (hotel_id, date_in, date_out),
        )
        return cur.fetchall()


@router.get("/revenue-by-city")
def revenue_by_city(conn=Depends(get_db)):
    """Q2: выручка по городам."""
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT h.city,
                   COUNT(DISTINCT b.booking_id) AS bookings,
                   SUM(b.total_price)           AS revenue
            FROM hotels h
            JOIN rooms r          ON r.hotel_id = h.hotel_id
            JOIN booking_rooms br ON br.room_id = r.room_id
            JOIN bookings b       ON b.booking_id = br.booking_id
            WHERE b.status IN ('active','completed')
            GROUP BY h.city
            HAVING SUM(b.total_price) > 10000
            ORDER BY revenue DESC
            """
        )
        return cur.fetchall()


@router.get("/guest-ltv")
def guest_ltv(limit: int = Query(10, ge=1, le=100), conn=Depends(get_db)):
    """Q8: LTV гостя + ранг."""
    with conn.cursor() as cur:
        cur.execute(
            """
            WITH guest_stats AS (
                SELECT b.guest_id,
                       COUNT(*)           AS bookings_count,
                       SUM(b.total_price) AS lifetime_value
                FROM bookings b
                WHERE b.status IN ('completed','active')
                GROUP BY b.guest_id
            )
            SELECT g.guest_id,
                   g.name,
                   gs.bookings_count,
                   gs.lifetime_value,
                   RANK() OVER (ORDER BY gs.lifetime_value DESC) AS ltv_rank
            FROM guest_stats gs
            JOIN guests g ON g.guest_id = gs.guest_id
            ORDER BY gs.lifetime_value DESC
            LIMIT %s
            """,
            (limit,),
        )
        return cur.fetchall()