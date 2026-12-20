from fastapi import APIRouter, Depends, HTTPException
import psycopg

from ..db import get_db
from ..schemas import HotelIn, HotelOut

router = APIRouter(prefix="/hotels", tags=["hotels"])


@router.get("/", response_model=list[HotelOut])
def list_hotels(conn: psycopg.Connection = Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("SELECT hotel_id, name, city FROM hotels ORDER BY hotel_id")
        return cur.fetchall()


@router.get("/{hotel_id}", response_model=HotelOut)
def get_hotel(hotel_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("SELECT hotel_id, name, city FROM hotels WHERE hotel_id = %s",
                    (hotel_id,))
        row = cur.fetchone()
        if not row:
            raise HTTPException(404, "Hotel not found")
        return row


@router.post("/", response_model=HotelOut, status_code=201)
def create_hotel(payload: HotelIn, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO hotels(name, city) VALUES (%s, %s) "
            "RETURNING hotel_id, name, city",
            (payload.name, payload.city),
        )
        return cur.fetchone()


@router.delete("/{hotel_id}", status_code=204)
def delete_hotel(hotel_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("DELETE FROM hotels WHERE hotel_id = %s RETURNING hotel_id",
                    (hotel_id,))
        if not cur.fetchone():
            raise HTTPException(404, "Hotel not found")