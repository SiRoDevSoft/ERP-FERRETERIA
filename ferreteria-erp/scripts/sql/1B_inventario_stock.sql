-- ============================================================
-- FERRETERÍA ERP — ETAPA 1B
-- Tablas: Inventario / Stock
-- Motor: PostgreSQL 15+
-- Versión: 1.0 | Junio 2026
-- Depende de: Etapa 1A (empresas, sucursales, articulos, usuarios)
-- ============================================================
-- ORDEN DE CREACIÓN:
--   1. ubicaciones          (mapa del depósito — árbol jerárquico)
--   2. stock_quant          (saldo actual por artículo + ubicación)
--   3. stock_move           (diario de movimientos — inmutable)
--   4. Índices
--   5. Triggers
--      5a. fn_actualizar_timestamp        (reutilizada de 1A)
--      5b. fn_stock_move_actualiza_quant  (corazón del sistema)
--      5c. fn_stock_move_actualiza_dias   (dias_sin_movimiento en articulos)
--      5d. fn_validar_stock_move          (validaciones antes de insertar)
--   6. Datos iniciales (ubicaciones estándar para la empresa demo)
-- ============================================================

SET search_path TO ferr, public;

-- Extensión necesaria para búsqueda de texto (si no se activó en 1A)
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- ============================================================
-- 1. UBICACIONES
-- Árbol jerárquico del depósito. Inspirado en stock.location de Odoo.
-- Cada nodo puede tener un padre — permite estructura anidada.
-- Las ubicaciones VIRTUAL son abstractas: no existen físicamente
-- pero permiten modelar "viene del proveedor" o "sale al cliente".
-- ============================================================
CREATE TABLE ubicaciones (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)    ON DELETE RESTRICT,
    sucursal_id         INTEGER         REFERENCES sucursales(id)           ON DELETE SET NULL,
    padre_id            INTEGER         REFERENCES ubicaciones(id)          ON DELETE RESTRICT,  -- NULL = raíz

    nombre              VARCHAR(150)    NOT NULL,
    nombre_completo     VARCHAR(500),                                        -- calculado: "SUC. MITRE / Stock / Estante A"
    tipo                VARCHAR(20)     NOT NULL DEFAULT 'ALMACEN',

    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_ubicacion_nombre_padre    UNIQUE (empresa_id, padre_id, nombre),
    CONSTRAINT ck_ubicacion_tipo            CHECK  (tipo IN (
                                                'VIRTUAL',      -- abstracta: VIRTUAL/Proveedor, VIRTUAL/Clientes, VIRTUAL/Ajuste
                                                'RECEPCION',    -- donde llega mercadería del proveedor
                                                'ALMACEN',      -- depósito principal — origen de ventas
                                                'PREPARACION',  -- armado de pedidos para reparto
                                                'SALIDA'        -- zona de entrega / carga de camión
                                            ))
);

COMMENT ON TABLE  ubicaciones               IS 'Mapa jerárquico del depósito. Nodos virtuales modelan proveedores y clientes.';
COMMENT ON COLUMN ubicaciones.padre_id      IS 'NULL indica ubicación raíz. Árbol de profundidad libre.';
COMMENT ON COLUMN ubicaciones.tipo          IS 'VIRTUAL: abstracta | RECEPCION: entrada de compras | ALMACEN: stock disponible | PREPARACION: armado pedidos | SALIDA: despacho';
COMMENT ON COLUMN ubicaciones.nombre_completo IS 'Ruta completa calculada por trigger. Ej: SUC. MITRE / Stock / Estante A';

-- ============================================================
-- 2. STOCK_QUANT
-- Una fila por combinación artículo + ubicación.
-- Dice exactamente cuánto hay y dónde.
-- NUNCA se modifica directamente — solo mediante stock_move.
-- ============================================================
CREATE TABLE stock_quant (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)    ON DELETE RESTRICT,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)   ON DELETE RESTRICT,
    ubicacion_id        INTEGER         NOT NULL REFERENCES ubicaciones(id) ON DELETE RESTRICT,

    cantidad            NUMERIC(12,3)   NOT NULL DEFAULT 0.000,
    cantidad_reservada  NUMERIC(12,3)   NOT NULL DEFAULT 0.000,  -- reservada por ventas pendientes de entrega

    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_quant_articulo_ubicacion  UNIQUE (articulo_id, ubicacion_id),
    CONSTRAINT ck_quant_cantidad_positiva   CHECK  (cantidad >= 0),
    CONSTRAINT ck_quant_reservada_valida    CHECK  (cantidad_reservada >= 0),
    CONSTRAINT ck_quant_reservada_limite    CHECK  (cantidad_reservada <= cantidad)
);

