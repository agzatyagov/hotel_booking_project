from fastapi import HTTPException
import psycopg
from psycopg import errors as pg_errors


def map_db_error(exc: Exception) -> HTTPException:
    """Преобразует ошибку PostgreSQL в HTTP-ответ."""
    if isinstance(exc, pg_errors.ExclusionViolation):
        return HTTPException(409, detail=f"Booking conflict: {exc}")
    if isinstance(exc, pg_errors.UniqueViolation):
        return HTTPException(409, detail=f"Duplicate: {exc}")
    if isinstance(exc, pg_errors.ForeignKeyViolation):
        return HTTPException(400, detail=f"Foreign key violation: {exc}")
    if isinstance(exc, pg_errors.CheckViolation):
        return HTTPException(400, detail=f"Check violation: {exc}")
    if isinstance(exc, pg_errors.RaiseException):
        return HTTPException(400, detail=f"Business rule violation: {exc}")
    if isinstance(exc, psycopg.Error):
        return HTTPException(500, detail=f"Database error: {exc}")
    return HTTPException(500, detail=f"Unexpected error: {exc}")