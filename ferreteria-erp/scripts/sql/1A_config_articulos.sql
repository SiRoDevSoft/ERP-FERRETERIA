-- ============================================================
-- FERRETERÍA ERP — ETAPA 1A
-- Tablas: Configuración Base + Artículos
-- Motor: PostgreSQL 15+
-- Versión: 1.0 | Junio 2026
-- ============================================================
-- ORDEN DE CREACIÓN (respeta dependencias FK):
--   1. empresas
--   2. sucursales
--   3. usuarios
--   4. sectores → categorias → familias
--   5. marcas
--   6. proveedores (stub — se amplía en Etapa 1C)
--   7. articulos
--   8. articulo_proveedores (relación muchos a muchos)
--   9. Índices
--  10. Triggers
--  11. Datos iniciales (seed)
-- ============================================================

-- Extensión para UUIDs (opcional, usamos SERIAL por simplicidad)
-- CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ============================================================
-- 0. SCHEMA PROPIO (aísla nuestras tablas)
-- ============================================================
CREATE SCHEMA IF NOT EXISTS ferr;
SET search_path TO ferr, public;

-- ============================================================
-- 1. EMPRESAS
-- Cada cliente del sistema es una empresa.
-- Multi-empresa desde el inicio (SaaS ready).
-- ============================================================
CREATE TABLE empresas (
    id                  SERIAL          PRIMARY KEY,
    nombre              VARCHAR(200)    NOT NULL,
    razon_social        VARCHAR(200)    NOT NULL,
    cuit                VARCHAR(13)     NOT NULL UNIQUE,        -- formato: 20-12345678-9
    domicilio           VARCHAR(300),
    telefono            VARCHAR(50),
    email               VARCHAR(150),
    logo_url            TEXT,
    moneda              VARCHAR(10)     NOT NULL DEFAULT 'ARS', -- ARS | USD
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW()
);

COMMENT ON TABLE  empresas              IS 'Clientes del sistema SaaS. Una fila por empresa contratante.';
COMMENT ON COLUMN empresas.cuit         IS 'CUIT sin guiones o con formato XX-XXXXXXXX-X';
COMMENT ON COLUMN empresas.moneda       IS 'Moneda base para precios. ARS por defecto.';

-- ============================================================
-- 2. SUCURSALES
-- Una empresa puede tener N sucursales.
-- ============================================================
CREATE TABLE sucursales (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    nombre              VARCHAR(150)    NOT NULL,
    domicilio           VARCHAR(300),
    telefono            VARCHAR(50),
    email               VARCHAR(150),
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_sucursal_nombre_empresa UNIQUE (empresa_id, nombre)
);

COMMENT ON TABLE sucursales IS 'Sucursales o depósitos de una empresa. Mínimo una por empresa.';

-- ============================================================
-- 3. USUARIOS
-- Roles: ADMIN | VENDEDOR | ALMACENERO | SUPERVISOR
-- ============================================================
CREATE TABLE usuarios (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    sucursal_id         INTEGER         REFERENCES sucursales(id) ON DELETE SET NULL,
    nombre              VARCHAR(150)    NOT NULL,
    email               VARCHAR(150)    NOT NULL,
    password_hash       VARCHAR(255)    NOT NULL,              -- bcrypt hash — nunca plano
    rol                 VARCHAR(30)     NOT NULL DEFAULT 'VENDEDOR',
    activo              BOOLEAN         NOT NULL DEFAULT TRUE,
    ultimo_acceso       TIMESTAMP,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_usuario_email_empresa UNIQUE (empresa_id, email),
    CONSTRAINT ck_usuario_rol CHECK (rol IN ('ADMIN','VENDEDOR','ALMACENERO','SUPERVISOR'))
);

COMMENT ON TABLE  usuarios              IS 'Usuarios del sistema. Email único por empresa.';
COMMENT ON COLUMN usuarios.password_hash IS 'Hash bcrypt generado por el backend. Nunca almacenar contraseña en texto plano.';
COMMENT ON COLUMN usuarios.rol          IS 'ADMIN: acceso total | VENDEDOR: ventas | ALMACENERO: stock | SUPERVISOR: reportes';

-- ============================================================
-- 4. TAXONOMÍA DE ARTÍCULOS
-- Tres niveles: Sector → Categoría → Familia
-- El cliente define los suyos — no hay datos impuestos.
-- ============================================================

