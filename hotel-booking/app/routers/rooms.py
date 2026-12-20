from typing import Optional
from fastapi import APIRouter, Depends, HTTPException
import psycopg

from ..db import get_db
from ..schemas import RoomIn, RoomOut

router = APIRouter(prefix="/rooms", tags=["rooms"])


@router.get("/", response_model=list[RoomOut])
def list_rooms(hotel_id: Optional[int] = None, conn=Depends(get_db)):
    sql = "SELECT room_id, hotel_id, room_number, price, capacity FROM rooms"
    params = []
    if hotel_id is not None:
        sql += " WHERE hotel_id = %s"
        params.append(hotel_id)
    sql += " ORDER BY room_id"
    with conn.cursor() as cur:
        cur.execute(sql, params)
        return cur.fetchall()


@router.get("/{room_id}", response_model=RoomOut)
def get_room(room_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT room_id, hotel_id, room_number, price, capacity "
            "FROM rooms WHERE room_id = %s",
            (room_id,),
        )
        row = cur.fetchone()
        if not row:
            raise HTTPException(404, "Room not found")
        return row


@router.post("/", response_model=RoomOut, status_code=201)
def create_room(payload: RoomIn, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO rooms(hotel_id, room_number, price, capacity) "
            "VALUES (%s, %s, %s, %s) "
            "RETURNING room_id, hotel_id, room_number, price, capacity",
            (payload.hotel_id, payload.room_number, payload.price, payload.capacity),
        )
        return cur.fetchone()


@router.delete("/{room_id}", status_code=204)
def delete_room(room_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("DELETE FROM rooms WHERE room_id = %s RETURNING room_id",
                    (room_id,))
        if not cur.fetchone():
            raise HTTPException(404, "Room not found")