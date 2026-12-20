import os
import pytest
import psycopg
from psycopg.rows import dict_row

DB_URL = os.environ.get(
    "TEST_DATABASE_URL",
    os.environ.get(
        "DATABASE_URL",
        "postgresql://app_user:app_pass@db:5432/hotels",
    ),
)


@pytest.fixture
def conn():
    c = psycopg.connect(DB_URL, row_factory=dict_row)
    try:
        yield c
    finally:
        c.rollback()
        c.close()