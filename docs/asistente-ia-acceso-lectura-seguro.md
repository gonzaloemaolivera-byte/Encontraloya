# Evaluación de acceso de solo lectura para el asistente IA

## Alcance
Documento de preparación. No crea tablas, no cambia permisos, no despliega funciones y no habilita acceso de IA a producción.

## Esquema verificado
Proyecto: `egvchkzktjaitskcqlnr`.

### Catálogo
`public.comercios` contiene, entre otros:
- `id`, `nombre`, `rubro`, `localidad`, `provincia`;
- `telefono`, `direccion`, `contacto`, `que_vende`, `cobertura_localidades`;
- `estado_publicacion`, `logo_url`, `propietario_id`.

`public.productos` contiene:
- `id`, `comercio_id`, `nombre`, `descripcion`, `categoria`;
- `precio`, `moneda`, `disponible`, `tipo`, `imagen_url`.

Los tipos válidos de publicación son `producto` y `servicio`. No existen en esta tabla campos separados de medida o presentación; el asistente no debe darlos por disponibles.

### Datos que deben quedar fuera
No consultar para respuestas públicas:
- `pedidos`, `pedido_productos`, `pagos`, `comisiones`;
- `conexiones_mercado_pago`, tokens, estados OAuth y tablas privadas;
- `solicitudes_servicio`, `mensajes_servicio`, `eventos_servicio`;
- usuarios, datos de compradores, información de autenticación y tablas del esquema privado.

## Hallazgo de seguridad que bloquea la conexión directa
La tabla `comercios` tiene una política SELECT para `anon` y `authenticated` que permite ver filas con `estado_publicacion = 'activo'`. La política de `productos` permite ver publicaciones asociadas a comercios activos. RLS está habilitado.

Sin embargo, una política de fila no limita columnas: el SELECT de esas tablas puede incluir campos adicionales como `propietario_id`, teléfonos o direcciones. Además, los privilegios SQL concedidos a `anon` y `authenticated` incluyen más operaciones que SELECT, aunque RLS siga aplicando políticas. Por precaución, el asistente no debe consultar directamente las tablas base hasta diseñar y probar una superficie de datos limitada.

## Diseño recomendado antes de conectar el modelo
1. Crear una vista o función SQL de catálogo con una lista explícita de columnas públicas y únicamente comercios activos y publicaciones disponibles.
2. Revisar la vista con privilegios mínimos y una estrategia RLS segura (por ejemplo, vista con seguridad del invocador cuando sea compatible con la política deseada).
3. Probar consultas como rol `anon` y `authenticated`, comprobando que no pueden obtener `propietario_id`, datos de pedidos, credenciales ni columnas no autorizadas.
4. Desde Edge Function, consultar solo esa superficie limitada. No enviar la clave `service_role` al navegador ni al proveedor IA.
5. Aplicar límite de resultados, búsqueda normalizada, campos de respuesta permitidos y registro mínimo.
6. Separar búsqueda pública de cualquier operación de cuenta, registro, pagos o pedidos. La primera versión de IA será estrictamente de lectura.

## Campos permitidos propuestos para respuestas
Comercio:
- identificador público interno solo para enlazar resultados;
- nombre, rubro, localidad y provincia;
- cobertura declarada;
- descripción/qué vende;
- medio de contacto que el comercio haya publicado expresamente;
- logo público si existe.

Publicación:
- nombre, descripción, categoría, tipo;
- precio y moneda solo si están informados;
- disponibilidad publicada, presentada como dato del comercio y sujeta a confirmación;
- imagen pública si existe.

No devolver `propietario_id`, datos de compradores, direcciones no publicadas, tokens, datos de pago ni información operativa.

## Orden de implementación segura
- Paso A: revisar las políticas y privilegios existentes y diseñar la vista/función de catálogo. No ejecutar cambios de permisos en esta etapa.
- Paso B: preparar migración aditiva y pruebas automatizadas en rama, sin aplicarla a producción.
- Paso C: revisión del PR y aprobación explícita antes de aplicar cualquier migración.
- Paso D: implementar Edge Function de búsqueda en una rama y probar con datos de prueba.
- Paso E: conectar el motor IA solo después de validar que no puede leer datos privados ni escribir en tablas.
- Paso F: integrar WhatsApp/Meta únicamente después de confirmar la modalidad compatible con el número central y proteger conversaciones personales.

## Estado actual
- Esquema inspeccionado en modo lectura.
- No se creó ninguna tabla ni vista.
- No se cambiaron políticas, privilegios ni secretos.
- No se desplegó ninguna Edge Function.
- No hay conexión IA ni WhatsApp API activa.
