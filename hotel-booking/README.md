# Система бронирования отелей

Курсовой проект по дисциплине «Базы данных».  
Предметная область: бронирование номеров в отелях с возможностью заказа дополнительных услуг.

**Стек:** PostgreSQL 16, FastAPI, psycopg 3, Docker Compose, pytest, GitHub Actions (CI).

---

## Запуск

```bash
cd hotel-booking
docker compose up --build
```

После старта:
- Swagger UI: http://localhost:8000/docs
- Health: http://localhost:8000/health

Остановка: `Ctrl+C` или `docker compose down`.  
Полный сброс БД: `docker compose down -v`.

---

## Структура

```
hotel-booking/
├── .github/
│   └── workflows/
│       └── ci.yml          # CI: автотесты при push/PR
├── app/                    # FastAPI-приложение
│   ├── main.py             # точка входа, подключение роутеров, обработчик ошибок
│   ├── config.py           # настройки из .env
│   ├── db.py               # соединение на запрос (commit / rollback)
│   ├── errors.py           # маппинг ошибок из PostgreSQL в HTTP
│   ├── schemas.py          # Pydantic-схемы запросов/ответов
│   └── routers/
│       ├── hotels.py       # CRUD отелей
│       ├── rooms.py        # CRUD номеров
│       ├── guests.py       # CRUD гостей
│       ├── services.py     # CRUD услуг
│       ├── bookings.py     # брони, отмена, заказ услуг, пагинация
│       └── reports.py      # аналитические отчёты (Q1, Q2, Q8)
├── sql/
│   ├── 00_schema.sql       # таблицы, индексы, триггеры, функции, VIEW/MV
│   ├── 01_seed.sql         # сид (1500 записей)
│   ├── 02_bulk_load.sql    # пакетная загрузка (staging + валидация + ошибки)
│   └── 03_migration.sql    # миграция: payment_status, total_price
├── db/
│   ├── 01_role.sql         # роль app_user
│   └── 04_grants.sql       # гранты роли
├── tests/
│   ├── conftest.py         # фикстура conn (rollback после теста)
│   └── test_api.py         # проверки Б1, Б2, Б3 и Q1, Q2, Q8
├── Dockerfile              # образ приложения
├── docker-compose.yml      # PostgreSQL + app, healthcheck, volume
├── requirements.txt        # зависимости Python
├── .env.example            # пример DATABASE_URL
└── README.md
```

---

## Проверка в Swagger

1. `GET /hotels` - 10 отелей.
2. `GET /rooms` - 200 номеров.
3. `GET /guests` - 55 гостей.
4. `POST /bookings` - создать бронь (201):
   ```json
   {
     "guest_id": 1,
     "room_id": 1,
     "date_in": "2027-01-10",
     "date_out": "2027-01-15"
   }
   ```
5. `POST /bookings/{id}/cancel` - отмена (200, `status: cancelled`).
6. `POST /bookings/{id}/services` - заказ услуги (201).
7. `GET /reports/available-rooms?hotel_id=1&date_in=2027-01-01&date_out=2027-01-05` - свободные номера.
8. `GET /reports/revenue-by-city` - выручка по городам.
9. `GET /reports/guest-ltv?limit=10` - LTV гостей.
10. `GET /bookings?status=active&page=1&size=5&order_by=total_price&order=desc` - пагинация.

---

## Тесты и CI

Локально:

```bash
docker compose exec app pytest -v
```

Ожидаемо: 6 passed - проверки Б1, Б2, Б3 и запросов Q1, Q2, Q8.

**CI:** `.github/workflows/ci.yml` поднимает PostgreSQL 16, накатывает `01_role.sql → 00_schema.sql → 01_seed.sql → 04_grants.sql` и запускает `pytest` при каждом push/PR в `main`.

---

## БД: ключевые объекты

**Таблицы:** `hotels`, `guests`, `guest_profiles`, `rooms`, `prices_of_rooms`, `services`, `bookings`, `booking_rooms`, `service_history`, `audit_log`.

**Связи:** 1:1 - `guests ↔ guest_profiles`; 1:M - `hotels->rooms`, `hotels->services`, `guests->bookings`, `bookings->booking_rooms`, `bookings->service_history`, `rooms->prices_of_rooms`.

**Триггеры:**
- Б1 `trg_b1_booking_rooms_overlap` - запрет пересечения дат бронирования одного номера;
- Б2 `trg_b2_service_period` - услуга в период активной брони и из того же отеля;
- Б3 `trg_b3_booking_status` - допустимые переходы статусов;
- Б4 `trg_b4_audit_log` - аудит `bookings` и `prices_of_rooms`;
- `trg_sync_booking_dates_total` - синхронизация дат и `total_price`.

**Функции:** `book_room`, `cancel_booking`, `add_service_to_booking`, `calc_booking_total`, `refresh_mv_hotel_load`.

**VIEW / MV:** `v_active_bookings`, `v_hotel_revenue`, `mv_hotel_load`.

---

## Роли и безопасность

- Приложение работает под ролью `app_user` (`db/01_role.sql`, `db/04_grants.sql`).
- Роль имеет только `SELECT/INSERT/UPDATE/DELETE` и `EXECUTE`; DDL - под `postgres`.
- `DATABASE_URL` передаётся через `.env`, в репозитории только `.env.example`.
- Все SQL-запросы параметризованы (`%s`).
