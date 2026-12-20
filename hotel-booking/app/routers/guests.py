from fastapi import APIRouter, Depends, HTTPException
import psycopg

from ..db import get_db
from ..schemas import GuestIn, GuestOut

router = APIRouter(prefix="/guests", tags=["guests"])


@router.get("/", response_model=list[GuestOut])
def list_guests(conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("SELECT guest_id, name, email, phone FROM guests ORDER BY guest_id")
        return cur.fetchall()


@router.get("/{guest_id}", response_model=GuestOut)
def get_guest(guest_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "SELECT guest_id, name, email, phone FROM guests WHERE guest_id = %s",
            (guest_id,),
        )
        row = cur.fetchone()
        if not row:
            raise HTTPException(404, "Guest not found")
        return row


@router.post("/", response_model=GuestOut, status_code=201)
def create_guest(payload: GuestIn, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO guests(name, email, phone) VALUES (%s, %s, %s) "
            "RETURNING guest_id, name, email, phone",
            (payload.name, payload.email, payload.phone),
        )
        return cur.fetchone()


@router.delete("/{guest_id}", status_code=204)
def delete_guest(guest_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("DELETE FROM guests WHERE guest_id = %s RETURNING guest_id",
                    (guest_id,))
        if not cur.fetchone():
            raise HTTPException(404, "Guest not found")