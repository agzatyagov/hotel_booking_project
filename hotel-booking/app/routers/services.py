from fastapi import APIRouter, Depends, HTTPException
import psycopg

from ..db import get_db
from ..schemas import ServiceIn, ServiceOut

router = APIRouter(prefix="/services", tags=["services"])


@router.get("/", response_model=list[ServiceOut])
def list_services(hotel_id: int | None = None, conn=Depends(get_db)):
    sql = "SELECT service_id, hotel_id, name, price FROM services"
    params = []
    if hotel_id is not None:
        sql += " WHERE hotel_id = %s"
        params.append(hotel_id)
    sql += " ORDER BY service_id"
    with conn.cursor() as cur:
        cur.execute(sql, params)
        return cur.fetchall()


@router.post("/", response_model=ServiceOut, status_code=201)
def create_service(payload: ServiceIn, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute(
            "INSERT INTO services(hotel_id, name, price) VALUES (%s, %s, %s) "
            "RETURNING service_id, hotel_id, name, price",
            (payload.hotel_id, payload.name, payload.price),
        )
        return cur.fetchone()


@router.delete("/{service_id}", status_code=204)
def delete_service(service_id: int, conn=Depends(get_db)):
    with conn.cursor() as cur:
        cur.execute("DELETE FROM services WHERE service_id = %s RETURNING service_id",
                    (service_id,))
        if not cur.fetchone():
            raise HTTPException(404, "Service not found")