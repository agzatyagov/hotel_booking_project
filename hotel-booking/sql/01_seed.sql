-- 01_seed.sql - воспроизводимый сид 
BEGIN;
SELECT setseed(0.42);

TRUNCATE audit_log, service_history, booking_rooms, bookings,
         prices_of_rooms, services, rooms, guest_profiles, guests, hotels
RESTART IDENTITY CASCADE;

ALTER TABLE booking_rooms DISABLE TRIGGER trg_b1_booking_rooms_overlap;

-- 10 отелей
INSERT INTO hotels(name, city)
SELECT 'Hotel ' || g, (ARRAY['Москва','СПб','Казань','Сочи','Екатеринбург'])[1 + (g % 5)]
FROM generate_series(1, 10) g;

-- 50 гостей
INSERT INTO guests(name, email, phone)
SELECT 'Guest ' || g,
       'guest' || g || '@example.com',
       '+7' || lpad((7000000000 + g)::text, 10, '0')
FROM generate_series(1, 50) g;

-- 50 профилей (1:1)
INSERT INTO guest_profiles(guest_id, birth_date, passport, citizenship)
SELECT guest_id,
       DATE '1980-01-01' + ((guest_id * 41 % 10000)::int),
       'P' || lpad(guest_id::text, 8, '0'),
       'РФ'
FROM guests;

-- 200 номеров
INSERT INTO rooms(hotel_id, room_number, price, capacity)
SELECT h.hotel_id, (100 + r)::text,
       round((3000 + random() * 10000)::numeric, 2),
       (ARRAY[1,2,2,3])[1 + (r % 4)]
FROM hotels h CROSS JOIN generate_series(1, 20) r;

-- 200 цен
INSERT INTO prices_of_rooms(room_id, new_price, valid_from)
SELECT room_id, price, DATE '2024-01-01' + ((room_id % 200)::int)
FROM rooms;

-- 100 услуг (10 на отель)
INSERT INTO services(hotel_id, name, price)
SELECT h.hotel_id,
       (ARRAY['Завтрак','Ужин','Спа','Трансфер','Уборка',
              'Парковка','Мини-бар','Экскурсия','Прачечная','Конференц-зал'])[s]
         || ' ' || h.hotel_id,
       round((500 + random() * 4000)::numeric, 2)
FROM hotels h CROSS JOIN generate_series(1, 10) s;

-- 300 броней
INSERT INTO bookings(guest_id, date_in, date_out, status, payment_status)
SELECT 1 + (g % 50),
       DATE '2025-01-01' + ((g % 200)::int),
       DATE '2025-01-01' + ((g % 200)::int) + (1 + g % 7),
       (ARRAY['completed','completed','active','cancelled'])[1 + (g % 4)],
       (ARRAY['paid','paid','partial','unpaid'])[1 + (g % 4)]
FROM generate_series(1, 300) g;

-- 300 booking_rooms: без пересечений по построению
INSERT INTO booking_rooms(booking_id, room_id, date_in, date_out, price_at_booking)
SELECT
    b.booking_id,
    r.room_id,
    DATE '2025-01-01' + ((b.booking_id / 200) * 10)::int,
    DATE '2025-01-01' + ((b.booking_id / 200) * 10 + 1 + (b.booking_id % 7))::int,
    round((3000 + random() * 10000)::numeric, 2)
FROM bookings b
CROSS JOIN LATERAL (
    SELECT room_id FROM rooms ORDER BY room_id LIMIT 1 OFFSET (b.booking_id % 200)
) r
WHERE b.status <> 'cancelled'
LIMIT 300;

-- 300 service_history (услуга из отеля брони, дата)
INSERT INTO service_history(service_id, guest_id, booking_id, service_date,
                            quantity, price_at_use)
SELECT s.service_id, b.guest_id, b.booking_id,
       b.date_in + ((b.booking_id % GREATEST(1, b.date_out - b.date_in))::int),
       1, s.price
FROM bookings b
JOIN booking_rooms br ON br.booking_id = b.booking_id
JOIN rooms r ON r.room_id = br.room_id
JOIN LATERAL (
    SELECT service_id, price FROM services
    WHERE hotel_id = r.hotel_id
    ORDER BY service_id LIMIT 1
) s ON TRUE
WHERE b.status = 'active'
LIMIT 300;

-- Доп данные для Q4/Q6/Q7

-- Q4: вторая цена для чётных номеров
INSERT INTO prices_of_rooms(room_id, new_price, valid_from)
SELECT room_id,
       round((price * 1.1)::numeric, 2),
       DATE '2024-01-01' + ((room_id % 200)::int) + 90
FROM rooms
WHERE room_id % 2 = 0;

-- Q6: 5 гостей без броней
INSERT INTO guests(name, email, phone)
SELECT 'Lurker ' || g,
       'lurker' || g || '@example.com',
       '+7' || lpad((7999000000 + g)::text, 10, '0')
FROM generate_series(1, 5) g;

-- Q7: разнести created_at по месяцам
UPDATE bookings
SET created_at = date_in::timestamptz + interval '1 day'
WHERE created_at > NOW() - interval '1 day';

-- включение Б1
ALTER TABLE booking_rooms ENABLE TRIGGER trg_b1_booking_rooms_overlap;

-- обновление MATERIALIZED VIEW
REFRESH MATERIALIZED VIEW mv_hotel_load;

COMMIT;