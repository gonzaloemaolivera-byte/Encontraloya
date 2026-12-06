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

# La demostración de moderación usa exclusivamente datos locales inventados.
require('id="shopsManagement"' in admin, "falta el contenedor de moderación en preview")
require('Almacén La Esquina (DEMO)' in admin and 'Jardín Norte (DEMO)' in admin,
        "faltan los comercios ficticios de demostración")
for state in ("pendiente", "activo", "rechazado", "pausado", "suspendido"):
    require(f'estado_publicacion:"{state}"' in admin, f"falta el estado demo {state}")
require('if(PREVIEW_MODE){\n  adminBusinesses=[' in admin,
        "preview no carga el conjunto local de demostración")
require('Demostración de solo lectura: no se permiten cambios.' in admin,
        "falta el bloqueo de acciones en preview")
require('el.disabled=true' in admin,
        "los controles de moderación no se deshabilitan en preview")
require('client.rpc("listar_comercios_administracion")' in admin,
        "la carga de producción no usa la RPC administrativa")
require('client.rpc(PREVIEW_MODE?' not in admin,
        "permanece una bifurcación innecesaria de RPC por modo preview")

print("OK: contratos de interfaz, demo aislada y bloqueo de acciones")
