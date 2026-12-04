# Módulo 3 — Consulta segura del catálogo para el asistente

## Estado
Implementado en la rama de revisión y desplegado únicamente en Supabase Preview, versión 4. La invocación HTTP real fue comprobada: el filtro `1744` devolvió publicaciones activas; el CPA completo `B1744ABC` fue aceptado y respondió sin coincidencias; el código inválido `123` fue rechazado con HTTP 400. No conecta WhatsApp ni Instagram.

## Objetivo
Permitir que “Encontralo Ya – Tu asistente virtual” responda consultas de compradores usando publicaciones vigentes del catálogo, en vez de inventar resultados o depender de respuestas fijas.

## Fuente autorizada
- Catálogo público existente en `public.productos` y `public.comercios`.
- Consultar solo comercios con `estado_publicacion = 'activo'`.
- Consultar solo publicaciones con `disponible = true`.
- Respetar los filtros de RLS existentes para el rol público.
- No leer ni consultar pedidos, compradores, pagos, comisiones, tokens, mensajes privados, solicitudes de servicio ni tablas administrativas.

## Campos permitidos
De `productos`:
- `id`, `nombre`, `descripcion`, `categoria`, `precio`, `moneda`, `disponible`, `tipo`, `imagen_url`, `imagenes_urls`.
- Para inmuebles: `operacion_inmueble`, `periodo_alquiler`, `tipo_propiedad`, `ambientes`, `dormitorios`, `banos`, `superficie_total_m2`, `superficie_cubierta_m2`.

De `comercios`:
- `id`, `nombre`, `rubro`, `localidad`, `provincia`, `codigo_postal`, `cobertura_localidades`, `logo_url`.

No seleccionar `telefono`, `contacto`, `direccion`, `propietario_id`, `porcentaje_comision` ni ningún dato de autenticación o contacto privado. El código postal es opcional y sirve para identificar la zona; no representa ni revela una dirección exacta.

## Filtros disponibles
- Texto libre `q` (hasta 120 caracteres).
- Tipo: `producto`, `servicio` o `inmueble`.
- Operación inmobiliaria: `venta` o `alquiler`.
- Localidad y provincia.
- Rubro del comercio.
- Código postal opcional: cuatro dígitos (por ejemplo `1744`) o CPA argentino completo (una letra, cuatro números y tres letras, por ejemplo `B1744ABC`). Se normalizan espacios y mayúsculas antes de filtrar la ficha del comercio.

La respuesta está limitada a 10 publicaciones vigentes. Los filtros pueden combinarse. Si no hay coincidencias, la función lo informa sin inventar alternativas.

## Pruebas de integración realizadas en Preview
- HTTP 200 buscando un producto por texto y tipo: devolvió una coincidencia de prueba.
- HTTP 200 buscando inmuebles en venta por localidad (Moreno): devolvió la publicación de inmueble de prueba esperada.
- HTTP 200 combinando tipo producto, rubro `Comercio de prueba` y localidad Moreno: devolvió dos publicaciones de comercios de prueba que coinciden con los tres filtros.
- No hay publicaciones de tipo servicio activas en el conjunto de datos de Preview para probar una coincidencia real de servicio; esa prueba queda pendiente y no se agregaron datos ficticios nuevos.
- HTTP 200 con `codigo_postal=1744`: devolvió dos publicaciones activas del comercio de prueba en Moreno, con localidad, provincia y código postal; sin teléfonos ni direcciones exactas. Los registros de Preview incluyen datos expresamente ficticios/de prueba y no deben presentarse como ofertas reales.
- HTTP 200 con `codigo_postal=B1744ABC`: el CPA completo pasó la validación; devolvió cero coincidencias porque no hay una ficha con ese CPA cargada en el entorno de prueba.
- HTTP 400 con `codigo_postal=123`: rechazado con mensaje de formato inválido.
- La función desplegada en Preview es la versión 4 y conserva `verify_jwt=true`.
- Para ejecutar estas pruebas se habilitó `pg_net` únicamente en la base Preview. No se instaló ni modificó ninguna extensión en producción.

## Seguridad y operación
- Usar una clave publicable/anon y las políticas RLS existentes; no usar ni incluir `service_role` en el navegador ni en respuestas.
- Validar y normalizar parámetros; consultas parametrizadas; límite estricto de resultados; respuesta JSON sin datos internos.
- No registrar mensajes completos ni datos personales en logs.
- Si el catálogo no responde, el asistente debe informar que no pudo verificar y ofrecer atención humana; no inventar resultados.
- No responder sobre comisiones hasta reconciliar el valor efectivo de la configuración y las reglas por comercio.
- No cambiar el saludo automático actual de WhatsApp ni iniciar envíos de mensajes.

## Pruebas pendientes antes de habilitarlo
1. Encontrar un producto por nombre y devolver solo campos permitidos.
2. Encontrar un servicio por rubro/localidad.
3. Confirmar un CPA completo contra una ficha de comercio que tenga ese CPA informado.
4. Buscar inmuebles por venta/alquiler y localidad; si no hay publicaciones, decirlo claramente.
5. Excluir publicaciones no disponibles y comercios pausados/suspendidos.
6. Confirmar mediante prueba automatizada que ninguna respuesta incluye teléfonos, domicilios exactos, IDs de propietarios, datos de pedidos, pagos, tokens o comisiones.
7. Probar texto vacío, excesivo, caracteres especiales y filtros inválidos.
8. Simular caída/timeout de Supabase y comprobar que no se inventan resultados.
9. Confirmar que la función no envía mensajes ni toca WhatsApp/Instagram.

## Criterio de habilitación
La función permanece en preview hasta completar pruebas funcionales y revisión. Solo después se evaluará habilitarla para el asistente. La conexión con un proveedor de IA y la integración oficial de WhatsApp son trabajos separados y requieren configuración y aprobación propias.