COMMENT ON TABLE  stock_quant                       IS 'Saldo actual por artículo y ubicación. Solo se actualiza mediante stock_move — nunca editar directamente.';
COMMENT ON COLUMN stock_quant.cantidad              IS 'Cantidad física real en esta ubicación.';
COMMENT ON COLUMN stock_quant.cantidad_reservada    IS 'Cantidad comprometida por ventas pendientes de entregar. No disponible para nuevas ventas.';

-- Vista de conveniencia: stock disponible por artículo (suma todas las ubicaciones ALMACEN)
CREATE OR REPLACE VIEW v_stock_disponible AS
SELECT
    sq.empresa_id,
    sq.articulo_id,
    a.codigo_interno,
    a.nombre                                            AS articulo_nombre,
    a.unidad_medida,
    SUM(sq.cantidad)                                    AS stock_total,
    SUM(sq.cantidad_reservada)                          AS stock_reservado,
    SUM(sq.cantidad - sq.cantidad_reservada)            AS stock_disponible,
    a.stock_minimo,
    CASE
        WHEN SUM(sq.cantidad - sq.cantidad_reservada) <= 0              THEN 'SIN_STOCK'
        WHEN SUM(sq.cantidad - sq.cantidad_reservada) <= a.stock_minimo THEN 'CRITICO'
        ELSE 'OK'
    END                                                 AS estado_stock
FROM stock_quant sq
JOIN articulos   a  ON a.id = sq.articulo_id
JOIN ubicaciones u  ON u.id = sq.ubicacion_id
WHERE u.tipo = 'ALMACEN'
  AND sq.empresa_id = a.empresa_id
GROUP BY sq.empresa_id, sq.articulo_id, a.codigo_interno, a.nombre,
         a.unidad_medida, a.stock_minimo;

COMMENT ON VIEW v_stock_disponible IS 'Stock disponible por artículo sumando todas las ubicaciones ALMACEN. Excluye VIRTUAL, RECEPCION, PREPARACION, SALIDA.';

-- ============================================================
-- 3. STOCK_MOVE
-- Registro INMUTABLE de cada movimiento de stock.
-- Es el diario de stock — nunca se edita, nunca se borra.
-- Cada inserción dispara el trigger que actualiza stock_quant.
-- ============================================================
CREATE TABLE stock_move (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)        ON DELETE RESTRICT,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)       ON DELETE RESTRICT,

    -- Origen y destino
    ubicacion_origen_id INTEGER         NOT NULL REFERENCES ubicaciones(id)     ON DELETE RESTRICT,
    ubicacion_destino_id INTEGER        NOT NULL REFERENCES ubicaciones(id)     ON DELETE RESTRICT,

    -- Cantidad y fecha
    cantidad            NUMERIC(12,3)   NOT NULL,
    fecha_movimiento    TIMESTAMP       NOT NULL DEFAULT NOW(),

    -- Trazabilidad: quién y por qué
    origen_tipo         VARCHAR(20)     NOT NULL,   -- VENTA | COMPRA | AJUSTE | CAMBIO | DEVOLUCION | INICIAL
    origen_id           INTEGER,                    -- ID del documento origen (venta_id, orden_compra_id, etc.)
    usuario_id          INTEGER         REFERENCES usuarios(id) ON DELETE SET NULL,
    notas               TEXT,

    -- Auditoría (nunca se toca después de INSERT)
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT ck_move_cantidad_positiva    CHECK  (cantidad > 0),
    CONSTRAINT ck_move_origen_destino       CHECK  (ubicacion_origen_id <> ubicacion_destino_id),
    CONSTRAINT ck_move_origen_tipo          CHECK  (origen_tipo IN (
                                                'VENTA',
                                                'COMPRA',
                                                'AJUSTE',
                                                'CAMBIO',
                                                'DEVOLUCION',
                                                'INICIAL'       -- carga inicial de stock
                                            ))
);

