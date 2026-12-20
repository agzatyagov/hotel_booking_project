
-- 1. TABLES

CREATE TABLE hotels (
    hotel_id   BIGSERIAL PRIMARY KEY,
    name       VARCHAR(100) NOT NULL,
    city       VARCHAR(100) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_hotels_name_city UNIQUE (name, city)
);

CREATE TABLE guests (
    guest_id   BIGSERIAL PRIMARY KEY,
    name       VARCHAR(100) NOT NULL,
    email      VARCHAR(150) NOT NULL UNIQUE,
    phone      VARCHAR(20)  NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_guests_email CHECK (email ~* '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'),
    CONSTRAINT chk_guests_phone CHECK (phone ~ '^\+?[0-9]{7,20}$')
);

-- Связь 1:1 с guests (профиль гостя)
CREATE TABLE guest_profiles (
    guest_id    BIGINT PRIMARY KEY
                REFERENCES guests(guest_id) ON DELETE CASCADE ON UPDATE CASCADE,
    birth_date  DATE,
    passport    VARCHAR(30) UNIQUE,
    citizenship VARCHAR(60) NOT NULL DEFAULT 'РФ',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_profile_birth_date
        CHECK (birth_date IS NULL OR birth_date < CURRENT_DATE)
);

CREATE TABLE rooms (
    room_id     BIGSERIAL PRIMARY KEY,
    hotel_id    BIGINT NOT NULL
                REFERENCES hotels(hotel_id) ON DELETE CASCADE ON UPDATE CASCADE,
    room_number VARCHAR(10) NOT NULL,
    price       NUMERIC(10,2) NOT NULL CHECK (price > 0),
    capacity    SMALLINT NOT NULL DEFAULT 2 CHECK (capacity BETWEEN 1 AND 20),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_rooms_hotel_number UNIQUE (hotel_id, room_number)
);

