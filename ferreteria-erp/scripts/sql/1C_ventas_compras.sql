-- ============================================================
-- FERRETERÍA ERP — ETAPA 1C
-- Tablas: Clientes, Listas de Precios, Ventas, Delivery,
--         Facturas, Proveedores (completo), Órdenes de Compra,
--         Recepción de Mercadería, Facturas Proveedor
-- Motor: PostgreSQL 15+
-- Versión: 1.0 | Junio 2026
-- Depende de: 1A + 1B ejecutados previamente
-- ============================================================
-- ORDEN DE CREACIÓN:
--   1. clientes
--   2. listas_precios
--   3. ventas + venta_lineas
--   4. delivery + delivery_lineas
--   5. facturas (clientes)
--   6. proveedores — ampliar stub de 1A
--   7. orden_compra + orden_compra_lineas
--   8. recepcion_mercaderia + recepcion_lineas
--   9. facturas_proveedor + pagos_proveedor
--  10. Índices
--  11. Triggers
--  12. Vistas
--  13. Datos iniciales
-- ============================================================

SET search_path TO ferr, public;

-- ============================================================
-- 1. CLIENTES
-- ============================================================
CREATE TABLE clientes (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    razon_social        VARCHAR(200)    NOT NULL,
    nombre_comercial    VARCHAR(200),
    cuit_dni            VARCHAR(13),
    tipo_documento      VARCHAR(10)     NOT NULL DEFAULT 'DNI',
    tipo_cliente        VARCHAR(20)     NOT NULL DEFAULT 'MINORISTA',
    domicilio           VARCHAR(300),
    localidad           VARCHAR(100),
    provincia           VARCHAR(100),
    telefono            VARCHAR(50),
    email               VARCHAR(150),
    condicion_iva       VARCHAR(30)     NOT NULL DEFAULT 'CONSUMIDOR_FINAL',
    limite_credito      NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    saldo_deuda         NUMERIC(14,2)   NOT NULL DEFAULT 0.00,   -- calculado por trigger
    activo              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_por          INTEGER         REFERENCES usuarios(id)  ON DELETE SET NULL,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT ck_cliente_tipo        CHECK (tipo_cliente   IN ('MINORISTA','MAYORISTA','PROFESIONAL','EMPRESA')),
    CONSTRAINT ck_cliente_iva         CHECK (condicion_iva  IN ('CONSUMIDOR_FINAL','RESPONSABLE_INSCRIPTO',
                                                                 'MONOTRIBUTISTA','EXENTO')),
    CONSTRAINT ck_cliente_doc         CHECK (tipo_documento IN ('DNI','CUIT','CUIL','PASAPORTE')),
    CONSTRAINT ck_saldo_no_negativo   CHECK (saldo_deuda >= 0)
);

COMMENT ON TABLE  clientes                  IS 'Clientes de la empresa. Consumidores finales y empresas.';
COMMENT ON COLUMN clientes.condicion_iva    IS 'Determina el tipo de factura a emitir: CF→B, RI→A, Mono→C.';
COMMENT ON COLUMN clientes.saldo_deuda      IS 'Actualizado automáticamente por trigger al confirmar/cancelar ventas.';
COMMENT ON COLUMN clientes.limite_credito   IS '0 = sin crédito (solo contado). >0 = crédito habilitado hasta ese monto.';

-- ============================================================
-- 2. LISTAS DE PRECIOS
-- Modeladas a partir de las 37 listas reales de Odoo:
-- SR-Contado, SR-Tarjetas, SR-BNA 3/6/.../20 Cuotas, etc.
-- ============================================================
CREATE TABLE listas_precios (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    nombre              VARCHAR(150)    NOT NULL,
    tipo                VARCHAR(20)     NOT NULL DEFAULT 'CONTADO',
    banco               VARCHAR(60),                                         -- BNA, NARANJA, VISA, etc.
    cuotas              INTEGER         NOT NULL DEFAULT 1,
    recargo_pct         NUMERIC(6,2)    NOT NULL DEFAULT 0.00,               -- recargo por cuotas (%)
    descuento_pct       NUMERIC(6,2)    NOT NULL DEFAULT 0.00,               -- descuento especial (%)
    activa              BOOLEAN         NOT NULL DEFAULT TRUE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_lista_nombre_empresa  UNIQUE (empresa_id, nombre),
    CONSTRAINT ck_lista_tipo            CHECK  (tipo IN ('CONTADO','TARJETA','CUOTAS',
                                                         'LISTA','COSTO','PROFESIONAL','WEB')),
    CONSTRAINT ck_lista_cuotas          CHECK  (cuotas >= 1),
    CONSTRAINT ck_lista_recargo         CHECK  (recargo_pct >= 0),
    CONSTRAINT ck_lista_descuento       CHECK  (descuento_pct >= 0 AND descuento_pct <= 100)
);

COMMENT ON TABLE  listas_precios            IS 'Listas de precios por empresa. Contado, tarjetas, cuotas, profesionales.';
COMMENT ON COLUMN listas_precios.recargo_pct IS 'Porcentaje de recargo sobre precio base. Ej: BNA 12 cuotas = 45%.';
COMMENT ON COLUMN listas_precios.descuento_pct IS 'Descuento especial sobre precio base. Usado en lista PROFESIONAL.';

