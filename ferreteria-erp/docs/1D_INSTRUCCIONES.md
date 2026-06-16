# Etapa 1D — Alembic + Tests de Integridad

## Dónde va cada archivo

```
ferreteria-erp/
├── backend/
│   ├── alembic.ini                          ← acá
│   ├── migrations/
│   │   └── env.py                           ← reemplazar el generado por Alembic
│   └── tests/
│       ├── conftest.py                      ← acá
│       └── test_bd_integridad.py            ← acá
└── (scripts/sql/ ya los tenés de antes)
```

---

## Paso 1 — Crear entorno virtual e instalar dependencias

```bash
# Desde la carpeta backend/
cd backend
python -m venv .venv
source .venv/Scripts/activate      # Windows Git Bash

pip install -r requirements.txt
```

Vas a ver que instala FastAPI, SQLAlchemy, Alembic, pytest, etc.

---

## Paso 2 — Inicializar Alembic

```bash
# Todavía en backend/ con el entorno activado
alembic init migrations
```

Esto crea la carpeta `migrations/` con algunos archivos.
**Reemplazá** `migrations/env.py` con el archivo `migrations_env.py` que te entregué.

---

## Paso 3 — Copiar el .env

```bash
# Desde la raíz del proyecto ferreteria-erp/
cp .env.example .env
```

El `.env` ya tiene los valores correctos para desarrollo local con Docker.

---

## Paso 4 — Marcar la BD como "al día"

Los scripts SQL (1A, 1B, 1C) ya crearon todas las tablas.
Le decimos a Alembic que no necesita hacer nada más:

```bash
# En backend/ con entorno activado
alembic stamp head
```

Deberías ver: `INFO  [alembic.runtime.migration] Running stamp_revision -> head`

---

## Paso 5 — Ejecutar los tests

```bash
# En backend/ con entorno activado
pytest tests/test_bd_integridad.py -v
```

### Resultado esperado:
```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  Ferretería ERP — Tests de Integridad BD
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

PASSED tests/test_bd_integridad.py::TestTablasExisten::test_todas_las_tablas_existen
PASSED tests/test_bd_integridad.py::TestTablasExisten::test_vistas_existen
PASSED tests/test_bd_integridad.py::TestDatosSeed::test_empresa_demo_existe
... (22 tests en total)

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  ✅ BD VERIFICADA — 22 tests pasaron
  Lista para Etapa 2 (Backend FastAPI)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

---

## Si algún test falla

- **Error de conexión**: verificar que Docker está corriendo (`docker ps`)
- **Error de tabla**: verificar que ejecutaste los 3 scripts SQL en orden (1A → 1B → 1C)
- **Error de constraint**: la BD tiene un problema de integridad — revisar el script que falló
