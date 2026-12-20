import psycopg
from psycopg.rows import dict_row

from .config import settings


def get_db():
    """Соединение на один запрос. Коммит - после успешного ответа, откат - при ошибке."""
    conn = psycopg.connect(settings.database_url, row_factory=dict_row)
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()