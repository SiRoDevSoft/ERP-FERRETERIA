"""
FERRETERÍA ERP — Etapa 1D
Tests de integridad de base de datos.

Verifican que:
- Las tablas existen y tienen las columnas correctas
- Los constraints funcionan (no se pueden violar)
- Los triggers actúan correctamente
- Las vistas devuelven datos coherentes

Ejecutar con:
    cd backend
    source .venv/Scripts/activate
    pytest tests/test_bd_integridad.py -v
"""
import pytest
import psycopg2
import os
from psycopg2.extras import RealDictCursor


# ── Conexión a la BD de test ──────────────────────────────────
@pytest.fixture(scope="session")
def db():
    """
    Conexión única para toda la sesión de tests.
    Usa la BD de desarrollo (ferreteriaerp).
    """
    conn = psycopg2.connect(
        host="localhost",
        port=5432,
        dbname="ferreteriaerp",
        user="ferreteria",
        password="ferreteria_dev_2026",
        cursor_factory=RealDictCursor,
        options="-c search_path=ferr,public"
    )
    conn.autocommit = False
    yield conn
    conn.close()


@pytest.fixture(autouse=True)
def rollback_cada_test(db):
    """
    Cada test corre en una transacción que se revierte al final.
    Así los tests no se ensucian entre sí.
    """
    yield
    db.rollback()


# ============================================================
# GRUPO 1: Verificar que las tablas existen
# ============================================================
class TestTabласExisten:

    TABLAS_ESPERADAS = [
        "empresas", "sucursales", "usuarios",
        "sectores", "categorias", "familias", "marcas",
        "articulos", "articulo_proveedores", "proveedores",
        "ubicaciones", "stock_quant", "stock_move",
        "clientes", "listas_precios",
        "ventas", "venta_lineas", "delivery", "delivery_lineas",
        "facturas",
        "orden_compra", "orden_compra_lineas",
        "recepcion_mercaderia", "recepcion_lineas",
        "facturas_proveedor", "pagos_proveedor",
    ]

    def test_todas_las_tablas_existen(self, db):
        cur = db.cursor()
        cur.execute("""
            SELECT table_name FROM information_schema.tables
            WHERE table_schema = 'ferr' AND table_type = 'BASE TABLE'
            ORDER BY table_name
        """)
        tablas_en_bd = {row["table_name"] for row in cur.fetchall()}

        for tabla in self.TABLAS_ESPERADAS:
            assert tabla in tablas_en_bd, f"❌ Tabla faltante: {tabla}"

    def test_vistas_existen(self, db):
        cur = db.cursor()
        cur.execute("""
            SELECT table_name FROM information_schema.views
            WHERE table_schema = 'ferr'
        """)
        vistas = {row["table_name"] for row in cur.fetchall()}
        for vista in ["v_stock_disponible", "v_stock_moves_auditoria",
                      "v_facturas_pendientes_arca", "v_deudas_proveedores",
                      "v_ventas_hoy"]:
            assert vista in vistas, f"❌ Vista faltante: {vista}"


# ============================================================
# GRUPO 2: Datos seed correctos
# ============================================================
class TestDatosSeed:

    def test_empresa_demo_existe(self, db):
        cur = db.cursor()
        cur.execute("SELECT id, nombre FROM empresas WHERE id = 1")
        empresa = cur.fetchone()
        assert empresa is not None, "❌ Empresa demo no existe"
        assert empresa["nombre"] == "Mi Ferretería"

    def test_sucursal_existe(self, db):
        cur = db.cursor()
        cur.execute("SELECT id FROM sucursales WHERE empresa_id = 1")
        assert cur.fetchone() is not None, "❌ Sucursal no existe"

    def test_usuario_admin_existe(self, db):
        cur = db.cursor()
        cur.execute("SELECT rol FROM usuarios WHERE empresa_id = 1 AND rol = 'ADMIN'")
        assert cur.fetchone() is not None, "❌ Usuario admin no existe"

    def test_ubicaciones_virtuales_existen(self, db):
        cur = db.cursor()
        cur.execute("SELECT tipo FROM ubicaciones WHERE tipo = 'VIRTUAL'")
        tipos = {row["tipo"] for row in cur.fetchall()}
        assert len(tipos) >= 1, "❌ No hay ubicaciones VIRTUAL"

    def test_listas_precios_seed(self, db):
        cur = db.cursor()
        cur.execute("SELECT COUNT(*) AS total FROM listas_precios WHERE empresa_id = 1")
        total = cur.fetchone()["total"]
        assert total >= 8, f"❌ Esperaba al menos 8 listas de precio, hay {total}"

    def test_cliente_consumidor_final(self, db):
        cur = db.cursor()
        cur.execute("SELECT id FROM clientes WHERE razon_social = 'Consumidor Final'")
        assert cur.fetchone() is not None, "❌ Cliente 'Consumidor Final' no existe"


