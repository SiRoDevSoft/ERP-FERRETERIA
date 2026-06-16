# Ferretería ERP

Sistema de gestión especializado para ferreterías y corralones.
Desarrollado por **SilvioDev** — Junio 2026.

## Stack Tecnológico

| Capa | Tecnología |
|------|-----------|
| Backend API | FastAPI + Python 3.11 |
| Base de datos | PostgreSQL 15 |
| BD Local (offline) | SQLite |
| Frontend | React 18 + TypeScript + TailwindCSS |
| Desktop | Electron |
| Migraciones | Alembic |
| Deploy Frontend | Vercel |
| Deploy Backend | Fly.io / Hetzner |

## Estructura del Proyecto

```
ferreteria-erp/
├── backend/
│   ├── app/
│   │   ├── config.py        # Variables de entorno (sin hardcodes)
│   │   ├── database.py      # Conexión PostgreSQL + SQLite
│   │   ├── main.py          # FastAPI + CORS + jobs programados
│   │   ├── models/          # Modelos SQLAlchemy
│   │   ├── routers/         # Endpoints por módulo
│   │   ├── schemas/         # Validación Pydantic
│   │   ├── services/        # Lógica de negocio
│   │   └── utils/           # Auth, PDF, ARCA client
│   ├── migrations/          # Alembic — migraciones versionadas
│   │   └── env.py
│   ├── tests/
│   │   ├── conftest.py
│   │   └── test_bd_integridad.py   # 22 tests de integridad
│   ├── alembic.ini
│   └── requirements.txt
├── frontend/
│   └── src/
│       ├── pages/           # Una carpeta por módulo
│       ├── components/      # Componentes reutilizables
│       ├── hooks/           # Custom hooks
│       └── stores/          # Estado global (Zustand)
├── electron/                # App de escritorio
├── scripts/
│   └── sql/
│       ├── 1A_config_articulos.sql    # ✅ Ejecutado
│       ├── 1B_inventario_stock.sql    # ✅ Ejecutado
│       └── 1C_ventas_compras.sql      # ✅ Ejecutado
├── docs/
│   └── 1D_INSTRUCCIONES.md
├── docker-compose.yml
├── .env.example             # Copiar a .env y completar
└── .gitignore
```

## Inicio Rápido

### Requisitos
- Docker Desktop
- Python 3.11+
- Node.js 20+
- Git

### 1. Levantar la base de datos
```bash
docker-compose up -d
```

### 2. Ejecutar los scripts SQL (solo la primera vez)
```bash
docker exec -i ferreteriaerp_db psql -U ferreteria -d ferreteriaerp < scripts/sql/1A_config_articulos.sql
docker exec -i ferreteriaerp_db psql -U ferreteria -d ferreteriaerp < scripts/sql/1B_inventario_stock.sql
docker exec -i ferreteriaerp_db psql -U ferreteria -d ferreteriaerp < scripts/sql/1C_ventas_compras.sql
```

### 3. Configurar el entorno
```bash
cp .env.example .env
cd backend
python -m venv .venv
source .venv/Scripts/activate    # Windows Git Bash
pip install -r requirements.txt
```

### 4. Inicializar Alembic
```bash
alembic init migrations          # genera la carpeta
# Reemplazar migrations/env.py con el existente en el repo
alembic stamp head               # marcar BD como al día
```

### 5. Verificar la base de datos
```bash
pytest tests/test_bd_integridad.py -v
# Resultado esperado: 22 tests ✅
```

### 6. Levantar el backend
```bash
uvicorn app.main:app --reload
# API disponible en http://localhost:8000
# Docs en http://localhost:8000/docs
```

## Estado del Proyecto

| Fase | Etapa | Estado |
|------|-------|--------|
| **FASE 1 — Base de Datos** | 1A Config + Artículos | ✅ Completo |
| | 1B Inventario + Stock | ✅ Completo |
| | 1C Ventas + Compras | ✅ Completo |
| | 1D Alembic + Tests | ✅ Completo |
| **FASE 2 — Backend** | 2A Setup + Auth JWT | 🔜 Próximo |
| | 2B Artículos + Stock | ⏳ Pendiente |
| | 2C Ventas + Cambios | ⏳ Pendiente |
| | 2D Compras + Proveedores | ⏳ Pendiente |
| **FASE 3 — Frontend** | 3A Setup + Diseño base | ⏳ Pendiente |
| | 3B UI Ventas | ⏳ Pendiente |
| | 3C UI Stock | ⏳ Pendiente |
| | 3D UI Compras + Reportes | ⏳ Pendiente |
| **FASE 4 — Desktop** | 4A Electron + SQLite | ⏳ Pendiente |
| | 4B Sincronización offline | ⏳ Pendiente |
| **FASE 5 — ARCA + Deploy** | 5A Wrapper ARCA | ⏳ Pendiente |
| | 5B Deploy producción | ⏳ Pendiente |

## Paleta de Colores

| Color | Hex | Uso |
|-------|-----|-----|
| Verde | `#005b54` | Primario — botones, headers |
| Teal | `#00576a` | Secundario — gradientes |
| Azul | `#005476` | Terciario — tablas, íconos |
