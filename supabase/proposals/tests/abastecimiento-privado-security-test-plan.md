# Plan de pruebas de seguridad — abastecimiento privado

Estado: pruebas SQL ejecutadas en staging gratuito `resenas-testing` (proyecto `mqmiugdofxibkxrhbtdg`) el 16/12/2026. Los 15 casos de aceptación fueron cubiertos mediante consultas y sesiones/roles simulados; los registros temporales se revirtieron o limpiaron. No se ejecutó contra producción. La interfaz del panel todavía requiere prueba funcional en una vista previa conectada a staging.

## Precondiciones
- Entorno Supabase de staging independiente de producción.
- Migración de private.abastecimiento_productos y las dos RPC aplicadas únicamente en staging.
- Tres sesiones JWT de prueba: visitante sin sesión, usuario autenticado no administrador y cuenta administrativa autorizada.
- Productos de prueba de tipo producto, servicio e inmueble, más un comercio proveedor de prueba.
- No usar productos, comercios, usuarios, pedidos ni pagos reales.

## Matriz de aceptación
| Caso | Perfil | Acción | Resultado esperado |
|---|---|---|---|
| S-01 | anon | SELECT directo a private.abastecimiento_productos | Denegado por permisos/esquema |
| S-02 | anon | RPC admin_listar_abastecimiento_producto | Denegada |
| S-03 | anon | RPC admin_guardar_abastecimiento_producto | Denegada |
| S-04 | authenticated no admin | SELECT directo a tabla privada | Denegado |
| S-05 | authenticated no admin | RPC de listado | Error 42501 |
| S-06 | authenticated no admin | RPC de guardado | Error 42501 y sin fila creada |
| S-07 | admin | Listar sin filtro | Devuelve solo abastecimientos asociados a productos físicos |
| S-08 | admin | Guardar producto físico con datos válidos | Éxito; costo y condiciones quedan privados |
| S-09 | admin | Consultar ese producto | Devuelve costo/condiciones a administración |
| S-10 | admin | Intentar guardar servicio o inmueble | Rechazo 22023; sin fila creada |
| S-11 | admin | Costo cero/negativo, moneda inválida/NULL, estado o modalidad NULL, moneda de envío NULL/inválida o envío incoherente | Rechazo 22023 |
| S-12 | anon y authenticated no admin | Consultar catálogo público y pedidos de prueba | Ninguna respuesta incluye costo, moneda de costo, condiciones privadas o margen |
| S-13 | admin | Cambiar disponible a pausado/por_confirmar | Se conserva la fecha de última confirmación conocida |
| S-14 | admin | Confirmar disponible o sin_stock | Se registra la nueva fecha de confirmación |
| S-15 | todos | Verificar privilegios efectivos de ambas RPC | EXECUTE solo para authenticated; anon/public revocados; la función valida admin en cada llamada |

## Consultas de inspección para staging

Ejecutar como propietario/administrador de base en staging:

```sql
select n.nspname as schema_name, p.proname,
       pg_catalog.pg_get_function_identity_arguments(p.oid) as arguments,
       p.prosecdef as security_definer, p.proconfig as function_settings,
       pg_catalog.pg_get_userbyid(p.proowner) as function_owner, p.proacl as function_acl
from pg_catalog.pg_proc p
join pg_catalog.pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('admin_listar_abastecimiento_producto','admin_guardar_abastecimiento_producto')
order by p.proname;

select
  has_schema_privilege('anon', 'private', 'USAGE') as anon_private_usage,
  has_schema_privilege('authenticated', 'private', 'USAGE') as authenticated_private_usage,
  has_table_privilege('anon', 'private.abastecimiento_productos', 'SELECT') as anon_table_select,
  has_table_privilege('authenticated', 'private.abastecimiento_productos', 'SELECT') as authenticated_table_select,
  has_function_privilege('anon', 'public.admin_listar_abastecimiento_producto(uuid)', 'EXECUTE') as anon_list_execute,
  has_function_privilege('authenticated', 'public.admin_listar_abastecimiento_producto(uuid)', 'EXECUTE') as authenticated_list_execute;
```

Resultados esperados: los permisos directos sobre el esquema/tabla privada siguen denegados; anon_list_execute es false y authenticated_list_execute es true. La ejecución autenticada de la RPC solo produce datos para la cuenta administrativa autorizada.

## Criterio de salida
No pasar a interfaz ni producción hasta que todos los casos S-01 a S-15 estén ejecutados y documentados con resultado. Si falla uno, corregir la propuesta y repetir la batería completa. La cuenta de administrador y los JWT de prueba nunca se guardan en el repositorio.

## Resultados de ejecución en staging (16/12/2026)

- Se aplicó la propuesta SQL únicamente en `resenas-testing`; producción permaneció intacta.
- Tabla privada con RLS y FORCE RLS activos; propietario `postgres` con privilegios suficientes para las funciones `SECURITY DEFINER`.
- `anon` no tiene `USAGE` sobre `private`, no puede leer la tabla ni ejecutar las RPC. `authenticated` no puede leer directamente la tabla; puede invocar las RPC, que rechazan usuarios no administradores con `42501`.
- La cuenta administradora pudo guardar y listar un registro temporal de producto físico; la prueba de escritura transaccional se revirtió.
- Servicios e inmuebles, costos cero/negativos, monedas/estados/modalidades inválidas o NULL y combinaciones incoherentes de envío fueron rechazados.
- Se verificó que las respuestas públicas de catálogo/pedidos no exponen costo, moneda de costo, condiciones privadas ni margen.
- Se verificó el comportamiento de `ultima_confirmacion_at`: se actualiza al confirmar `disponible` o `sin_stock` y se conserva al pasar a `pausado`.
- Conteos preexistentes en staging se conservaron: 5 productos, 3 comercios, 3 pedidos y 3 reseñas. La tabla privada quedó sin filas de prueba.
- No se creó una rama Supabase paga, no se consumieron créditos ni se modificó producción.

## Pendiente de validación de interfaz

El panel `panel-administracion.html` ahora incluye un módulo piloto que solo se muestra en la vista previa y apunta a staging. Falta probarlo con una sesión real de la cuenta administradora: carga de productos/proveedores, lectura, alta, edición y rechazo de sesión no administrativa. La UI no se considera validada hasta completar esa prueba. El módulo permanece oculto en el sitio público y no se ha desplegado ni fusionado.

## Prueba adicional: selector de proveedores en staging

- [x] La RPC `listar_comercios_proveedores_pruebas()` exige identidad autenticada y valida `private.usuario_es_admin_encontralo_ya()`.
- [x] Sin identidad, la RPC no devuelve comercios.
- [x] Con la identidad administradora confirmada de staging, devuelve los tres comercios ficticios disponibles.
- [x] `anon` no tiene EXECUTE; `authenticated` sí tiene EXECUTE y la función aplica validación administrativa interna; `service_role` no tiene EXECUTE.
- [x] La lista para códigos de reclamo permanece separada y continúa devolviendo únicamente comercios sin propietario vinculado (cero en el entorno actual).
- [ ] Confirmar en la vista previa actualizada que el selector visual muestra los tres comercios ficticios; luego probar alta y edición solo con datos ficticios.
