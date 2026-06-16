"""
Configuración central de la aplicación.
Lee todas las variables desde .env — sin hardcodes.
"""
from pydantic_settings import BaseSettings
from functools import lru_cache


class Settings(BaseSettings):
    # Aplicación
    app_name: str = "Ferretería ERP"
    app_version: str = "1.0.0"
    debug: bool = False
    allowed_origins: list[str] = ["http://localhost:5173"]

    # Base de datos
    database_url: str
    database_url_test: str = ""

    # Seguridad
    secret_key: str
    algorithm: str = "HS256"
    access_token_expire_minutes: int = 60
    refresh_token_expire_days: int = 7

    # ARCA / AFIP
    arca_api_url: str = ""
    arca_cuit: str = ""
    arca_certificado_path: str = ""
    arca_clave_privada_path: str = ""
    arca_modo: str = "TESTING"

    # Almacenamiento
    storage_backend: str = "local"
    storage_local_path: str = "./storage"

    class Config:
        env_file = ".env"
        env_file_encoding = "utf-8"


@lru_cache()
def get_settings() -> Settings:
    """
    Retorna la instancia única de configuración (singleton con caché).
    Usar con Depends(get_settings) en los endpoints de FastAPI.
    """
    return Settings()
