"""
conftest.py — Configuración global de pytest
Ferretería ERP

Corre automáticamente antes de cualquier test.
"""
import pytest


def pytest_configure(config):
    """Mostrar header al inicio de la sesión de tests."""
    print("\n")
    print("━" * 50)
    print("  Ferretería ERP — Tests de Integridad BD")
    print("━" * 50)


def pytest_terminal_summary(terminalreporter, exitstatus, config):
    """Resumen final con mensaje claro."""
    passed  = len(terminalreporter.stats.get("passed",  []))
    failed  = len(terminalreporter.stats.get("failed",  []))
    errors  = len(terminalreporter.stats.get("error",   []))

    print("\n" + "━" * 50)
    if failed == 0 and errors == 0:
        print(f"  ✅ BD VERIFICADA — {passed} tests pasaron")
        print("  Lista para Etapa 2 (Backend FastAPI)")
    else:
        print(f"  ❌ {failed} tests fallaron — revisar antes de continuar")
    print("━" * 50)