-- ============================================================
-- 3. VENTAS (cabecera)
-- Equivalente a sale.order de Odoo
-- ============================================================
CREATE TABLE ventas (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    sucursal_id         INTEGER         NOT NULL REFERENCES sucursales(id)   ON DELETE RESTRICT,
    cliente_id          INTEGER         REFERENCES clientes(id)              ON DELETE RESTRICT,
    lista_precios_id    INTEGER         REFERENCES listas_precios(id)        ON DELETE RESTRICT,
    usuario_id          INTEGER         NOT NULL REFERENCES usuarios(id)     ON DELETE RESTRICT,

    -- Numeración
    numero              VARCHAR(20)     NOT NULL,                            -- ej: V 0001-00000042

    -- Estado principal
    estado              VARCHAR(20)     NOT NULL DEFAULT 'BORRADOR',
    estado_entrega      VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',
    estado_factura      VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',

    -- Tipo de entrega
    requiere_delivery   BOOLEAN         NOT NULL DEFAULT FALSE,

    -- Importes
    subtotal            NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    descuento_importe   NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    descuento_pct       NUMERIC(6,2)    NOT NULL DEFAULT 0.00,
    iva_pct             NUMERIC(6,2)    NOT NULL DEFAULT 21.00,
    iva_importe         NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    total               NUMERIC(14,2)   NOT NULL DEFAULT 0.00,

    -- Observaciones
    notas               TEXT,

    -- Auditoría
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),
    confirmado_en       TIMESTAMP,
    cancelado_en        TIMESTAMP,

    CONSTRAINT uq_venta_numero_empresa  UNIQUE  (empresa_id, numero),
    CONSTRAINT ck_venta_estado          CHECK   (estado         IN ('BORRADOR','CONFIRMADA','CANCELADA')),
    CONSTRAINT ck_venta_estado_entrega  CHECK   (estado_entrega IN ('PENDIENTE','EN_PREPARACION',
                                                                     'EN_CAMINO','ENTREGADA','CANCELADA')),
    CONSTRAINT ck_venta_estado_factura  CHECK   (estado_factura IN ('PENDIENTE','EMITIDA',
                                                                     'ERROR_ARCA','REINTENTANDO','ANULADA')),
    CONSTRAINT ck_venta_total_positivo  CHECK   (total >= 0)
);

COMMENT ON TABLE  ventas                    IS 'Cabecera de ventas. Equivalente a sale.order de Odoo.';
COMMENT ON COLUMN ventas.numero             IS 'Formato: V XXXX-XXXXXXXX. Generado por trigger al confirmar.';
COMMENT ON COLUMN ventas.estado             IS 'BORRADOR: editable | CONFIRMADA: genera stock_move | CANCELADA: revierte stock.';
COMMENT ON COLUMN ventas.estado_entrega     IS 'Actualizado por el módulo de delivery.';
COMMENT ON COLUMN ventas.estado_factura     IS 'Actualizado por el módulo ARCA.';

-- ============================================================
-- 4. VENTA_LINEAS (detalle)
-- ============================================================
CREATE TABLE venta_lineas (
    id                  SERIAL          PRIMARY KEY,
    venta_id            INTEGER         NOT NULL REFERENCES ventas(id)       ON DELETE CASCADE,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)    ON DELETE RESTRICT,
    cantidad            NUMERIC(12,3)   NOT NULL,
    precio_unitario     NUMERIC(14,2)   NOT NULL,
    descuento_pct       NUMERIC(6,2)    NOT NULL DEFAULT 0.00,
    subtotal            NUMERIC(14,2)   NOT NULL,                            -- calculado: cant * precio * (1 - desc/100)

    CONSTRAINT ck_venta_linea_cantidad  CHECK (cantidad > 0),
    CONSTRAINT ck_venta_linea_precio    CHECK (precio_unitario >= 0),
    CONSTRAINT ck_venta_linea_descuento CHECK (descuento_pct >= 0 AND descuento_pct <= 100),
    CONSTRAINT ck_venta_linea_subtotal  CHECK (subtotal >= 0)
);

COMMENT ON TABLE venta_lineas IS 'Líneas de detalle de cada venta. Al confirmar la venta se generan stock_moves.';

-- ============================================================
-- 5. DELIVERY (orden de entrega)
-- tipo RETIRA_CLIENTE = 1 paso
-- tipo REPARTO        = 2 pasos (preparación → salida → cliente)
-- ============================================================
CREATE TABLE delivery (
    id                      SERIAL          PRIMARY KEY,
    venta_id                INTEGER         NOT NULL REFERENCES ventas(id)       ON DELETE RESTRICT,
    sucursal_id             INTEGER         NOT NULL REFERENCES sucursales(id)   ON DELETE RESTRICT,
    ubicacion_origen_id     INTEGER         NOT NULL REFERENCES ubicaciones(id)  ON DELETE RESTRICT,
    usuario_id              INTEGER         REFERENCES usuarios(id)              ON DELETE SET NULL,

    tipo                    VARCHAR(20)     NOT NULL DEFAULT 'RETIRA_CLIENTE',
    estado                  VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',

    -- Solo para REPARTO
    direccion_destino       VARCHAR(300),
    contacto_destino        VARCHAR(150),
    telefono_destino        VARCHAR(50),

    notas                   TEXT,
    fecha_programada        TIMESTAMP,
    fecha_realizada         TIMESTAMP,
    creado_en               TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en          TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT ck_delivery_tipo     CHECK (tipo   IN ('RETIRA_CLIENTE','REPARTO')),
    CONSTRAINT ck_delivery_estado   CHECK (estado IN ('PENDIENTE','EN_PREPARACION',
                                                       'EN_CAMINO','ENTREGADO','CANCELADO'))
);

