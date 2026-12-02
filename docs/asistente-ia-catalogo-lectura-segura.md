# Decisión técnica: consulta pública segura para el asistente IA

## Estado
Documento de diseño agregado a la rama de trabajo. No crea objetos en Supabase, no cambia permisos, no despliega funciones y no conecta canales.

## Hallazgos verificados en el proyecto
Proyecto: `egvchkzktjaitskcqlnr`.

### RLS actual
- `comercios`: SELECT público para `anon` y `authenticated` cuando `estado_publicacion = 'activo'`.
- `comercios`: además, SELECT de los comercios propios para `authenticated`; INSERT público para `anon`; INSERT/UPDATE de propietarios autenticados.
- `productos`: SELECT para `anon` y `authenticated` cuando el comercio relacionado está activo.
- `productos`: política ALL para propietarios autenticados sobre productos de sus comercios.

### Privilegios
Las tablas base conceden varios privilegios de tabla a `anon` y `authenticated`. RLS sigue aplicándose y las operaciones sin una política RLS aplicable no quedan autorizadas por el mero hecho de existir un GRANT. No se deben revocar privilegios en esta etapa: podría romper el registro público o los paneles actuales y requiere un análisis independiente.

### Riesgo relevante
RLS limita filas, no columnas. Una consulta directa a las tablas base puede devolver columnas que el asistente no necesita, por ejemplo `propietario_id`, `telefono`, `direccion` o `porcentaje_comision`. Además, las consultas autenticadas a comercios pueden incluir filas propias no públicas. Por eso no se debe reenviar una sesión autenticada del usuario al catálogo del asistente ni permitir consultas SQL libres generadas por el modelo.

## Implementación inicial en la rama de trabajo
Se agregó `supabase/functions/asistente-catalogo/index.ts` y su bloque en `supabase/config.toml` (`verify_jwt = false`). La función consulta con `SUPABASE_ANON_KEY`, no reenvía JWT de propietarios y no utiliza `service_role`. Solo acepta POST JSON con `termino`, `localidad`, `categoria` y/o `tipo` (`producto` o `servicio`). Lee el cuerpo en streaming y corta al superar 2 KB; valida `Content-Type`; ordena resultados por nombre e ID; aplica una segunda lista permitida al serializar la respuesta. Incluye un límite en memoria por instancia usando `cf-connecting-ip`, pero no sustituye un rate limit global. El endpoint sigue siendo público (`verify_jwt = false`) y CORS permite cualquier origen: esto no protege contra clientes automatizados. Antes de desplegarlo debe existir un límite global en gateway/WAF y probarse que la cabecera IP la sobrescribe el proxy. La función aún no está desplegada ni conectada a la IA.

### Lista permitida de campos
Comercio:
- `id` (solo como identificador interno de resultado);
- `nombre`, `rubro`, `localidad`, `provincia`;
- `que_vende`, `cobertura_localidades`, `logo_url`;
- No se devuelve `contacto`, `telefono` ni `direccion` en esta primera versión.

Publicación:
- `id`, `comercio_id`, `nombre`, `descripcion`, `categoria`;
- `precio`, `moneda`, `tipo`, `imagen_url`;
- `disponible` como dato declarado por el comercio, no como garantía de stock.

### Campos excluidos
No seleccionar ni devolver:
- `propietario_id`, `codigo_vendedor`, `telefono`, `direccion` hasta confirmar que exista una política explícita de publicación;
- `porcentaje_comision`;
- pedidos, pagos, comisiones, tokens, OAuth, usuarios, solicitudes privadas, mensajes y eventos de servicio.

### Filtros obligatorios
- Comercios: `estado_publicacion = 'activo'`.
- Publicaciones: `disponible = true` y comercio asociado activo.
- Consultas por texto normalizado, categoría, localidad o tipo, con límite estricto de resultados.
- En comercios, texto y localidad se combinan como condiciones AND; dentro de cada grupo se busca con OR entre los campos correspondientes.
- En publicaciones, el término se busca en campos de la publicación y la localidad se filtra por la localidad declarada del comercio asociado. La búsqueda de cobertura ampliada se ofrece mediante los resultados de comercios, porque PostgREST no permite un único filtro OR que mezcle campos de la tabla base y de la relación embebida.
- No aceptar nombres de tablas, columnas, filtros SQL ni fragmentos de consulta enviados por el modelo o por el usuario.

### Controles de la Edge Function
- `verify_jwt` y exposición pública se decidirán según el canal; para búsqueda pública, validar entrada, limitar frecuencia y tamaño de respuesta.
- Operaciones de solo lectura; no implementar INSERT, UPDATE, DELETE ni acciones sobre pedidos/pagos.
- Nunca incluir claves de servicio en respuestas, prompts, logs o cliente.
- Respuesta JSON con esquema fijo y campos allowlist.
- Manejar errores sin filtrar SQL, tokens ni detalles internos.
- Registrar metadatos mínimos y no almacenar conversaciones completas salvo que exista una necesidad definida y aviso adecuado.

## Pruebas antes de desplegar
1. Consulta anónima devuelve solo comercios activos.
2. Consulta anónima devuelve solo publicaciones disponibles de comercios activos.
3. No aparecen propietarios, teléfonos privados, direcciones internas, comisiones ni datos de compradores.
4. Un comercio pausado o una publicación no disponible no aparece.
5. Entradas vacías, excesivas o malformadas se rechazan.
6. El resultado tiene límite máximo, orden estable y una segunda lista permitida al serializar la respuesta.
7. El modelo no puede solicitar SQL libre ni elegir campos arbitrarios.
8. La función no puede escribir en ninguna tabla.
9. El registro público y los paneles actuales no cambian.

## Secuencia de implementación
1. Revisar el flujo de consulta actual del sitio y confirmar qué campo `contacto` publica a clientes.
2. Implementar la Edge Function en una rama, con selección explícita de columnas y pruebas.
3. Revisar el diff y ejecutar pruebas locales/automatizadas.
4. Solicitar aprobación antes de desplegar o aplicar cualquier cambio a Supabase.
5. Integrar el motor IA después de comprobar los límites de lectura.

## Estado al guardar este documento
- Se inspeccionaron esquema, políticas y privilegios.
- Se agregaron el código de la Edge Function y su configuración únicamente en la rama de trabajo del repositorio.
- No se modificó la base de datos.
- No se crearon vistas, tablas, políticas ni secretos.
- No se desplegó ninguna Edge Function.
- No se activó WhatsApp, Facebook ni Instagram.