COMMENT ON TABLE  stock_move                    IS 'Diario inmutable de movimientos de stock. Cada fila es un movimiento entre dos ubicaciones. NUNCA editar ni borrar.';
COMMENT ON COLUMN stock_move.origen_tipo        IS 'VENTA: salida por venta | COMPRA: entrada por OC | AJUSTE: corrección manual | CAMBIO: devolución con reemplazo | DEVOLUCION: devolución simple | INICIAL: carga inicial';
COMMENT ON COLUMN stock_move.origen_id          IS 'FK polimórfica al documento origen. Ej: si origen_tipo=VENTA, origen_id=ventas.id';
COMMENT ON COLUMN stock_move.cantidad           IS 'Siempre positiva. La dirección la dan ubicacion_origen_id y ubicacion_destino_id.';

-- Índice para auditoría por artículo (muy frecuente)
CREATE INDEX idx_stock_move_articulo        ON stock_move(articulo_id, fecha_movimiento DESC);
CREATE INDEX idx_stock_move_empresa         ON stock_move(empresa_id);
CREATE INDEX idx_stock_move_origen         ON stock_move(origen_tipo, origen_id);
CREATE INDEX idx_stock_move_fecha          ON stock_move(fecha_movimiento DESC);
CREATE INDEX idx_stock_move_usuario        ON stock_move(usuario_id);

-- ============================================================
-- 4. ÍNDICES adicionales
-- ============================================================
CREATE INDEX idx_ubicaciones_empresa        ON ubicaciones(empresa_id);
CREATE INDEX idx_ubicaciones_sucursal       ON ubicaciones(sucursal_id);
CREATE INDEX idx_ubicaciones_padre          ON ubicaciones(padre_id);
CREATE INDEX idx_ubicaciones_tipo           ON ubicaciones(empresa_id, tipo);

CREATE INDEX idx_stock_quant_empresa        ON stock_quant(empresa_id);
CREATE INDEX idx_stock_quant_articulo       ON stock_quant(articulo_id);
CREATE INDEX idx_stock_quant_ubicacion      ON stock_quant(ubicacion_id);

-- ============================================================
-- 5. TRIGGERS
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- 5a. Actualizar timestamp en ubicaciones
--     (fn_actualizar_timestamp ya existe desde 1A)
-- ─────────────────────────────────────────────────────────────
CREATE TRIGGER trg_ubicaciones_ts
    BEFORE UPDATE ON ubicaciones
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

-- ─────────────────────────────────────────────────────────────
-- 5b. CORAZÓN DEL SISTEMA
--     Al insertar un stock_move, actualiza stock_quant:
--       - Resta cantidad en ubicación origen
--       - Suma cantidad en ubicación destino
--       - Crea la fila en stock_quant si no existe (UPSERT)
--       - Las ubicaciones VIRTUAL no generan quant (son abstractas)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_stock_move_actualiza_quant()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_tipo_origen   VARCHAR(20);
    v_tipo_destino  VARCHAR(20);
BEGIN
    -- Obtener tipos de ubicación para saber si son VIRTUAL
    SELECT tipo INTO v_tipo_origen  FROM ferr.ubicaciones WHERE id = NEW.ubicacion_origen_id;
    SELECT tipo INTO v_tipo_destino FROM ferr.ubicaciones WHERE id = NEW.ubicacion_destino_id;

    -- ── Restar en origen (si no es VIRTUAL) ──────────────────
    IF v_tipo_origen <> 'VIRTUAL' THEN
        -- UPSERT: si no existe la fila, la crea con cantidad 0 primero
        INSERT INTO ferr.stock_quant (empresa_id, articulo_id, ubicacion_id, cantidad)
        VALUES (NEW.empresa_id, NEW.articulo_id, NEW.ubicacion_origen_id, 0)
        ON CONFLICT (articulo_id, ubicacion_id) DO NOTHING;

        UPDATE ferr.stock_quant
           SET cantidad       = cantidad - NEW.cantidad,
               actualizado_en = NOW()
         WHERE articulo_id    = NEW.articulo_id
           AND ubicacion_id   = NEW.ubicacion_origen_id;

        -- Validar que no quede negativo (salvo que el artículo lo permita)
        IF EXISTS (
            SELECT 1 FROM ferr.stock_quant sq
            JOIN ferr.articulos a ON a.id = sq.articulo_id
            WHERE sq.articulo_id  = NEW.articulo_id
              AND sq.ubicacion_id = NEW.ubicacion_origen_id
              AND sq.cantidad     < 0
              AND a.permite_venta_sin_stock = FALSE
        ) THEN
            RAISE EXCEPTION
                'Stock insuficiente: artículo_id=% en ubicación_id=%. Activá permite_venta_sin_stock si querés permitirlo.',
                NEW.articulo_id, NEW.ubicacion_origen_id;
        END IF;
    END IF;

    -- ── Sumar en destino (si no es VIRTUAL) ──────────────────
    IF v_tipo_destino <> 'VIRTUAL' THEN
        INSERT INTO ferr.stock_quant (empresa_id, articulo_id, ubicacion_id, cantidad)
        VALUES (NEW.empresa_id, NEW.articulo_id, NEW.ubicacion_destino_id, NEW.cantidad)
        ON CONFLICT (articulo_id, ubicacion_id)
        DO UPDATE SET
            cantidad       = ferr.stock_quant.cantidad + NEW.cantidad,
            actualizado_en = NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_stock_move_quant
    AFTER INSERT ON stock_move
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_stock_move_actualiza_quant();