COMMENT ON TABLE  delivery              IS 'Orden de entrega generada al confirmar una venta con requiere_delivery=TRUE.';
COMMENT ON COLUMN delivery.tipo         IS 'RETIRA_CLIENTE: 1 stock_move (stock→cliente). REPARTO: 2 moves (stock→prep→salida).';

-- ============================================================
-- 6. DELIVERY_LINEAS
-- ============================================================
CREATE TABLE delivery_lineas (
    id                  SERIAL          PRIMARY KEY,
    delivery_id         INTEGER         NOT NULL REFERENCES delivery(id)     ON DELETE CASCADE,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)    ON DELETE RESTRICT,
    cantidad_pedida     NUMERIC(12,3)   NOT NULL,
    cantidad_entregada  NUMERIC(12,3)   NOT NULL DEFAULT 0.000,

    CONSTRAINT ck_del_linea_cant_pedida     CHECK (cantidad_pedida > 0),
    CONSTRAINT ck_del_linea_cant_entregada  CHECK (cantidad_entregada >= 0)
);

COMMENT ON TABLE delivery_lineas IS 'Detalle de artículos a entregar. Permite entregas parciales.';

-- ============================================================
-- 7. FACTURAS (emitidas a clientes via ARCA)
-- ============================================================
CREATE TABLE facturas (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    venta_id            INTEGER         NOT NULL REFERENCES ventas(id)       ON DELETE RESTRICT,

    -- Datos ARCA
    numero_arca         VARCHAR(30),                                         -- ej: 0001-00000042
    tipo_comprobante    VARCHAR(5)       NOT NULL DEFAULT 'B',               -- A, B, C, X (remito)
    punto_venta         INTEGER         NOT NULL DEFAULT 1,
    cae                 VARCHAR(20),                                         -- código autorización ARCA
    cae_vencimiento     DATE,

    -- Estado
    estado_arca         VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',

    -- Importes (pueden diferir de la venta si hubo ajuste)
    subtotal            NUMERIC(14,2)   NOT NULL,
    iva_importe         NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    total               NUMERIC(14,2)   NOT NULL,

    -- Auditoría
    intentos_arca       INTEGER         NOT NULL DEFAULT 0,
    ultimo_error_arca   TEXT,
    fecha_emision       TIMESTAMP,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_factura_venta         UNIQUE  (venta_id),                 -- una factura por venta
    CONSTRAINT ck_factura_tipo          CHECK   (tipo_comprobante IN ('A','B','C','X')),
    CONSTRAINT ck_factura_estado        CHECK   (estado_arca IN ('PENDIENTE','EMITIDA',
                                                                   'ERROR','REINTENTANDO','ANULADA')),
    CONSTRAINT ck_factura_intentos      CHECK   (intentos_arca >= 0)
);

COMMENT ON TABLE  facturas                  IS 'Facturas electrónicas emitidas a clientes vía ARCA/AFIP.';
COMMENT ON COLUMN facturas.tipo_comprobante IS 'A: RI→RI | B: RI→CF/Mono | C: Mono→cualquiera | X: sin valor fiscal.';
COMMENT ON COLUMN facturas.estado_arca      IS 'PENDIENTE: sin enviar | EMITIDA: aprobada por ARCA | ERROR: falló.';
COMMENT ON COLUMN facturas.intentos_arca    IS 'Contador de reintentos. Si llega a 5, se alerta al usuario.';

-- ============================================================
-- 8. PROVEEDORES — ampliar stub de 1A
-- Se usa ALTER TABLE para no romper datos existentes
-- ============================================================
ALTER TABLE proveedores
    ADD COLUMN IF NOT EXISTS razon_social_comercial VARCHAR(200),
    ADD COLUMN IF NOT EXISTS condicion_iva      VARCHAR(30)     NOT NULL DEFAULT 'RESPONSABLE_INSCRIPTO',
    ADD COLUMN IF NOT EXISTS domicilio          VARCHAR(300),
    ADD COLUMN IF NOT EXISTS localidad          VARCHAR(100),
    ADD COLUMN IF NOT EXISTS provincia          VARCHAR(100),
    ADD COLUMN IF NOT EXISTS telefono           VARCHAR(50),
    ADD COLUMN IF NOT EXISTS email              VARCHAR(150),
    ADD COLUMN IF NOT EXISTS contacto_nombre    VARCHAR(150),
    ADD COLUMN IF NOT EXISTS condicion_pago     VARCHAR(100),               -- ej: "30 días factura"
    ADD COLUMN IF NOT EXISTS dias_pago          INTEGER         DEFAULT 0,  -- días de crédito
    ADD COLUMN IF NOT EXISTS deuda_total        NUMERIC(14,2)   DEFAULT 0.00,
    ADD COLUMN IF NOT EXISTS creado_por         INTEGER         REFERENCES usuarios(id) ON DELETE SET NULL;

ALTER TABLE proveedores
    ADD CONSTRAINT IF NOT EXISTS ck_proveedor_iva
        CHECK (condicion_iva IN ('RESPONSABLE_INSCRIPTO','MONOTRIBUTISTA','EXENTO'));

