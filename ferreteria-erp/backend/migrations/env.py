"""
Alembic env.py — Ferretería ERP
Lee la DATABASE_URL desde .env para no hardcodear credenciales.
Soporta migraciones online (con BD conectada) y offline (genera SQL).
"""
import os
import sys
from logging.config import fileConfig
from sqlalchemy import engine_from_config, pool
from alembic import context

# ── Agregar el backend al path para importar los modelos ─────
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app.config import get_settings
from app.database import Base

# ── Importar TODOS los modelos para que Alembic los detecte ──
# Se agregan a medida que se crean en cada etapa
# from app.models.articulos import Articulo
# from app.models.ventas import Venta
# from app.models.stock import StockMove

config = context.config
settings = get_settings()

# Inyectar la URL desde .env — sin hardcodes
config.set_main_option("sqlalchemy.url", settings.database_url)

if config.config_file_name is not None:
    fileConfig(config.config_file_name)

# Metadata de los modelos para autogenerar migraciones
target_metadata = Base.metadata


def run_migrations_offline() -> None:
    """
    Modo offline: genera el SQL sin conectarse a la BD.
    Útil para revisar qué va a hacer antes de aplicarlo.
    Comando: alembic upgrade head --sql
    """
    url = config.get_main_option("sqlalchemy.url")
    context.configure(
        url=url,
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
        version_table_schema="ferr",    # guardar alembic_version en schema ferr
    )
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online() -> None:
    """
    Modo online: se conecta a la BD y aplica los cambios.
    Comando: alembic upgrade head
    """
    connectable = engine_from_config(
        config.get_section(config.config_ini_section, {}),
        prefix="sqlalchemy.",
        poolclass=pool.NullPool,
    )
    with connectable.connect() as connection:
        context.configure(
            connection=connection,
            target_metadata=target_metadata,
            version_table_schema="ferr",    # guardar alembic_version en schema ferr
            include_schemas=True,
            include_object=lambda obj, name, type_, reflected, compare_to: (
                obj.schema == "ferr" if hasattr(obj, "schema") else True
            ),
        )
        with context.begin_transaction():
            context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