-- ─────────────────────────────────────────────────────────────
-- 5c. Al insertar un stock_move, resetear dias_sin_movimiento
--     del artículo a 0 (hubo actividad hoy)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_stock_move_actualiza_dias()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    UPDATE ferr.articulos
       SET dias_sin_movimiento = 0,
           actualizado_en      = NOW()
     WHERE id = NEW.articulo_id;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_stock_move_dias
    AFTER INSERT ON stock_move
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_stock_move_actualiza_dias();

-- ─────────────────────────────────────────────────────────────
-- 5d. Validaciones ANTES de insertar un stock_move
--     - Artículo y ubicaciones pertenecen a la misma empresa
--     - No se puede mover entre dos ubicaciones VIRTUAL
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_validar_stock_move()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_empresa_art       INTEGER;
    v_empresa_origen    INTEGER;
    v_empresa_destino   INTEGER;
    v_tipo_origen       VARCHAR(20);
    v_tipo_destino      VARCHAR(20);
BEGIN
    -- Verificar que artículo pertenece a la empresa
    SELECT empresa_id INTO v_empresa_art
      FROM ferr.articulos WHERE id = NEW.articulo_id;

    IF v_empresa_art <> NEW.empresa_id THEN
        RAISE EXCEPTION
            'El artículo_id % no pertenece a la empresa_id %',
            NEW.articulo_id, NEW.empresa_id;
    END IF;

    -- Verificar que ubicaciones pertenecen a la empresa
    SELECT empresa_id, tipo INTO v_empresa_origen, v_tipo_origen
      FROM ferr.ubicaciones WHERE id = NEW.ubicacion_origen_id;

    SELECT empresa_id, tipo INTO v_empresa_destino, v_tipo_destino
      FROM ferr.ubicaciones WHERE id = NEW.ubicacion_destino_id;

    IF v_empresa_origen <> NEW.empresa_id THEN
        RAISE EXCEPTION
            'La ubicación origen_id % no pertenece a la empresa_id %',
            NEW.ubicacion_origen_id, NEW.empresa_id;
    END IF;

    IF v_empresa_destino <> NEW.empresa_id THEN
        RAISE EXCEPTION
            'La ubicación destino_id % no pertenece a la empresa_id %',
            NEW.ubicacion_destino_id, NEW.empresa_id;
    END IF;

    -- No permitir movimientos entre dos ubicaciones VIRTUAL
    IF v_tipo_origen = 'VIRTUAL' AND v_tipo_destino = 'VIRTUAL' THEN
        RAISE EXCEPTION
            'No se puede crear un stock_move entre dos ubicaciones VIRTUAL (origen=%, destino=%)',
            NEW.ubicacion_origen_id, NEW.ubicacion_destino_id;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validar_stock_move
    BEFORE INSERT ON stock_move
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_validar_stock_move();

-- ─────────────────────────────────────────────────────────────
-- 5e. Actualizar nombre_completo de ubicación
--     Al insertar o modificar una ubicación, recalcula la ruta
--     completa recursivamente (ej: "SUC. MITRE / Stock / Estante A")
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_calcular_nombre_completo_ubicacion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_nombre_completo TEXT;
    v_padre_id        INTEGER;
    v_nombre_actual   TEXT;
    partes            TEXT[] := ARRAY[]::TEXT[];