-- 4a. Sectores (nivel 1)
CREATE TABLE sectores (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    codigo              VARCHAR(10)     NOT NULL,              -- ej: "01", "FE", "EL"
    nombre              VARCHAR(100)    NOT NULL,
    activo              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_sector_codigo_empresa UNIQUE (empresa_id, codigo)
);

COMMENT ON TABLE  sectores        IS 'Nivel 1 de clasificación. Ej: FERRETERÍA, ELECTRICIDAD, PLOMERÍA.';
COMMENT ON COLUMN sectores.codigo IS 'Código corto definido por el cliente. Ej: 01, FE, PL.';

-- 4b. Categorías (nivel 2)
CREATE TABLE categorias (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    sector_id           INTEGER         NOT NULL REFERENCES sectores(id) ON DELETE RESTRICT,
    codigo              VARCHAR(10)     NOT NULL,              -- ej: "0101", "0102"
    nombre              VARCHAR(150)    NOT NULL,
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_categoria_codigo_empresa UNIQUE (empresa_id, codigo)
);

COMMENT ON TABLE categorias IS 'Nivel 2 de clasificación. Ej: ABRASIVOS, HERRAMIENTAS, GRIFERÍA.';

-- 4c. Familias (nivel 3)
CREATE TABLE familias (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    categoria_id        INTEGER         NOT NULL REFERENCES categorias(id) ON DELETE RESTRICT,
    codigo              VARCHAR(10)     NOT NULL,              -- ej: "60", "64"
    nombre              VARCHAR(150)    NOT NULL,
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_familia_codigo_empresa UNIQUE (empresa_id, codigo)
);

COMMENT ON TABLE familias IS 'Nivel 3 de clasificación. Ej: HERRAMIENTAS MANUALES, HERRAMIENTAS ELÉCTRICAS.';

-- ============================================================
-- 5. MARCAS
-- ============================================================
CREATE TABLE marcas (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    nombre              VARCHAR(100)    NOT NULL,
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_marca_nombre_empresa UNIQUE (empresa_id, nombre)
);

COMMENT ON TABLE marcas IS 'Marcas o fabricantes de artículos. El cliente define las suyas.';

-- ============================================================
-- 6. PROVEEDORES (stub para FK en artículos)
-- Tabla completa se define en Etapa 1C.
-- ============================================================
CREATE TABLE proveedores (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id) ON DELETE RESTRICT,
    razon_social        VARCHAR(200)    NOT NULL,
    cuit                VARCHAR(13),
    activo              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_proveedor_cuit_empresa UNIQUE (empresa_id, cuit)
);

COMMENT ON TABLE proveedores IS 'Stub para FK. Se amplía con todos los campos en Etapa 1C.';

-- ============================================================
-- 7. ARTÍCULOS
-- Tabla central del sistema.
-- stock_actual se calcula desde stock_quant (Etapa 1B).
-- ============================================================
CREATE TABLE articulos (
    id                      SERIAL          PRIMARY KEY,
    empresa_id              INTEGER         NOT NULL REFERENCES empresas(id)   ON DELETE RESTRICT,
    familia_id              INTEGER         REFERENCES familias(id)             ON DELETE SET NULL,
    marca_id                INTEGER         REFERENCES marcas(id)               ON DELETE SET NULL,
    proveedor_principal_id  INTEGER         REFERENCES proveedores(id)          ON DELETE SET NULL,

    -- Identificación
    codigo_interno          VARCHAR(60)     NOT NULL,
    codigo_barras           VARCHAR(60),
    nombre                  VARCHAR(250)    NOT NULL,
    descripcion             TEXT,

    -- Unidad y medida
    unidad_medida           VARCHAR(20)     NOT NULL DEFAULT 'UNIDAD',

    -- Precios (en moneda de la empresa)
    precio_costo            NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    precio_venta_base       NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    margen_pct              NUMERIC(6,2)    GENERATED ALWAYS AS (
                                CASE
                                    WHEN precio_costo > 0
                                    THEN ROUND(((precio_venta_base - precio_costo) / precio_costo) * 100, 2)
                                    ELSE 0
                                END
                            ) STORED,                                           -- calculado automáticamente

    -- Stock (stock_actual viene de stock_quant — Etapa 1B)
    stock_minimo            NUMERIC(12,3)   NOT NULL DEFAULT 0.000,
    stock_maximo            NUMERIC(12,3),
    dias_sin_movimiento     INTEGER         NOT NULL DEFAULT 0,                 -- actualizado por trigger

    -- Configuración
    permite_venta_sin_stock BOOLEAN         NOT NULL DEFAULT FALSE,
    es_servicio             BOOLEAN         NOT NULL DEFAULT FALSE,             -- no genera stock_move
    imagen_url              TEXT,
    activo                  BOOLEAN         NOT NULL DEFAULT TRUE,

    -- Auditoría
    creado_por              INTEGER         REFERENCES usuarios(id) ON DELETE SET NULL,
    actualizado_por         INTEGER         REFERENCES usuarios(id) ON DELETE SET NULL,
    creado_en               TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en          TIMESTAMP       NOT NULL DEFAULT NOW(),

    -- Constraints
    CONSTRAINT uq_articulo_codigo_empresa   UNIQUE (empresa_id, codigo_interno),
    CONSTRAINT ck_articulo_unidad           CHECK  (unidad_medida IN (
                                                'UNIDAD','KG','GRAMO','LITRO','ML',
                                                'METRO','CM','M2','M3',
                                                'BOLSA','CAJA','ROLLO','PAR','JUEGO'
                                            )),
    CONSTRAINT ck_precio_costo_positivo     CHECK  (precio_costo >= 0),
    CONSTRAINT ck_precio_venta_positivo     CHECK  (precio_venta_base >= 0),
    CONSTRAINT ck_stock_minimo_positivo     CHECK  (stock_minimo >= 0)
);