# ============================================================
# GRUPO 3: Constraints funcionan
# ============================================================
class TestConstraints:

    def test_no_duplicar_codigo_articulo(self, db):
        """No puede haber dos artículos con el mismo código en la misma empresa."""
        cur = db.cursor()
        cur.execute("""
            INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                   precio_costo, precio_venta_base)
            VALUES (1, 'TEST-001', 'Artículo Test 1', 'UNIDAD', 100, 150)
        """)
        with pytest.raises(psycopg2.errors.UniqueViolation):
            cur.execute("""
                INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                       precio_costo, precio_venta_base)
                VALUES (1, 'TEST-001', 'Artículo Test Duplicado', 'UNIDAD', 100, 150)
            """)

    def test_precio_costo_no_negativo(self, db):
        """El precio de costo no puede ser negativo."""
        cur = db.cursor()
        with pytest.raises(psycopg2.errors.CheckViolation):
            cur.execute("""
                INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                       precio_costo, precio_venta_base)
                VALUES (1, 'TEST-NEG', 'Artículo Precio Negativo', 'UNIDAD', -10, 150)
            """)

    def test_rol_usuario_invalido(self, db):
        """No se puede crear un usuario con un rol no permitido."""
        cur = db.cursor()
        with pytest.raises(psycopg2.errors.CheckViolation):
            cur.execute("""
                INSERT INTO usuarios (empresa_id, nombre, email, password_hash, rol)
                VALUES (1, 'Test User', 'test@test.com', 'hash', 'SUPERHEROE')
            """)

    def test_venta_estado_invalido(self, db):
        """No se puede crear una venta con un estado no permitido."""
        cur = db.cursor()
        # Primero necesitamos un cliente
        cur.execute("SELECT id FROM clientes WHERE empresa_id = 1 LIMIT 1")
        cliente_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM sucursales WHERE empresa_id = 1 LIMIT 1")
        sucursal_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM usuarios WHERE empresa_id = 1 LIMIT 1")
        usuario_id = cur.fetchone()["id"]

        with pytest.raises(psycopg2.errors.CheckViolation):
            cur.execute("""
                INSERT INTO ventas (empresa_id, sucursal_id, cliente_id, usuario_id,
                                    estado, subtotal, total)
                VALUES (%s, %s, %s, %s, 'ESTADO_INVALIDO', 0, 0)
            """, (1, sucursal_id, cliente_id, usuario_id))

    def test_factura_una_por_venta(self, db):
        """No puede haber dos facturas para la misma venta."""
        cur = db.cursor()
        cur.execute("SELECT id FROM clientes WHERE empresa_id = 1 LIMIT 1")
        cliente_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM sucursales WHERE empresa_id = 1 LIMIT 1")
        sucursal_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM usuarios WHERE empresa_id = 1 LIMIT 1")
        usuario_id = cur.fetchone()["id"]

        # Crear una venta
        cur.execute("""
            INSERT INTO ventas (empresa_id, sucursal_id, cliente_id, usuario_id,
                                estado, subtotal, total)
            VALUES (%s, %s, %s, %s, 'BORRADOR', 1000, 1210)
            RETURNING id
        """, (1, sucursal_id, cliente_id, usuario_id))
        venta_id = cur.fetchone()["id"]

        # Primera factura — debe funcionar
        cur.execute("""
            INSERT INTO facturas (empresa_id, venta_id, tipo_comprobante,
                                  punto_venta, subtotal, total)
            VALUES (1, %s, 'B', 1, 1000, 1210)
        """, (venta_id,))

        # Segunda factura para la misma venta — debe fallar
        with pytest.raises(psycopg2.errors.UniqueViolation):
            cur.execute("""
                INSERT INTO facturas (empresa_id, venta_id, tipo_comprobante,
                                      punto_venta, subtotal, total)
                VALUES (1, %s, 'B', 1, 1000, 1210)
            """, (venta_id,))