BEGIN
    -- Recorrer el árbol hacia arriba
    v_padre_id   := NEW.padre_id;
    v_nombre_actual := NEW.nombre;
    partes := ARRAY[NEW.nombre];

    WHILE v_padre_id IS NOT NULL LOOP
        SELECT padre_id, nombre INTO v_padre_id, v_nombre_actual
          FROM ferr.ubicaciones
         WHERE id = v_padre_id;

        IF v_nombre_actual IS NOT NULL THEN
            partes := array_prepend(v_nombre_actual, partes);
        END IF;
    END LOOP;

    NEW.nombre_completo := array_to_string(partes, ' / ');
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_ubicacion_nombre_completo
    BEFORE INSERT OR UPDATE ON ubicaciones
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_calcular_nombre_completo_ubicacion();

-- ============================================================
-- 6. DATOS INICIALES
-- Ubicaciones estándar para la empresa demo (id=1, sucursal id=1).
-- Refleja el flujo real de Hierrosan / Odoo:
--   VIRTUAL/Proveedor → Recepciones → Stock → Preparación → Salida → VIRTUAL/Clientes
-- ============================================================

-- Raíz virtual de la empresa (contenedor, no se usa en moves)
INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, NULL, NULL, 'Empresa', 'VIRTUAL');
-- id=1

-- Ubicaciones virtuales abstractas (no tienen sucursal física)
INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, NULL, 1, 'Proveedores', 'VIRTUAL');
-- id=2  → origen de todas las compras

INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, NULL, 1, 'Clientes', 'VIRTUAL');
-- id=3  → destino de todas las ventas

INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, NULL, 1, 'Ajustes', 'VIRTUAL');
-- id=4  → origen/destino de ajustes de inventario

-- Raíz de la sucursal Casa Central
INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, 1, 1, 'Casa Central', 'VIRTUAL');
-- id=5  → contenedor de todas las ubicaciones físicas

-- Ubicaciones físicas de Casa Central
INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, 1, 5, 'Recepciones', 'RECEPCION');
-- id=6  → donde llega mercadería del proveedor

INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, 1, 5, 'Stock', 'ALMACEN');
-- id=7  → depósito principal — mercadería disponible para venta

INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, 1, 5, 'Preparación', 'PREPARACION');
-- id=8  → armado de pedidos para reparto

INSERT INTO ubicaciones (empresa_id, sucursal_id, padre_id, nombre, tipo)
VALUES (1, 1, 5, 'Salida', 'SALIDA');
-- id=9  → zona de despacho / carga de camión

-- ============================================================
-- RESUMEN DE FLUJOS (para referencia al desarrollar la API)
-- ============================================================
-- Compra recibida:
--   stock_move: Proveedores(2) → Recepciones(6)   [origen_tipo=COMPRA]
--   stock_move: Recepciones(6) → Stock(7)          [origen_tipo=COMPRA]
--
-- Venta - Retira cliente (1 paso):
--   stock_move: Stock(7) → Clientes(3)             [origen_tipo=VENTA]
--
-- Venta - Reparto (2 pasos):
--   stock_move: Stock(7) → Preparación(8)          [origen_tipo=VENTA]
--   stock_move: Preparación(8) → Salida(9)         [origen_tipo=VENTA]
--   stock_move: Salida(9) → Clientes(3)            [origen_tipo=VENTA]
--
-- Devolución / Cambio:
--   stock_move: Clientes(3) → Stock(7)             [origen_tipo=DEVOLUCION o CAMBIO]
--
-- Ajuste de inventario (faltante):
--   stock_move: Stock(7) → Ajustes(4)              [origen_tipo=AJUSTE]
--
-- Ajuste de inventario (sobrante):
--   stock_move: Ajustes(4) → Stock(7)              [origen_tipo=AJUSTE]
--
-- Carga inicial de stock:
--   stock_move: Ajustes(4) → Stock(7)              [origen_tipo=INICIAL]
-- ============================================================

-- ============================================================
-- FIN ETAPA 1B
-- Próxima etapa: 1C — ventas, clientes, listas de precios,
--                      compras, proveedores (completo), facturas
-- ============================================================

