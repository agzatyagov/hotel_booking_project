from datetime import date
from pydantic import BaseModel


class HotelIn(BaseModel):
    name: str
    city: str


class HotelOut(HotelIn):
    hotel_id: int


class RoomIn(BaseModel):
    hotel_id: int
    room_number: str
    price: float
    capacity: int = 2


class RoomOut(RoomIn):
    room_id: int


class GuestIn(BaseModel):
    name: str
    email: str
    phone: str


class GuestOut(GuestIn):
    guest_id: int


class ServiceIn(BaseModel):
    hotel_id: int
    name: str
    price: float


class ServiceOut(ServiceIn):
    service_id: int


class BookingCreate(BaseModel):
    guest_id: int
    room_id: int
    date_in: date
    date_out: date


class ServiceOrder(BaseModel):
    service_id: int
    service_date: date
    quantity: int = 1