# ============================================================
# GRUPO 4: Triggers funcionan
# ============================================================
class TestTriggers:

    def test_margen_calculado_automaticamente(self, db):
        """margen_pct se calcula solo al insertar un artículo."""
        cur = db.cursor()
        cur.execute("""
            INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                   precio_costo, precio_venta_base)
            VALUES (1, 'TEST-MARGEN', 'Artículo Margen', 'UNIDAD', 100.00, 150.00)
            RETURNING margen_pct
        """)
        margen = cur.fetchone()["margen_pct"]
        assert margen == 50.00, f"❌ Margen esperado 50.00%, obtenido {margen}%"

    def test_margen_cero_si_costo_cero(self, db):
        """Si precio_costo es 0, margen_pct debe ser 0 (no división por cero)."""
        cur = db.cursor()
        cur.execute("""
            INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                   precio_costo, precio_venta_base)
            VALUES (1, 'TEST-CERO', 'Artículo Costo Cero', 'UNIDAD', 0.00, 150.00)
            RETURNING margen_pct
        """)
        margen = cur.fetchone()["margen_pct"]
        assert margen == 0.00, f"❌ Margen con costo=0 debería ser 0, obtenido {margen}"

    def test_timestamp_actualizado_en(self, db):
        """actualizado_en cambia automáticamente al hacer UPDATE."""
        cur = db.cursor()
        cur.execute("""
            INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                   precio_costo, precio_venta_base)
            VALUES (1, 'TEST-TS', 'Artículo Timestamp', 'UNIDAD', 100, 150)
            RETURNING id, actualizado_en
        """)
        fila = cur.fetchone()
        ts_original = fila["actualizado_en"]

        # Pequeña pausa para que el timestamp cambie
        import time; time.sleep(1.1)

        cur.execute("""
            UPDATE articulos SET nombre = 'Artículo Timestamp Modificado'
            WHERE id = %s
            RETURNING actualizado_en
        """, (fila["id"],))
        ts_nuevo = cur.fetchone()["actualizado_en"]

        assert ts_nuevo > ts_original, "❌ actualizado_en no cambió al hacer UPDATE"

    def test_numero_venta_generado_automaticamente(self, db):
        """El número de venta se genera automáticamente al insertar."""
        cur = db.cursor()
        cur.execute("SELECT id FROM clientes WHERE empresa_id = 1 LIMIT 1")
        cliente_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM sucursales WHERE empresa_id = 1 LIMIT 1")
        sucursal_id = cur.fetchone()["id"]
        cur.execute("SELECT id FROM usuarios WHERE empresa_id = 1 LIMIT 1")
        usuario_id = cur.fetchone()["id"]

        cur.execute("""
            INSERT INTO ventas (empresa_id, sucursal_id, cliente_id, usuario_id,
                                subtotal, total)
            VALUES (%s, %s, %s, %s, 1000, 1210)
            RETURNING numero
        """, (1, sucursal_id, cliente_id, usuario_id))

        numero = cur.fetchone()["numero"]
        assert numero is not None, "❌ Número de venta no fue generado"
        assert numero.startswith("V "), f"❌ Formato incorrecto: {numero}"

    def test_un_solo_proveedor_principal(self, db):
        """Al marcar un segundo proveedor como principal, el primero se desmarca."""
        cur = db.cursor()

        # Crear artículo
        cur.execute("""
            INSERT INTO articulos (empresa_id, codigo_interno, nombre, unidad_medida,
                                   precio_costo, precio_venta_base)
            VALUES (1, 'TEST-PROV', 'Artículo Proveedor', 'UNIDAD', 100, 150)
            RETURNING id
        """)
        art_id = cur.fetchone()["id"]

        # Crear dos proveedores de prueba
        cur.execute("""
            INSERT INTO proveedores (empresa_id, razon_social)
            VALUES (1, 'Proveedor Test A'), (1, 'Proveedor Test B')
            RETURNING id
        """)
        prov_ids = [r["id"] for r in cur.fetchall()]

        # Asignar proveedor A como principal
        cur.execute("""
            INSERT INTO articulo_proveedores (articulo_id, proveedor_id, precio_costo, es_principal)
            VALUES (%s, %s, 100, TRUE)
        """, (art_id, prov_ids[0]))

        # Asignar proveedor B como principal — debe desmarcar A
        cur.execute("""
            INSERT INTO articulo_proveedores (articulo_id, proveedor_id, precio_costo, es_principal)
            VALUES (%s, %s, 95, TRUE)
        """, (art_id, prov_ids[1]))

        # Verificar que A ya no es principal
        cur.execute("""
            SELECT es_principal FROM articulo_proveedores
            WHERE articulo_id = %s AND proveedor_id = %s
        """, (art_id, prov_ids[0]))
        assert cur.fetchone()["es_principal"] == False, \
            "❌ El proveedor anterior debería haber sido desmarcado como principal"


# ============================================================
# GRUPO 5: Vistas coherentes
# ============================================================
class TestVistas:

    def test_vista_stock_disponible_accesible(self, db):
        """La vista v_stock_disponible es consultable sin errores."""
        cur = db.cursor()
        cur.execute("SELECT * FROM v_stock_disponible LIMIT 1")
        # Solo verificamos que no tira error
        assert True

    def test_vista_ventas_hoy_accesible(self, db):
        """La vista v_ventas_hoy es consultable sin errores."""
        cur = db.cursor()
        cur.execute("SELECT * FROM v_ventas_hoy LIMIT 1")
        assert True

    def test_vista_deudas_proveedores_accesible(self, db):
        """La vista v_deudas_proveedores es consultable sin errores."""
        cur = db.cursor()
        cur.execute("SELECT * FROM v_deudas_proveedores LIMIT 1")
        assert True

    def test_vista_facturas_arca_accesible(self, db):
        """La vista v_facturas_pendientes_arca es consultable sin errores."""
        cur = db.cursor()
        cur.execute("SELECT * FROM v_facturas_pendientes_arca LIMIT 1")
        assert True