-- ============================================================
-- CORRECCIONES Y ADICIONES — Revisión post-análisis
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- CORRECCIÓN 1: dias_sin_movimiento
-- El trigger 5c resetea a 0 cuando hay movimiento — correcto.
-- Pero falta la función que incrementa el contador diariamente.
-- Se ejecuta vía pg_cron (extensión PostgreSQL) o desde el
-- backend con un job programado (APScheduler en FastAPI).
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_recalcular_dias_sin_movimiento()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    -- Incrementa 1 día a todos los artículos que no tuvieron
    -- movimiento en las últimas 24 horas
    UPDATE ferr.articulos a
       SET dias_sin_movimiento = dias_sin_movimiento + 1
     WHERE NOT EXISTS (
         SELECT 1 FROM ferr.stock_move sm
          WHERE sm.articulo_id     = a.id
            AND sm.fecha_movimiento >= NOW() - INTERVAL '24 hours'
     );
END;
$$;

COMMENT ON FUNCTION ferr.fn_recalcular_dias_sin_movimiento() IS
    'Llamar diariamente desde el backend (APScheduler) o con pg_cron: '
    'SELECT cron.schedule(''incrementar-dias-stock'', ''0 3 * * *'', '
    '$$SELECT ferr.fn_recalcular_dias_sin_movimiento()$$);';

-- ─────────────────────────────────────────────────────────────
-- CORRECCIÓN 2: Documentar cantidad_reservada
-- La columna existe en stock_quant. Se actualiza en Etapa 1C
-- cuando se confirma una venta (estado = CONFIRMADA):
--   UPDATE stock_quant SET cantidad_reservada = cantidad_reservada + X
--   WHERE articulo_id = ? AND ubicacion_id = ubicacion_stock
-- Y se libera cuando la venta se entrega o cancela.
-- ─────────────────────────────────────────────────────────────
COMMENT ON COLUMN ferr.stock_quant.cantidad_reservada IS
    'Cantidad comprometida por ventas CONFIRMADAS pero no entregadas aún. '
    'Se incrementa al confirmar una venta (Etapa 1C) y se libera al entregar o cancelar. '
    'stock_disponible = cantidad - cantidad_reservada.';

-- ─────────────────────────────────────────────────────────────
-- NOTA DE ARQUITECTURA: control de permisos para AJUSTE
-- La restricción "solo ADMIN o usuario_permitido puede hacer
-- ajustes de stock" NO se implementa en la BD sino en FastAPI:
--
--   @router.post("/stock/ajuste")
--   async def crear_ajuste(
--       current_user: Usuario = Depends(require_roles(["ADMIN", "SUPERVISOR"]))
--   ):
--       ...
--
-- La BD registra el usuario_id en stock_move para auditoría
-- completa: quién hizo el ajuste, cuándo y por qué (campo notas).
-- ─────────────────────────────────────────────────────────────

-- Vista adicional: movimientos recientes para auditoría
CREATE OR REPLACE VIEW ferr.v_stock_moves_auditoria AS
SELECT
    sm.id,
    sm.empresa_id,
    sm.fecha_movimiento,
    sm.origen_tipo,
    sm.origen_id,
    a.codigo_interno                    AS articulo_codigo,
    a.nombre                            AS articulo_nombre,
    sm.cantidad,
    a.unidad_medida,
    uo.nombre_completo                  AS ubicacion_origen,
    ud.nombre_completo                  AS ubicacion_destino,
    u.nombre                            AS usuario_nombre,
    u.rol                               AS usuario_rol,
    sm.notas
FROM ferr.stock_move   sm
JOIN ferr.articulos    a   ON a.id  = sm.articulo_id
JOIN ferr.ubicaciones  uo  ON uo.id = sm.ubicacion_origen_id
JOIN ferr.ubicaciones  ud  ON ud.id = sm.ubicacion_destino_id
LEFT JOIN ferr.usuarios u  ON u.id  = sm.usuario_id
ORDER BY sm.fecha_movimiento DESC;

COMMENT ON VIEW ferr.v_stock_moves_auditoria IS
    'Movimientos de stock con nombres completos para auditoría. '
    'Muestra quién movió qué, cuándo, de dónde y hacia dónde.';

-- ============================================================
-- FIN ETAPA 1B — VERSIÓN CORREGIDA
-- Scripts 1A + 1B cubren toda la base de inventario.
-- Próxima etapa: 1C — ventas, clientes, listas de precios,
--                      compras, proveedores completo, facturas
-- ============================================================