COMMENT ON TABLE  proveedores               IS 'Proveedores completos. El stub de 1A fue ampliado en 1C.';
COMMENT ON COLUMN proveedores.deuda_total   IS 'Suma de facturas_proveedor pendientes. Actualizado por trigger.';
COMMENT ON COLUMN proveedores.dias_pago     IS 'Plazo de pago habitual en días. 0 = contado.';

-- ============================================================
-- 9. ORDEN DE COMPRA (cabecera)
-- Equivalente a purchase.order de Odoo
-- ============================================================
CREATE TABLE orden_compra (
    id                      SERIAL          PRIMARY KEY,
    empresa_id              INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    sucursal_id             INTEGER         NOT NULL REFERENCES sucursales(id)   ON DELETE RESTRICT,
    proveedor_id            INTEGER         NOT NULL REFERENCES proveedores(id)  ON DELETE RESTRICT,
    ubicacion_destino_id    INTEGER         NOT NULL REFERENCES ubicaciones(id)  ON DELETE RESTRICT,
    usuario_id              INTEGER         NOT NULL REFERENCES usuarios(id)     ON DELETE RESTRICT,

    numero                  VARCHAR(20)     NOT NULL,                            -- ej: C 0001-00001704
    referencia_proveedor    VARCHAR(100),                                        -- número de orden del proveedor

    estado                  VARCHAR(20)     NOT NULL DEFAULT 'BORRADOR',
    estado_recepcion        VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',

    subtotal                NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    iva_importe             NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    total                   NUMERIC(14,2)   NOT NULL DEFAULT 0.00,

    notas                   TEXT,
    fecha_entrega_esperada  DATE,
    creado_en               TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en          TIMESTAMP       NOT NULL DEFAULT NOW(),
    confirmado_en           TIMESTAMP,

    CONSTRAINT uq_oc_numero_empresa     UNIQUE  (empresa_id, numero),
    CONSTRAINT ck_oc_estado             CHECK   (estado          IN ('BORRADOR','CONFIRMADA','CANCELADA')),
    CONSTRAINT ck_oc_estado_recepcion   CHECK   (estado_recepcion IN ('PENDIENTE','RECIBIDO_PARCIAL',
                                                                       'RECIBIDO_TOTAL','CANCELADA'))
);

COMMENT ON TABLE  orden_compra                  IS 'Órdenes de compra a proveedores. Equivalente a purchase.order de Odoo.';
COMMENT ON COLUMN orden_compra.numero           IS 'Formato: C XXXX-XXXXXXXX. Generado por trigger al confirmar.';
COMMENT ON COLUMN orden_compra.estado_recepcion IS 'Se actualiza automáticamente al registrar recepciones parciales o totales.';

-- ============================================================
-- 10. ORDEN_COMPRA_LINEAS
-- ============================================================
CREATE TABLE orden_compra_lineas (
    id                  SERIAL          PRIMARY KEY,
    orden_compra_id     INTEGER         NOT NULL REFERENCES orden_compra(id) ON DELETE CASCADE,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)    ON DELETE RESTRICT,
    cantidad_pedida     NUMERIC(12,3)   NOT NULL,
    cantidad_recibida   NUMERIC(12,3)   NOT NULL DEFAULT 0.000,
    precio_unitario     NUMERIC(14,2)   NOT NULL,
    subtotal            NUMERIC(14,2)   NOT NULL,

    CONSTRAINT ck_ocl_cantidad  CHECK (cantidad_pedida > 0),
    CONSTRAINT ck_ocl_precio    CHECK (precio_unitario >= 0)
);

COMMENT ON TABLE orden_compra_lineas IS 'Detalle de artículos de la OC. cantidad_recibida se actualiza en cada recepción.';

-- ============================================================
-- 11. RECEPCION_MERCADERIA
-- Una OC puede tener múltiples recepciones (parciales)
-- ============================================================
CREATE TABLE recepcion_mercaderia (
    id                  SERIAL          PRIMARY KEY,
    orden_compra_id     INTEGER         NOT NULL REFERENCES orden_compra(id) ON DELETE RESTRICT,
    ubicacion_id        INTEGER         NOT NULL REFERENCES ubicaciones(id)  ON DELETE RESTRICT,
    usuario_id          INTEGER         NOT NULL REFERENCES usuarios(id)     ON DELETE RESTRICT,

    estado              VARCHAR(20)     NOT NULL DEFAULT 'BORRADOR',
    observaciones       TEXT,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),
    confirmado_en       TIMESTAMP,

    CONSTRAINT ck_recep_estado CHECK (estado IN ('BORRADOR','CONFIRMADA','CANCELADA'))
);

COMMENT ON TABLE  recepcion_mercaderia      IS 'Recepción física de mercadería. Al confirmar genera stock_moves automáticamente.';
COMMENT ON COLUMN recepcion_mercaderia.estado IS 'Al pasar a CONFIRMADA el trigger genera los stock_moves de ingreso.';

-- ============================================================
-- 12. RECEPCION_LINEAS
-- ============================================================
CREATE TABLE recepcion_lineas (
    id                  SERIAL          PRIMARY KEY,
    recepcion_id        INTEGER         NOT NULL REFERENCES recepcion_mercaderia(id) ON DELETE CASCADE,
    articulo_id         INTEGER         NOT NULL REFERENCES articulos(id)    ON DELETE RESTRICT,
    cantidad_esperada   NUMERIC(12,3)   NOT NULL,
    cantidad_recibida   NUMERIC(12,3)   NOT NULL DEFAULT 0.000,
    cantidad_daniada    NUMERIC(12,3)   NOT NULL DEFAULT 0.000,
    precio_unitario     NUMERIC(14,2),                                       -- puede actualizarse en recepción
    observacion         TEXT,

    CONSTRAINT ck_rl_esperada   CHECK (cantidad_esperada >= 0),
    CONSTRAINT ck_rl_recibida   CHECK (cantidad_recibida >= 0),
    CONSTRAINT ck_rl_daniada    CHECK (cantidad_daniada  >= 0)
);

