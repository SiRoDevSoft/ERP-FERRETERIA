"""
Conexión a la base de datos.
Soporta PostgreSQL (producción/desarrollo) y SQLite (modo offline local).
"""
from sqlalchemy import create_engine, event
from sqlalchemy.orm import sessionmaker, DeclarativeBase
from sqlalchemy.pool import StaticPool
from app.config import get_settings

settings = get_settings()


def _build_engine():
    """
    Crea el engine según la variable DATABASE_URL.
    Si la URL empieza con 'sqlite', usa configuración especial para SQLite.
    """
    url = settings.database_url

    if url.startswith("sqlite"):
        # SQLite: usado en modo offline (cliente sin internet)
        engine = create_engine(
            url,
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        # Activar foreign keys en SQLite (desactivadas por defecto)
        @event.listens_for(engine, "connect")
        def set_sqlite_pragma(dbapi_conn, _):
            cursor = dbapi_conn.cursor()
            cursor.execute("PRAGMA foreign_keys=ON")
            cursor.close()
        return engine

    # PostgreSQL: producción y desarrollo
    return create_engine(
        url,
        pool_pre_ping=True,      # verifica la conexión antes de usarla
        pool_size=5,             # conexiones simultáneas
        max_overflow=10,         # conexiones extra bajo carga
    )


engine = _build_engine()

SessionLocal = sessionmaker(
    autocommit=False,
    autoflush=False,
    bind=engine,
)


class Base(DeclarativeBase):
    """Clase base para todos los modelos SQLAlchemy."""
    pass


def get_db():
    """
    Dependencia de FastAPI: provee una sesión de BD por request.
    Cierra la sesión automáticamente al terminar, incluso si hay error.

    Uso:
        @router.get("/articulos")
        def listar(db: Session = Depends(get_db)):
            ...
    """
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
