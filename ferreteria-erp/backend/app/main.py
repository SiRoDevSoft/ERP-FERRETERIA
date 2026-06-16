"""
Punto de entrada de la API — Ferretería ERP.
Configura FastAPI, CORS, routers y jobs programados.
"""
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from apscheduler.schedulers.background import BackgroundScheduler
from app.config import get_settings

settings = get_settings()

# ── Instancia principal ───────────────────────────────────────
app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    description="API REST para sistema de gestión de ferreterías.",
    docs_url="/docs" if settings.debug else None,   # Swagger solo en DEBUG
    redoc_url="/redoc" if settings.debug else None,
)

# ── CORS ──────────────────────────────────────────────────────
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.allowed_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# ── Routers (se agregan en cada etapa) ───────────────────────
# from app.routers import auth, articulos, stock, ventas, compras
# app.include_router(auth.router,      prefix="/api/v1/auth",      tags=["Auth"])
# app.include_router(articulos.router, prefix="/api/v1/articulos", tags=["Artículos"])
# app.include_router(stock.router,     prefix="/api/v1/stock",     tags=["Stock"])
# app.include_router(ventas.router,    prefix="/api/v1/ventas",    tags=["Ventas"])
# app.include_router(compras.router,   prefix="/api/v1/compras",   tags=["Compras"])


# ── Jobs programados ──────────────────────────────────────────
scheduler = BackgroundScheduler()

@scheduler.scheduled_job("cron", hour=3, minute=0, id="dias_sin_movimiento")
def job_dias_sin_movimiento():
    """
    Corre todos los días a las 3:00 AM.
    Incrementa dias_sin_movimiento para artículos sin actividad.
    Ver: ferr.fn_recalcular_dias_sin_movimiento() en 1B SQL.
    """
    from app.database import SessionLocal
    db = SessionLocal()
    try:
        db.execute("SELECT ferr.fn_recalcular_dias_sin_movimiento()")
        db.commit()
    except Exception as e:
        db.rollback()
        print(f"[ERROR] job_dias_sin_movimiento: {e}")
    finally:
        db.close()


@app.on_event("startup")
def startup():
    scheduler.start()
    print(f"✅ {settings.app_name} v{settings.app_version} iniciado")


@app.on_event("shutdown")
def shutdown():
    scheduler.shutdown()


# ── Health check ──────────────────────────────────────────────
@app.get("/health", tags=["Sistema"])
def health():
    """Verificar que la API está funcionando."""
    return {"status": "ok", "version": settings.app_version}