COMMENT ON TABLE  recepcion_lineas                  IS 'Detalle de cada recepción. Registra diferencias y mercadería dañada.';
COMMENT ON COLUMN recepcion_lineas.cantidad_daniada IS 'Mercadería recibida pero en mal estado. Se descuenta del ingreso a stock.';

-- ============================================================
-- 13. FACTURAS_PROVEEDOR
-- ============================================================
CREATE TABLE facturas_proveedor (
    id                  SERIAL          PRIMARY KEY,
    empresa_id          INTEGER         NOT NULL REFERENCES empresas(id)     ON DELETE RESTRICT,
    proveedor_id        INTEGER         NOT NULL REFERENCES proveedores(id)  ON DELETE RESTRICT,
    orden_compra_id     INTEGER         REFERENCES orden_compra(id)          ON DELETE SET NULL,

    numero              VARCHAR(50)     NOT NULL,                            -- número de la factura del proveedor
    tipo_comprobante    VARCHAR(5)      NOT NULL DEFAULT 'A',
    subtotal            NUMERIC(14,2)   NOT NULL,
    iva_importe         NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    total               NUMERIC(14,2)   NOT NULL,

    estado_pago         VARCHAR(20)     NOT NULL DEFAULT 'PENDIENTE',
    monto_pagado        NUMERIC(14,2)   NOT NULL DEFAULT 0.00,
    saldo_pendiente     NUMERIC(14,2)   NOT NULL,                            -- calculado por trigger

    fecha_emision       DATE            NOT NULL,
    fecha_vencimiento   DATE            NOT NULL,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),
    actualizado_en      TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_fp_numero_proveedor   UNIQUE  (proveedor_id, numero),
    CONSTRAINT ck_fp_estado_pago        CHECK   (estado_pago IN ('PENDIENTE','PAGO_PARCIAL',
                                                                   'PAGADA','VENCIDA')),
    CONSTRAINT ck_fp_monto_pagado       CHECK   (monto_pagado >= 0),
    CONSTRAINT ck_fp_vencimiento        CHECK   (fecha_vencimiento >= fecha_emision)
);

COMMENT ON TABLE  facturas_proveedor            IS 'Facturas recibidas de proveedores. Base del control de cuentas a pagar.';
COMMENT ON COLUMN facturas_proveedor.saldo_pendiente IS 'total - monto_pagado. Actualizado por trigger al registrar pagos.';

-- ============================================================
-- 14. PAGOS_PROVEEDOR
-- Historial de pagos por factura
-- ============================================================
CREATE TABLE pagos_proveedor (
    id                  SERIAL          PRIMARY KEY,
    factura_proveedor_id INTEGER        NOT NULL REFERENCES facturas_proveedor(id) ON DELETE RESTRICT,
    usuario_id          INTEGER         NOT NULL REFERENCES usuarios(id)     ON DELETE RESTRICT,
    monto               NUMERIC(14,2)   NOT NULL,
    medio_pago          VARCHAR(30)     NOT NULL DEFAULT 'TRANSFERENCIA',
    referencia          VARCHAR(100),                                        -- número de transferencia, cheque, etc.
    notas               TEXT,
    fecha_pago          DATE            NOT NULL DEFAULT CURRENT_DATE,
    creado_en           TIMESTAMP       NOT NULL DEFAULT NOW(),

    CONSTRAINT ck_pago_monto        CHECK (monto > 0),
    CONSTRAINT ck_pago_medio        CHECK (medio_pago IN ('EFECTIVO','TRANSFERENCIA',
                                                           'CHEQUE','TARJETA','OTRO'))
);

COMMENT ON TABLE pagos_proveedor IS 'Registro de pagos realizados a proveedores. Cada pago actualiza factura_proveedor.';

-- ============================================================
-- 15. ÍNDICES
-- ============================================================

-- Clientes
CREATE INDEX idx_clientes_empresa       ON clientes(empresa_id);
CREATE INDEX idx_clientes_activo        ON clientes(empresa_id, activo);
CREATE INDEX idx_clientes_cuit          ON clientes(cuit_dni)     WHERE cuit_dni IS NOT NULL;
CREATE INDEX idx_clientes_nombre_trgm   ON clientes USING gin(razon_social gin_trgm_ops);

-- Ventas
CREATE INDEX idx_ventas_empresa         ON ventas(empresa_id);
CREATE INDEX idx_ventas_cliente         ON ventas(cliente_id);
CREATE INDEX idx_ventas_usuario         ON ventas(usuario_id);
CREATE INDEX idx_ventas_estado          ON ventas(empresa_id, estado);
CREATE INDEX idx_ventas_fecha           ON ventas(creado_en DESC);
CREATE INDEX idx_ventas_estado_factura  ON ventas(estado_factura) WHERE estado_factura IN ('PENDIENTE','ERROR_ARCA','REINTENTANDO');

