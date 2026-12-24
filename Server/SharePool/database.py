import os
import ssl
from contextlib import contextmanager
import pymysql


def connect():
    host = os.environ.get("DB_HOST", "127.0.0.1")
    options = {}
    if host not in ("localhost", "127.0.0.1", "::1"):
        ca = os.environ.get("DB_SSL_CA")
        if not ca:
            raise RuntimeError("DB_SSL_CA is required for a remote database")
        options["ssl"] = ssl.create_default_context(cafile=ca)
    return pymysql.connect(
        host=host, port=int(os.environ.get("DB_PORT", "3306")),
        user=os.environ["DB_USER"], password=os.environ["DB_PASSWORD"],
        database=os.environ["DB_NAME"], charset="utf8mb4",
        cursorclass=pymysql.cursors.DictCursor, connect_timeout=5,
        read_timeout=10, write_timeout=10, autocommit=False,
        init_command="SET time_zone = '+00:00'", **options,
    )


@contextmanager
def transaction():
    db = connect()
    try:
        with db.cursor() as cursor:
            yield cursor
        db.commit()
    except BaseException:
        db.rollback()
        raise
    finally:
        db.close()