COMMENT ON TABLE  articulos                     IS 'Catálogo de artículos por empresa. El stock real vive en stock_quant (Etapa 1B).';
COMMENT ON COLUMN articulos.codigo_interno      IS 'Código propio del cliente. Único por empresa.';
COMMENT ON COLUMN articulos.margen_pct          IS 'Calculado automáticamente: ((venta-costo)/costo)*100. No editable.';
COMMENT ON COLUMN articulos.dias_sin_movimiento IS 'Actualizado por trigger cada vez que hay un stock_move del artículo.';
COMMENT ON COLUMN articulos.es_servicio         IS 'Si TRUE, no genera movimiento de stock al vender (mano de obra, flete, etc).';
COMMENT ON COLUMN articulos.permite_venta_sin_stock IS 'Si TRUE, permite vender aunque stock_actual sea 0.';

-- ============================================================
-- 8. ARTÍCULO ↔ PROVEEDORES (muchos a muchos)
-- Un artículo puede tener múltiples proveedores con
-- distintos precios y códigos de referencia.
-- ============================================================
CREATE TABLE articulo_proveedores (
    id                  SERIAL          PRIMARY KEY,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)   ON DELETE CASCADE,
    proveedor_id        INTEGER         NOT NULL REFERENCES proveedores(id) ON DELETE CASCADE,
    codigo_proveedor    VARCHAR(60),                                         -- código del artículo según el proveedor
    precio_costo        NUMERIC(14,2)   NOT NULL DEFAULT 0.00,              -- precio específico de este proveedor
    es_principal        BOOLEAN         NOT NULL DEFAULT FALSE,             -- proveedor preferido
    activo              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_articulo_proveedor UNIQUE (articulo_id, proveedor_id)
);

COMMENT ON TABLE  articulo_proveedores              IS 'Un artículo puede comprarse a varios proveedores con distintos precios.';
COMMENT ON COLUMN articulo_proveedores.es_principal IS 'Solo un proveedor puede ser principal por artículo (validado por trigger).';

-- ============================================================
-- 9. ÍNDICES
-- ============================================================

-- Artículos: búsquedas frecuentes
CREATE INDEX idx_articulos_empresa         ON articulos(empresa_id);
CREATE INDEX idx_articulos_familia         ON articulos(familia_id);
CREATE INDEX idx_articulos_marca           ON articulos(marca_id);
CREATE INDEX idx_articulos_proveedor       ON articulos(proveedor_principal_id);
CREATE INDEX idx_articulos_codigo_barras   ON articulos(codigo_barras) WHERE codigo_barras IS NOT NULL;
CREATE INDEX idx_articulos_activo          ON articulos(empresa_id, activo);
CREATE INDEX idx_articulos_nombre_trgm     ON articulos USING gin(nombre gin_trgm_ops);  -- búsqueda por texto parcial

-- Taxonomía
CREATE INDEX idx_categorias_sector         ON categorias(sector_id);
CREATE INDEX idx_familias_categoria        ON familias(categoria_id);