-- Venta lineas
CREATE INDEX idx_venta_lineas_venta     ON venta_lineas(venta_id);
CREATE INDEX idx_venta_lineas_articulo  ON venta_lineas(articulo_id);

-- Delivery
CREATE INDEX idx_delivery_venta         ON delivery(venta_id);
CREATE INDEX idx_delivery_estado        ON delivery(estado) WHERE estado NOT IN ('ENTREGADO','CANCELADO');

-- Facturas
CREATE INDEX idx_facturas_venta         ON facturas(venta_id);
CREATE INDEX idx_facturas_estado_arca   ON facturas(estado_arca) WHERE estado_arca IN ('PENDIENTE','ERROR','REINTENTANDO');

-- Orden de compra
CREATE INDEX idx_oc_empresa             ON orden_compra(empresa_id);
CREATE INDEX idx_oc_proveedor           ON orden_compra(proveedor_id);
CREATE INDEX idx_oc_estado              ON orden_compra(empresa_id, estado);
CREATE INDEX idx_oc_lineas_oc           ON orden_compra_lineas(orden_compra_id);
CREATE INDEX idx_oc_lineas_articulo     ON orden_compra_lineas(articulo_id);

-- Recepción
CREATE INDEX idx_recep_oc               ON recepcion_mercaderia(orden_compra_id);
CREATE INDEX idx_recep_estado           ON recepcion_mercaderia(estado) WHERE estado = 'BORRADOR';
CREATE INDEX idx_recep_lineas           ON recepcion_lineas(recepcion_id);

-- Facturas proveedor
CREATE INDEX idx_fp_proveedor           ON facturas_proveedor(proveedor_id);
CREATE INDEX idx_fp_estado_pago         ON facturas_proveedor(estado_pago) WHERE estado_pago IN ('PENDIENTE','PAGO_PARCIAL','VENCIDA');
CREATE INDEX idx_fp_vencimiento         ON facturas_proveedor(fecha_vencimiento);
CREATE INDEX idx_pagos_factura          ON pagos_proveedor(factura_proveedor_id);

-- ============================================================
-- 16. TRIGGERS
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- 16a. Timestamps automáticos (reutiliza fn de 1A)
-- ─────────────────────────────────────────────────────────────
CREATE TRIGGER trg_clientes_ts
    BEFORE UPDATE ON clientes
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_listas_precios_ts
    BEFORE UPDATE ON listas_precios
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_ventas_ts
    BEFORE UPDATE ON ventas
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_delivery_ts
    BEFORE UPDATE ON delivery
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_facturas_ts
    BEFORE UPDATE ON facturas
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_oc_ts
    BEFORE UPDATE ON orden_compra
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_recepcion_ts
    BEFORE UPDATE ON recepcion_mercaderia
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

CREATE TRIGGER trg_fp_ts
    BEFORE UPDATE ON facturas_proveedor
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_actualizar_timestamp();

-- ─────────────────────────────────────────────────────────────
-- 16b. Confirmar VENTA → genera stock_moves
-- Solo para artículos que no son servicio
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_venta_confirmar_stock()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_linea             RECORD;
    v_ubicacion_stock   INTEGER;
    v_ubicacion_cliente INTEGER;
BEGIN
    -- Solo actuar cuando pasa de cualquier estado a CONFIRMADA
    IF NEW.estado = 'CONFIRMADA' AND OLD.estado <> 'CONFIRMADA' THEN

        -- Ubicación stock de la sucursal (tipo ALMACEN)
        SELECT id INTO v_ubicacion_stock
          FROM ferr.ubicaciones
         WHERE sucursal_id = NEW.sucursal_id
           AND tipo = 'ALMACEN'
           AND activa = TRUE
         LIMIT 1;

        -- Ubicación virtual clientes
        SELECT id INTO v_ubicacion_cliente
          FROM ferr.ubicaciones
         WHERE tipo = 'VIRTUAL_SALIDA'
           AND empresa_id = NEW.empresa_id
         LIMIT 1;

        IF v_ubicacion_stock IS NULL THEN
            RAISE EXCEPTION 'No existe ubicación ALMACEN para la sucursal %', NEW.sucursal_id;
        END IF;

        -- Generar un stock_move por cada línea (excepto servicios)
        FOR v_linea IN
            SELECT vl.articulo_id, vl.cantidad
              FROM ferr.venta_lineas vl
              JOIN ferr.articulos a ON a.id = vl.articulo_id
             WHERE vl.venta_id = NEW.id
               AND a.es_servicio = FALSE
        LOOP
            INSERT INTO ferr.stock_move (
                empresa_id, articulo_id,
                ubicacion_origen_id, ubicacion_destino_id,
                cantidad, origen_tipo, origen_id,
                estado, usuario_id, fecha_movimiento
            ) VALUES (
                NEW.empresa_id, v_linea.articulo_id,
                v_ubicacion_stock, v_ubicacion_cliente,
                v_linea.cantidad, 'VENTA', NEW.id,
                'CONFIRMADO', NEW.usuario_id, NOW()
            );
        END LOOP;

        -- Registrar fecha de confirmación
        NEW.confirmado_en = NOW();
    END IF;

    -- Cancelar venta: revertir stock_moves
    IF NEW.estado = 'CANCELADA' AND OLD.estado = 'CONFIRMADA' THEN
        UPDATE ferr.stock_move
           SET estado = 'CANCELADO'
         WHERE origen_tipo = 'VENTA'
           AND origen_id   = NEW.id
           AND estado      = 'CONFIRMADO';

        NEW.cancelado_en = NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_venta_stock
    BEFORE UPDATE ON ventas
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_venta_confirmar_stock();

