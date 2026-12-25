BEGIN;

ALTER TABLE bookings ADD COLUMN IF NOT EXISTS payment_status VARCHAR(20);
ALTER TABLE bookings ADD COLUMN IF NOT EXISTS total_price NUMERIC(12,2);

UPDATE bookings SET payment_status = 'unpaid' WHERE payment_status IS NULL;

UPDATE bookings b
SET total_price = COALESCE((
    SELECT SUM(r.price * (b.date_out - b.date_in))
    FROM booking_rooms br
    JOIN rooms r ON r.room_id = br.room_id
    WHERE br.booking_id = b.booking_id
), 0)
WHERE total_price IS NULL;

ALTER TABLE bookings ALTER COLUMN payment_status SET NOT NULL;
ALTER TABLE bookings ALTER COLUMN payment_status SET DEFAULT 'unpaid';
ALTER TABLE bookings ALTER COLUMN total_price SET NOT NULL;
ALTER TABLE bookings ALTER COLUMN total_price SET DEFAULT 0;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'bookings_payment_status_check') THEN
        ALTER TABLE bookings ADD CONSTRAINT bookings_payment_status_check
            CHECK (payment_status IN ('unpaid','partial','paid','refunded'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'bookings_total_price_check') THEN
        ALTER TABLE bookings ADD CONSTRAINT bookings_total_price_check
            CHECK (total_price >= 0);
    END IF;
END $$;

COMMIT;