-- Artículo-Proveedores
CREATE INDEX idx_art_prov_articulo         ON articulo_proveedores(articulo_id);
CREATE INDEX idx_art_prov_proveedor        ON articulo_proveedores(proveedor_id);

-- ============================================================
-- 10. TRIGGERS
-- ============================================================

-- 10a. Función genérica: actualiza columna actualizado_en
CREATE OR REPLACE FUNCTION ferr.fn_actualizar_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.actualizado_en = NOW();
    RETURN NEW;
END;
$$;

-- Aplicar a todas las tablas con actualizado_en
CREATE TRIGGER trg_empresas_ts
    BEFORE UPDATE ON empresas
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_sucursales_ts
    BEFORE UPDATE ON sucursales
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_usuarios_ts
    BEFORE UPDATE ON usuarios
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_proveedores_ts
    BEFORE UPDATE ON proveedores
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_articulos_ts
    BEFORE UPDATE ON articulos
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_art_prov_ts
    BEFORE UPDATE ON articulo_proveedores
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

-- ─────────────────────────────────────────────────────────────
-- 10b. Trigger: solo un proveedor principal por artículo
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_un_solo_proveedor_principal()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- Si se está marcando como principal, desmarcar los demás del mismo artículo
    IF NEW.es_principal = TRUE THEN
        UPDATE ferr.articulo_proveedores
           SET es_principal = FALSE
         WHERE articulo_id = NEW.articulo_id
           AND id <> NEW.id;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_un_proveedor_principal
    BEFORE INSERT OR UPDATE ON articulo_proveedores
    FOR EACH ROW
    WHEN (NEW.es_principal = TRUE)
    EXECUTE FUNCTION ferr.fn_un_solo_proveedor_principal();

-- ─────────────────────────────────────────────────────────────
-- 10c. Trigger: sincronizar precio_costo en articulos
--      cuando cambia el proveedor principal
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_sync_precio_costo_principal()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.es_principal = TRUE THEN
        UPDATE ferr.articulos
           SET precio_costo     = NEW.precio_costo,
               actualizado_en   = NOW()
         WHERE id = NEW.articulo_id;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sync_precio_costo
    AFTER INSERT OR UPDATE ON articulo_proveedores
    FOR EACH ROW
    WHEN (NEW.es_principal = TRUE)
    EXECUTE FUNCTION ferr.fn_sync_precio_costo_principal();

-- ─────────────────────────────────────────────────────────────
-- 10d. Trigger: validar que familia y empresa coinciden
--      (evitar asignar familia de otra empresa a un artículo)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_validar_familia_empresa()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_empresa_familia INTEGER;
BEGIN
    IF NEW.familia_id IS NOT NULL THEN
        SELECT empresa_id INTO v_empresa_familia
          FROM ferr.familias
         WHERE id = NEW.familia_id;

        IF v_empresa_familia <> NEW.empresa_id THEN
            RAISE EXCEPTION
                'La familia_id % no pertenece a la empresa_id %',
                NEW.familia_id, NEW.empresa_id;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validar_familia_empresa
    BEFORE INSERT OR UPDATE ON articulos
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_validar_familia_empresa();

-- ============================================================
-- 11. DATOS INICIALES (seed mínimo)
-- Solo lo necesario para que el sistema funcione al instalar.
-- El cliente carga sus datos a través de la interfaz.
-- ============================================================

-- Empresa demo (se elimina en producción real o se reemplaza)
INSERT INTO empresas (nombre, razon_social, cuit, moneda)
VALUES ('Mi Ferretería', 'Mi Ferretería S.R.L.', '30-00000000-0', 'ARS');

-- Sucursal principal de la empresa demo
INSERT INTO sucursales (empresa_id, nombre, domicilio)
VALUES (1, 'Casa Central', 'Domicilio a configurar');

-- Usuario administrador inicial (contraseña: "cambiar123" — hash bcrypt)
-- IMPORTANTE: el backend debe forzar cambio de contraseña en primer login
INSERT INTO usuarios (empresa_id, sucursal_id, nombre, email, password_hash, rol)
VALUES (1, 1, 'Administrador', 'admin@miferreteria.com',
        '$2b$12$placeholder_hash_cambiar_en_produccion', 'ADMIN');

-- ============================================================
-- FIN ETAPA 1A
-- Próxima etapa: 1B — Ubicaciones, stock_quant, stock_move,
--                      triggers de movimiento de inventario
-- ============================================================