-- ─────────────────────────────────────────────────────────────
-- 16c. Confirmar RECEPCIÓN → genera stock_moves de ingreso
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_recepcion_confirmar_stock()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_linea             RECORD;
    v_ubicacion_virtual INTEGER;
BEGIN
    IF NEW.estado = 'CONFIRMADA' AND OLD.estado <> 'CONFIRMADA' THEN

        -- Ubicación virtual proveedor
        SELECT id INTO v_ubicacion_virtual
          FROM ferr.ubicaciones
         WHERE tipo = 'VIRTUAL_ENTRADA'
           AND empresa_id = (
               SELECT empresa_id FROM ferr.orden_compra
                WHERE id = NEW.orden_compra_id
           )
         LIMIT 1;

        -- Generar stock_move por cada línea recibida (descontando dañados)
        FOR v_linea IN
            SELECT articulo_id,
                   (cantidad_recibida - cantidad_daniada) AS cantidad_neta,
                   precio_unitario
              FROM ferr.recepcion_lineas
             WHERE recepcion_id = NEW.id
               AND (cantidad_recibida - cantidad_daniada) > 0
        LOOP
            INSERT INTO ferr.stock_move (
                empresa_id, articulo_id,
                ubicacion_origen_id, ubicacion_destino_id,
                cantidad, origen_tipo, origen_id,
                estado, usuario_id, fecha_movimiento
            ) SELECT
                oc.empresa_id, v_linea.articulo_id,
                v_ubicacion_virtual, NEW.ubicacion_id,
                v_linea.cantidad_neta, 'COMPRA', NEW.id,
                'CONFIRMADO', NEW.usuario_id, NOW()
              FROM ferr.orden_compra oc
             WHERE oc.id = NEW.orden_compra_id;

            -- Actualizar precio_costo del artículo si hay precio en la recepción
            IF v_linea.precio_unitario IS NOT NULL THEN
                UPDATE ferr.articulos
                   SET precio_costo   = v_linea.precio_unitario,
                       actualizado_en = NOW()
                 WHERE id = v_linea.articulo_id;
            END IF;
        END LOOP;

        -- Actualizar cantidad_recibida en orden_compra_lineas
        UPDATE ferr.orden_compra_lineas ocl
           SET cantidad_recibida = cantidad_recibida + rl.cantidad_recibida
          FROM ferr.recepcion_lineas rl
         WHERE rl.recepcion_id    = NEW.id
           AND ocl.articulo_id    = rl.articulo_id
           AND ocl.orden_compra_id = NEW.orden_compra_id;

        NEW.confirmado_en = NOW();
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_recepcion_stock
    BEFORE UPDATE ON recepcion_mercaderia
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_recepcion_confirmar_stock();

-- ─────────────────────────────────────────────────────────────
-- 16d. Pago proveedor → actualiza saldo y estado factura
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION ferr.fn_pago_actualiza_factura()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_total         NUMERIC(14,2);
    v_pagado        NUMERIC(14,2);
    v_nuevo_estado  VARCHAR(20);
BEGIN
    -- Sumar todos los pagos de esta factura
    SELECT fp.total,
           COALESCE(SUM(p.monto), 0)
      INTO v_total, v_pagado
      FROM ferr.facturas_proveedor fp
      LEFT JOIN ferr.pagos_proveedor p ON p.factura_proveedor_id = fp.id
     WHERE fp.id = NEW.factura_proveedor_id
     GROUP BY fp.total;

    -- Determinar nuevo estado
    IF v_pagado >= v_total THEN
        v_nuevo_estado := 'PAGADA';
    ELSIF v_pagado > 0 THEN
        v_nuevo_estado := 'PAGO_PARCIAL';
    ELSE
        v_nuevo_estado := 'PENDIENTE';
    END IF;

    -- Actualizar factura proveedor
    UPDATE ferr.facturas_proveedor
       SET monto_pagado    = v_pagado,
           saldo_pendiente = GREATEST(v_total - v_pagado, 0),
           estado_pago     = v_nuevo_estado,
           actualizado_en  = NOW()
     WHERE id = NEW.factura_proveedor_id;

    -- Recalcular deuda_total del proveedor
    UPDATE ferr.proveedores p
       SET deuda_total = (
           SELECT COALESCE(SUM(saldo_pendiente), 0)
             FROM ferr.facturas_proveedor fp
            WHERE fp.proveedor_id = p.id
              AND fp.estado_pago <> 'PAGADA'
       ),
       actualizado_en = NOW()
     WHERE id = (
         SELECT proveedor_id FROM ferr.facturas_proveedor
          WHERE id = NEW.factura_proveedor_id
     );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pago_actualiza_factura
    AFTER INSERT ON pagos_proveedor
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_pago_actualiza_factura();

-- ─────────────────────────────────────────────────────────────
-- 16e. Generación automática de número de venta
-- ─────────────────────────────────────────────────────────────
CREATE SEQUENCE IF NOT EXISTS ferr.seq_ventas_numero START 1;

