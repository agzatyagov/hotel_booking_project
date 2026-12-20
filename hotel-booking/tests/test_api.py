import pytest
import psycopg

import os

DB_URL = os.environ.get(
    "TEST_DATABASE_URL",
    os.environ.get(
        "DATABASE_URL",
        "postgresql://app_user:app_pass@db:5432/hotels",
    ),
)


def make_hotel(cur, name="TestHotel", city="TestCity"):
    cur.execute(
        "INSERT INTO hotels(name, city) VALUES (%s, %s) RETURNING hotel_id",
        (name, city),
    )
    return cur.fetchone()["hotel_id"]


def make_room(cur, hotel_id, number="T1", price=1000, capacity=2):
    cur.execute(
        "INSERT INTO rooms(hotel_id, room_number, price, capacity) "
        "VALUES (%s, %s, %s, %s) RETURNING room_id",
        (hotel_id, number, price, capacity),
    )
    return cur.fetchone()["room_id"]


def make_guest(cur, name="TestGuest", email="test@example.com", phone="+79990001122"):
    cur.execute(
        "INSERT INTO guests(name, email, phone) VALUES (%s, %s, %s) RETURNING guest_id",
        (name, email, phone),
    )
    return cur.fetchone()["guest_id"]


def make_service(cur, hotel_id, name="Breakfast", price=500):
    cur.execute(
        "INSERT INTO services(hotel_id, name, price) VALUES (%s, %s, %s) RETURNING service_id",
        (hotel_id, name, price),
    )
    return cur.fetchone()["service_id"]


# Б1: запрет пересечения дат бронирования

def test_booking_overlap_forbidden(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur)
        r = make_room(cur, h)
        g = make_guest(cur)
        cur.execute("SELECT book_room(%s, %s, %s, %s)", (g, r, "2027-01-01", "2027-01-05"))
        with pytest.raises(psycopg.errors.ExclusionViolation):
            cur.execute("SELECT book_room(%s, %s, %s, %s)", (g, r, "2027-01-03", "2027-01-07"))


# Б3: завершённую бронь нельзя снова сделать активной 

def test_completed_booking_is_terminal(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur)
        r = make_room(cur, h)
        g = make_guest(cur)
        cur.execute("SELECT book_room(%s, %s, %s, %s) AS bid",
                    (g, r, "2027-02-01", "2027-02-05"))
        bid = cur.fetchone()["bid"]
        cur.execute("UPDATE bookings SET status = 'completed' WHERE booking_id = %s", (bid,))
        with pytest.raises(psycopg.errors.RaiseException):
            cur.execute("UPDATE bookings SET status = 'active' WHERE booking_id = %s", (bid,))


# Б2: услуга вне периода брони запрещена

def test_service_outside_booking_period(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur)
        r = make_room(cur, h)
        g = make_guest(cur)
        s = make_service(cur, h)
        cur.execute("SELECT book_room(%s, %s, %s, %s) AS bid",
                    (g, r, "2027-03-01", "2027-03-05"))
        bid = cur.fetchone()["bid"]
        with pytest.raises(psycopg.errors.RaiseException):
            cur.execute(
                "SELECT add_service_to_booking(%s, %s, %s, %s)",
                (bid, s, "2027-03-10", 1),
            )


# Q2: выручка по городам (контрольные данные)

def test_revenue_by_city_controlled(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur, city="ControlledCity")
        r = make_room(cur, h, price=5000)
        g = make_guest(cur)
        cur.execute("SELECT book_room(%s, %s, %s, %s) AS bid",
                    (g, r, "2027-04-01", "2027-04-05"))
        bid = cur.fetchone()["bid"]
        cur.execute("UPDATE bookings SET status = 'completed' WHERE booking_id = %s", (bid,))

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
              AND h.city = 'ControlledCity'
            GROUP BY h.city
            HAVING SUM(b.total_price) > 0
            """
        )
        rows = cur.fetchall()
        assert len(rows) == 1
        assert rows[0]["bookings"] == 1
        assert float(rows[0]["revenue"]) == 5000 * 4  # 20000


# Q1: свободные номера

def test_available_rooms_controlled(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur)
        r_free = make_room(cur, h, number="FREE1", price=1000)
        r_busy = make_room(cur, h, number="BUSY1", price=1500)
        g = make_guest(cur)
        cur.execute("SELECT book_room(%s, %s, %s, %s)",
                    (g, r_busy, "2027-05-01", "2027-05-05"))

        cur.execute(
            """
            SELECT r.room_id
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
            """,
            (h, "2027-05-01", "2027-05-05"),
        )
        free_ids = [row["room_id"] for row in cur.fetchall()]
        assert r_free in free_ids
        assert r_busy not in free_ids


# Q8: LTV гостя

def test_guest_ltv_controlled(conn):
    with conn.cursor() as cur:
        h = make_hotel(cur)
        r = make_room(cur, h, price=2000)
        g = make_guest(cur)
        cur.execute("SELECT book_room(%s, %s, %s, %s) AS bid",
                    (g, r, "2027-06-01", "2027-06-04"))
        bid = cur.fetchone()["bid"]
        cur.execute("UPDATE bookings SET status = 'completed' WHERE booking_id = %s", (bid,))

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
            SELECT g.guest_id, gs.bookings_count, gs.lifetime_value,
                   RANK() OVER (ORDER BY gs.lifetime_value DESC) AS ltv_rank
            FROM guest_stats gs
            JOIN guests g ON g.guest_id = gs.guest_id
            WHERE g.guest_id = %s
            """,
            (g,),
        )
        row = cur.fetchone()
        assert row is not None
        assert row["bookings_count"] == 1
        assert float(row["lifetime_value"]) == 2000 * 3  # 6000