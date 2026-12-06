from pathlib import Path

merchant = Path("panel-comercio.html").read_text()
admin = Path("panel-administracion.html").read_text()

def require(condition, message):
    if not condition:
        raise SystemExit(f"ERROR: {message}")

require("estado_publicacion" in merchant, "el panel de comercio no consulta estado_publicacion")
require("comercios = comercios.map(item => ({ ...item, ...(details.find(detail => detail.id === item.id) || {}) }))" in merchant,
        "el estado consultado no se incorpora al comercio seleccionado")
for state in ("pendiente", "rechazado", "pausado", "suspendido"):
    require(f"{state}:" in merchant, f"falta el mensaje del estado {state}")
require('id="publicationApprovalNotice"' in merchant, "falta la región accesible de aviso al titular")
require('aria-live="polite"' in merchant, "el aviso al titular no anuncia cambios accesiblemente")
require('approvalNotice.classList.toggle("hidden", !publicationMessage)' in merchant,
        "el aviso no se oculta cuando el comercio está activo")

for label in ("Pendientes de revisión", "Rechazados", "Pausados", "Suspendidos"):
    require(label in admin, f"falta el filtro administrativo: {label}")
require('client.rpc("administrar_estado_comercio"' in admin,
        "el panel administrativo no utiliza la RPC de moderación")
require("update public.comercios" not in admin.lower(),
        "el panel contiene una actualización SQL directa inesperada")
print("OK: contratos de interfaz para aprobación y moderación")