CREATE OR REPLACE FUNCTION ferr.fn_generar_numero_venta()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.numero IS NULL OR NEW.numero = '' THEN
        NEW.numero := 'V 0001-' || LPAD(nextval('ferr.seq_ventas_numero')::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_numero_venta
    BEFORE INSERT ON ventas
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_generar_numero_venta();

-- ─────────────────────────────────────────────────────────────
-- 16f. Generación automática de número de OC
-- ─────────────────────────────────────────────────────────────
CREATE SEQUENCE IF NOT EXISTS ferr.seq_oc_numero START 1;

CREATE OR REPLACE FUNCTION ferr.fn_generar_numero_oc()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.numero IS NULL OR NEW.numero = '' THEN
        NEW.numero := 'C 0001-' || LPAD(nextval('ferr.seq_oc_numero')::TEXT, 8, '0');
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_numero_oc
    BEFORE INSERT ON orden_compra
    FOR EACH ROW EXECUTE FUNCTION ferr.fn_generar_numero_oc();

-- ============================================================
-- 17. VISTAS ÚTILES
-- ============================================================

-- Ventas pendientes de facturar (para dashboard ARCA)
CREATE OR REPLACE VIEW ferr.v_facturas_pendientes_arca AS
SELECT
    v.id            AS venta_id,
    v.numero        AS venta_numero,
    v.empresa_id,
    v.total,
    v.creado_en,
    c.razon_social  AS cliente,
    c.condicion_iva,
    f.id            AS factura_id,
    f.estado_arca,
    f.intentos_arca,
    f.ultimo_error_arca
FROM ferr.ventas v
JOIN ferr.clientes  c ON c.id = v.cliente_id
LEFT JOIN ferr.facturas f ON f.venta_id = v.id
WHERE v.estado = 'CONFIRMADA'
  AND (f.id IS NULL OR f.estado_arca IN ('PENDIENTE','ERROR','REINTENTANDO'));

COMMENT ON VIEW ferr.v_facturas_pendientes_arca IS 'Ventas confirmadas sin factura ARCA válida. Usado en el dashboard de contingencia offline.';

-- Deudas con proveedores ordenadas por vencimiento
CREATE OR REPLACE VIEW ferr.v_deudas_proveedores AS
SELECT
    p.id            AS proveedor_id,
    p.razon_social,
    fp.id           AS factura_id,
    fp.numero,
    fp.total,
    fp.monto_pagado,
    fp.saldo_pendiente,
    fp.estado_pago,
    fp.fecha_vencimiento,
    fp.fecha_vencimiento - CURRENT_DATE AS dias_para_vencer,
    CASE
        WHEN fp.fecha_vencimiento < CURRENT_DATE THEN 'VENCIDA'
        WHEN fp.fecha_vencimiento - CURRENT_DATE <= 7 THEN 'VENCE_PRONTO'
        ELSE 'AL_DIA'
    END AS alerta
FROM ferr.proveedores p
JOIN ferr.facturas_proveedor fp ON fp.proveedor_id = p.id
WHERE fp.estado_pago <> 'PAGADA'
ORDER BY fp.fecha_vencimiento ASC;

COMMENT ON VIEW ferr.v_deudas_proveedores IS 'Facturas de proveedores pendientes de pago, ordenadas por vencimiento más próximo.';

-- Resumen de ventas del día por sucursal
CREATE OR REPLACE VIEW ferr.v_ventas_hoy AS
SELECT
    s.nombre            AS sucursal,
    COUNT(v.id)         AS cantidad_ventas,
    SUM(v.total)        AS total_vendido,
    AVG(v.total)        AS ticket_promedio,
    u.nombre            AS vendedor
FROM ferr.ventas v
JOIN ferr.sucursales    s ON s.id = v.sucursal_id
JOIN ferr.usuarios      u ON u.id = v.usuario_id
WHERE v.estado = 'CONFIRMADA'
  AND DATE(v.creado_en) = CURRENT_DATE
GROUP BY s.nombre, u.nombre
ORDER BY total_vendido DESC;

COMMENT ON VIEW ferr.v_ventas_hoy IS 'Resumen de ventas del día actual por sucursal y vendedor. Para el dashboard principal.';

-- ============================================================
-- 18. DATOS INICIALES
-- ============================================================

-- Listas de precios base para la empresa demo
INSERT INTO listas_precios (empresa_id, nombre, tipo, cuotas, recargo_pct) VALUES
    (1, 'Contado Efectivo',      'CONTADO',      1,  0.00),
    (1, 'Tarjetas Débito',       'TARJETA',       1,  0.00),
    (1, 'Tarjetas Crédito 1c',   'TARJETA',       1,  8.00),
    (1, 'Tarjetas Crédito 3c',   'CUOTAS',        3, 15.00),
    (1, 'Tarjetas Crédito 6c',   'CUOTAS',        6, 28.00),
    (1, 'Tarjetas Crédito 12c',  'CUOTAS',       12, 52.00),
    (1, 'Precio de Lista',       'LISTA',         1,  0.00),
    (1, 'Precio Profesional',    'PROFESIONAL',   1,  0.00);

-- Cliente genérico "Consumidor Final" (para ventas sin datos del cliente)
INSERT INTO clientes (empresa_id, razon_social, tipo_documento, condicion_iva, creado_por)
VALUES (1, 'Consumidor Final', 'DNI', 'CONSUMIDOR_FINAL', 1);

-- ============================================================
-- FIN ETAPA 1C — BASE DE DATOS COMPLETA
-- Próxima etapa: 1D — Alembic migraciones + tests de BD
-- ============================================================