-- История цен на номер (rooms.price - текущая цена, денормализация-кэш)
CREATE TABLE prices_of_rooms (
    por_id     BIGSERIAL PRIMARY KEY,
    room_id    BIGINT NOT NULL
               REFERENCES rooms(room_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    new_price  NUMERIC(10,2) NOT NULL CHECK (new_price > 0),
    valid_from DATE NOT NULL DEFAULT CURRENT_DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_prices_room_valid_from UNIQUE (room_id, valid_from)
);

CREATE TABLE services (
    service_id BIGSERIAL PRIMARY KEY,
    hotel_id   BIGINT NOT NULL
               REFERENCES hotels(hotel_id) ON DELETE CASCADE ON UPDATE CASCADE,
    name       VARCHAR(100) NOT NULL,
    price      NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    is_active  BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_services_hotel_name UNIQUE (hotel_id, name)
);

CREATE TABLE bookings (
    booking_id     BIGSERIAL PRIMARY KEY,
    guest_id       BIGINT NOT NULL
                   REFERENCES guests(guest_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    date_in        DATE NOT NULL,
    date_out       DATE NOT NULL,
    status         VARCHAR(20) NOT NULL DEFAULT 'active'
                   CHECK (status IN ('active','cancelled','completed')),
    payment_status VARCHAR(20) NOT NULL DEFAULT 'unpaid'
                   CHECK (payment_status IN ('unpaid','partial','paid','refunded')),
    total_price    NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (total_price >= 0),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_bookings_dates CHECK (date_out > date_in)
);

CREATE TABLE booking_rooms (
    booking_id       BIGINT NOT NULL
                     REFERENCES bookings(booking_id) ON DELETE CASCADE ON UPDATE CASCADE,
    room_id          BIGINT NOT NULL
                     REFERENCES rooms(room_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    date_in          DATE NOT NULL,
    date_out         DATE NOT NULL,
    price_at_booking NUMERIC(10,2) NOT NULL CHECK (price_at_booking > 0),
    CONSTRAINT pk_booking_rooms PRIMARY KEY (booking_id, room_id),
    CONSTRAINT chk_booking_rooms_dates CHECK (date_out > date_in)
);

CREATE TABLE service_history (
    usage_id     BIGSERIAL PRIMARY KEY,
    service_id   BIGINT NOT NULL
                 REFERENCES services(service_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    guest_id     BIGINT NOT NULL
                 REFERENCES guests(guest_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    booking_id   BIGINT NOT NULL
                 REFERENCES bookings(booking_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    service_date DATE NOT NULL,
    quantity     SMALLINT NOT NULL DEFAULT 1 CHECK (quantity BETWEEN 1 AND 100),
    price_at_use NUMERIC(10,2) NOT NULL CHECK (price_at_use >= 0),
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE audit_log (
    audit_id   BIGSERIAL PRIMARY KEY,
    table_name VARCHAR(60) NOT NULL,
    operation  CHAR(1) NOT NULL CHECK (operation IN ('I','U','D')),
    row_id     BIGINT NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    changed_by TEXT NOT NULL DEFAULT current_user,
    old_data   JSONB,
    new_data   JSONB
);



-- 2. INDEXES

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE INDEX idx_bookings_guest             ON bookings(guest_id);
CREATE INDEX idx_bookings_status_dates      ON bookings(status, date_in, date_out);
CREATE INDEX idx_bookings_payment_status    ON bookings(payment_status);

CREATE INDEX idx_booking_rooms_booking      ON booking_rooms(booking_id);
CREATE INDEX idx_booking_rooms_room_dates   ON booking_rooms(room_id, date_in, date_out);

CREATE INDEX idx_booking_rooms_dates_gist
    ON booking_rooms USING gist (room_id, daterange(date_in, date_out, '[)'));

CREATE INDEX idx_service_history_booking    ON service_history(booking_id);
CREATE INDEX idx_service_history_service_dt ON service_history(service_id, service_date);
CREATE INDEX idx_service_history_guest      ON service_history(guest_id);

CREATE INDEX idx_prices_room_valid_from     ON prices_of_rooms(room_id, valid_from DESC);

CREATE INDEX idx_rooms_hotel                ON rooms(hotel_id);
CREATE INDEX idx_services_hotel             ON services(hotel_id);

CREATE INDEX idx_audit_log_table_row        ON audit_log(table_name, row_id);
CREATE INDEX idx_audit_log_changed_at       ON audit_log(changed_at DESC);




-- 3. TRIGGERS


-- Б1. Запрет пересечения дат бронирования одного номера
CREATE OR REPLACE FUNCTION trg_b1_booking_rooms_overlap()
RETURNS TRIGGER AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM booking_rooms br
        JOIN bookings b ON b.booking_id = br.booking_id
        WHERE br.room_id = NEW.room_id
          AND br.booking_id <> NEW.booking_id
          AND b.status <> 'cancelled'
          AND daterange(br.date_in, br.date_out, '[)')
              && daterange(NEW.date_in, NEW.date_out, '[)')
    ) THEN
        RAISE EXCEPTION
            'B1: Room % already has an active booking overlapping [%, %)',
            NEW.room_id, NEW.date_in, NEW.date_out
            USING ERRCODE = 'exclusion_violation';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_b1_booking_rooms_overlap
BEFORE INSERT OR UPDATE OF room_id, date_in, date_out ON booking_rooms
FOR EACH ROW EXECUTE FUNCTION trg_b1_booking_rooms_overlap();


-- Б2. Период оказания услуги + принадлежность услуги отелю брони
CREATE OR REPLACE FUNCTION trg_b2_service_period()
RETURNS TRIGGER AS $$
DECLARE
    v_booking RECORD;
    v_service_hotel BIGINT;
BEGIN
    SELECT booking_id, date_in, date_out, status
    INTO v_booking
    FROM bookings
    WHERE booking_id = NEW.booking_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'B2: Booking % not found', NEW.booking_id;
    END IF;

    IF v_booking.status <> 'active' THEN
        RAISE EXCEPTION
            'B2: Cannot add service to booking % with status %',
            NEW.booking_id, v_booking.status;
    END IF;

    IF NEW.service_date < v_booking.date_in OR NEW.service_date > v_booking.date_out THEN
        RAISE EXCEPTION
            'B2: Service date % outside booking period [%, %]',
            NEW.service_date, v_booking.date_in, v_booking.date_out;
    END IF;

    SELECT hotel_id INTO v_service_hotel
    FROM services WHERE service_id = NEW.service_id;

    IF NOT EXISTS (
        SELECT 1
        FROM booking_rooms br
        JOIN rooms r ON r.room_id = br.room_id
        WHERE br.booking_id = NEW.booking_id
          AND r.hotel_id = v_service_hotel
    ) THEN
        RAISE EXCEPTION
            'B2: Service % (hotel %) does not belong to any hotel in booking %',
            NEW.service_id, v_service_hotel, NEW.booking_id;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_b2_service_period
BEFORE INSERT OR UPDATE ON service_history
FOR EACH ROW EXECUTE FUNCTION trg_b2_service_period();


-- Б3. Контроль смены статусов брони
CREATE OR REPLACE FUNCTION trg_b3_booking_status()
RETURNS TRIGGER AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;

    IF OLD.status IN ('cancelled', 'completed') THEN
        RAISE EXCEPTION
            'B3: Booking % status % is terminal, cannot change to %',
            OLD.booking_id, OLD.status, NEW.status;
    END IF;

    IF OLD.status = 'active' AND NEW.status IN ('cancelled', 'completed') THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION
        'B3: Invalid status transition % -> % for booking %',
        OLD.status, NEW.status, OLD.booking_id;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_b3_booking_status
BEFORE UPDATE OF status ON bookings
FOR EACH ROW EXECUTE FUNCTION trg_b3_booking_status();


-- Б4. Аудит изменений bookings и prices_of_rooms
CREATE OR REPLACE FUNCTION trg_b4_audit_log()
RETURNS TRIGGER AS $$
DECLARE
    v_row_id BIGINT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_row_id := (to_jsonb(OLD) ->> TG_ARGV[0])::BIGINT;
        INSERT INTO audit_log(table_name, operation, row_id, old_data)
        VALUES (TG_TABLE_NAME, 'D', v_row_id, to_jsonb(OLD));
        RETURN OLD;

    ELSIF TG_OP = 'UPDATE' THEN
        v_row_id := (to_jsonb(NEW) ->> TG_ARGV[0])::BIGINT;
        INSERT INTO audit_log(table_name, operation, row_id, old_data, new_data)
        VALUES (TG_TABLE_NAME, 'U', v_row_id, to_jsonb(OLD), to_jsonb(NEW));
        RETURN NEW;

    ELSIF TG_OP = 'INSERT' THEN
        v_row_id := (to_jsonb(NEW) ->> TG_ARGV[0])::BIGINT;
        INSERT INTO audit_log(table_name, operation, row_id, new_data)
        VALUES (TG_TABLE_NAME, 'I', v_row_id, to_jsonb(NEW));
        RETURN NEW;
    END IF;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_b4_audit_bookings
AFTER INSERT OR UPDATE OR DELETE ON bookings
FOR EACH ROW EXECUTE FUNCTION trg_b4_audit_log('booking_id');

CREATE TRIGGER trg_b4_audit_prices_of_rooms
AFTER INSERT OR UPDATE OR DELETE ON prices_of_rooms
FOR EACH ROW EXECUTE FUNCTION trg_b4_audit_log('por_id');


-- Синхронизация bookings.date_in/date_out и total_price
CREATE OR REPLACE FUNCTION trg_sync_booking_dates_total()
RETURNS TRIGGER AS $$
DECLARE
    v_booking_id BIGINT;
    v_min_in     DATE;
    v_max_out    DATE;
    v_total      NUMERIC(12,2);
BEGIN
    v_booking_id := COALESCE(NEW.booking_id, OLD.booking_id);

    SELECT MIN(date_in), MAX(date_out)
    INTO v_min_in, v_max_out
    FROM booking_rooms
    WHERE booking_id = v_booking_id;

    SELECT
        COALESCE((
            SELECT SUM(price_at_booking * (date_out - date_in))
            FROM booking_rooms
            WHERE booking_id = v_booking_id
        ), 0)
        +
        COALESCE((
            SELECT SUM(price_at_use * quantity)
            FROM service_history
            WHERE booking_id = v_booking_id
        ), 0)
    INTO v_total;

    IF v_min_in IS NOT NULL THEN
        UPDATE bookings
        SET date_in     = v_min_in,
            date_out    = v_max_out,
            total_price = v_total
        WHERE booking_id = v_booking_id
          AND (date_in <> v_min_in
               OR date_out <> v_max_out
               OR total_price <> v_total);
    ELSE
        UPDATE bookings
        SET total_price = v_total
        WHERE booking_id = v_booking_id
          AND total_price <> v_total;
    END IF;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_sync_booking_rooms
AFTER INSERT OR UPDATE OR DELETE ON booking_rooms
FOR EACH ROW EXECUTE FUNCTION trg_sync_booking_dates_total();

CREATE TRIGGER trg_sync_service_history
AFTER INSERT OR UPDATE OR DELETE ON service_history
FOR EACH ROW EXECUTE FUNCTION trg_sync_booking_dates_total();




-- 4. FUNCTIONS 

-- Атомарное создание брони
CREATE OR REPLACE FUNCTION book_room(
    p_guest_id BIGINT,
    p_room_id  BIGINT,
    p_date_in  DATE,
    p_date_out DATE
) RETURNS BIGINT AS $$
DECLARE
    v_booking_id BIGINT;
BEGIN
    IF p_date_out <= p_date_in THEN
        RAISE EXCEPTION 'date_out (%) must be after date_in (%)', p_date_out, p_date_in;
    END IF;

    PERFORM 1 FROM rooms WHERE room_id = p_room_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Room % not found', p_room_id;
    END IF;

    INSERT INTO bookings(guest_id, date_in, date_out, status)
    VALUES (p_guest_id, p_date_in, p_date_out, 'active')
    RETURNING booking_id INTO v_booking_id;

    INSERT INTO booking_rooms(booking_id, room_id, date_in, date_out, price_at_booking)
    SELECT v_booking_id, p_room_id, p_date_in, p_date_out, price
    FROM rooms WHERE room_id = p_room_id;

    RETURN v_booking_id;
END;
$$ LANGUAGE plpgsql;


-- Отмена брони
CREATE OR REPLACE FUNCTION cancel_booking(p_booking_id BIGINT)
RETURNS VOID AS $$
BEGIN
    UPDATE bookings
    SET status = 'cancelled',
        payment_status = CASE
            WHEN payment_status IN ('paid', 'partial') THEN 'refunded'
            ELSE payment_status
        END
    WHERE booking_id = p_booking_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Booking % not found', p_booking_id;
    END IF;
END;
$$ LANGUAGE plpgsql;


-- Добавление услуги к брони (валидация периода/отеля - в Б2)
CREATE OR REPLACE FUNCTION add_service_to_booking(
    p_booking_id   BIGINT,
    p_service_id   BIGINT,
    p_service_date DATE,
    p_quantity     SMALLINT DEFAULT 1
) RETURNS BIGINT AS $$
DECLARE
    v_usage_id BIGINT;
BEGIN
    INSERT INTO service_history(
        service_id, guest_id, booking_id,
        service_date, quantity, price_at_use
    )
    SELECT p_service_id, b.guest_id, p_booking_id,
           p_service_date, p_quantity, s.price
    FROM bookings b
    JOIN services s ON s.service_id = p_service_id
    WHERE b.booking_id = p_booking_id
    RETURNING usage_id INTO v_usage_id;

    IF v_usage_id IS NULL THEN
        RAISE EXCEPTION 'Booking % or service % not found', p_booking_id, p_service_id;
    END IF;

    RETURN v_usage_id;
END;
$$ LANGUAGE plpgsql;


-- Расчёт стоимости брони на лету
CREATE OR REPLACE FUNCTION calc_booking_total(p_booking_id BIGINT)
RETURNS NUMERIC AS $$
    SELECT
        COALESCE((SELECT SUM(price_at_booking * (date_out - date_in))
                  FROM booking_rooms WHERE booking_id = p_booking_id), 0)
        +
        COALESCE((SELECT SUM(price_at_use * quantity)
                  FROM service_history WHERE booking_id = p_booking_id), 0);
$$ LANGUAGE sql;




-- 5. VIEWS

-- VIEW 1: активные брони
CREATE OR REPLACE VIEW v_active_bookings AS
SELECT b.booking_id,
       b.guest_id,
       b.date_in,
       b.date_out,
       b.total_price,
       b.payment_status
FROM bookings b
WHERE b.status = 'active';

-- VIEW 2: выручка по отелям
CREATE OR REPLACE VIEW v_hotel_revenue AS
SELECT h.hotel_id,
       h.name AS hotel_name,
       h.city,
       COUNT(DISTINCT b.booking_id) AS bookings_count,
       COALESCE(SUM(b.total_price), 0) AS revenue
FROM hotels h
LEFT JOIN rooms r          ON r.hotel_id = h.hotel_id
LEFT JOIN booking_rooms br ON br.room_id = r.room_id
LEFT JOIN bookings b       ON b.booking_id = br.booking_id
WHERE b.status IN ('active','completed')
GROUP BY h.hotel_id, h.name, h.city;

-- MATERIALIZED VIEW: загрузка отелей по месяцам
DROP MATERIALIZED VIEW IF EXISTS mv_hotel_load;
CREATE MATERIALIZED VIEW mv_hotel_load AS
SELECT h.hotel_id,
       h.name AS hotel_name,
       DATE_TRUNC('month', br.date_in)::DATE AS month,
       COUNT(DISTINCT br.booking_id) AS bookings_count,
       SUM(br.price_at_booking * (br.date_out - br.date_in)) AS room_revenue
FROM hotels h
JOIN rooms r          ON r.hotel_id = h.hotel_id
JOIN booking_rooms br ON br.room_id = r.room_id
JOIN bookings b       ON b.booking_id = br.booking_id
WHERE b.status <> 'cancelled'
GROUP BY h.hotel_id, h.name, DATE_TRUNC('month', br.date_in);

CREATE UNIQUE INDEX mv_hotel_load_pk ON mv_hotel_load (hotel_id, month);

CREATE OR REPLACE FUNCTION refresh_mv_hotel_load()
RETURNS VOID AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_hotel_load;
END;
$$ LANGUAGE plpgsql;