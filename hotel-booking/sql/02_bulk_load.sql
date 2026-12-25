BEGIN;

CREATE TEMP TABLE stg_bookings (
    row_id         BIGSERIAL PRIMARY KEY,
    guest_id       BIGINT,
    room_id        BIGINT,
    date_in        DATE,
    date_out       DATE,
    status         TEXT,
    payment_status TEXT,
    total_price    NUMERIC(12,2)
) ON COMMIT DROP;

CREATE TEMP TABLE stg_booking_errors (
    row_id  BIGINT,
    reason  TEXT,
    payload JSONB
) ON COMMIT DROP;

INSERT INTO stg_bookings(guest_id, room_id, date_in, date_out, status, payment_status, total_price)
SELECT
    CASE WHEN gs % 50 = 0 THEN 999999 ELSE 1 + (gs % 50) END,
    1 + (gs % 200),
    DATE '2025-01-01' + ((gs % 700)::int),
    DATE '2025-01-01' + ((gs % 700)::int) + (1 + gs % 10),
    (ARRAY['active','completed','cancelled'])[1 + (gs % 3)],
    (ARRAY['paid','partial','unpaid'])[1 + (gs % 3)],
    CASE WHEN gs % 37 = 0 THEN -100 ELSE round((3000 + random() * 10000)::numeric, 2) END
FROM generate_series(1, 10000) gs;

INSERT INTO stg_booking_errors(row_id, reason, payload)
SELECT row_id, reason, to_jsonb(s) - 'reason'
FROM (
    SELECT s.*,
           CASE
               WHEN s.date_out <= s.date_in THEN 'date_out<=date_in'
               WHEN s.total_price < 0 THEN 'negative_total'
               WHEN NOT EXISTS (SELECT 1 FROM guests g WHERE g.guest_id = s.guest_id) THEN 'guest_not_found'
               WHEN NOT EXISTS (SELECT 1 FROM rooms r WHERE r.room_id = s.room_id) THEN 'room_not_found'
           END AS reason
    FROM stg_bookings s
) s
WHERE reason IS NOT NULL;

DELETE FROM stg_bookings s
USING stg_booking_errors e
WHERE e.row_id = s.row_id;

DO $$
DECLARE
    v_batch INT := 2000;
    v_off   INT := 0;
    v_rows  INT;
BEGIN
    LOOP
        WITH src AS (
            SELECT *
            FROM stg_bookings
            ORDER BY row_id
            OFFSET v_off LIMIT v_batch
        ),
        ins AS (
            INSERT INTO bookings(guest_id, date_in, date_out, status, payment_status)
            SELECT guest_id, date_in, date_out, status, payment_status
            FROM src
            RETURNING booking_id
        )
        SELECT count(*) INTO v_rows FROM ins;

        EXIT WHEN v_rows = 0;
        v_off := v_off + v_batch;
    END LOOP;
END $$;

SELECT
    (SELECT count(*) FROM stg_bookings)       AS valid_rows,
    (SELECT count(*) FROM stg_booking_errors) AS error_rows;

COMMIT;