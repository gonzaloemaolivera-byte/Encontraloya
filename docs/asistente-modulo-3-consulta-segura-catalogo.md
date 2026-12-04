# Módulo 3 — Consulta segura del catálogo para el asistente

## Estado
Diseño técnico previo a implementación. Este documento no despliega funciones, no modifica Supabase y no conecta WhatsApp ni Instagram.

## Objetivo
Permitir que “Encontralo Ya – Tu asistente virtual” responda consultas de compradores usando publicaciones vigentes del catálogo, en vez de inventar resultados o depender de respuestas fijas.

## Fuente autorizada
- Proyecto Supabase de producción: catálogo público existente en `public.productos` y `public.comercios`.
- Consultar solo comercios con `estado_publicacion = 'activo'`.
- Consultar solo publicaciones con `disponible = true`.
- Respetar los filtros de RLS existentes para el rol público.
- No leer ni consultar pedidos, compradores, pagos, comisiones, tokens, mensajes privados, solicitudes de servicio ni tablas administrativas.

## Lista permitida de campos
De `productos`:
- `id`, `nombre`, `descripcion`, `categoria`, `precio`, `moneda`, `disponible`, `tipo`, `imagen_url`, `imagenes_urls`.
- Para inmuebles: `operacion_inmueble`, `periodo_alquiler`, `tipo_propiedad`, `ambientes`, `dormitorios`, `banos`, `superficie_total_m2`, `superficie_cubierta_m2`, `ubicacion_referencia`.

De `comercios`:
- `id`, `nombre`, `rubro`, `localidad`, `provincia`, `cobertura_localidades`, `logo_url`.

No seleccionar por defecto `telefono`, `contacto`, `direccion`, `propietario_id`, `porcentaje_comision` ni ningún dato de autenticación o contacto privado. El asistente debe dirigir a la publicación dentro de la plataforma para continuar la consulta.

## Contrato propuesto del buscador
Entrada validada:
- texto de búsqueda acotado (longitud máxima 120 caracteres);
- tipo opcional: `producto`, `servicio` o `inmueble`;
- localidad y provincia opcionales;
- operación inmobiliaria opcional: `venta` o `alquiler`;
- límite de resultados fijo y pequeño (máximo 10).

Salida:
- resultados con los campos permitidos;
- indicación explícita de si no hubo coincidencias;
- marca temporal de consulta;
- nunca afirmar stock, precio final, disponibilidad física o cobertura más allá de lo que la publicación informa. El comercio debe confirmar esos datos.

## Seguridad y operación
- Usar una clave publicable/anon y las políticas RLS existentes; no usar ni incluir `service_role` en el navegador ni en respuestas.
- Si una función de servidor necesita privilegios elevados por una razón futura, debe justificarse por separado, minimizarse y no devolver datos adicionales.
- Validar y normalizar parámetros; consultas parametrizadas; límite estricto de resultados; respuesta JSON sin datos internos.
- No registrar mensajes completos ni datos personales en logs.
- Si el catálogo no responde, el asistente debe informar que no pudo verificar y ofrecer atención humana; no inventar resultados.
- No responder sobre comisiones hasta reconciliar el valor efectivo de la configuración y las reglas por comercio.
- No cambiar el saludo automático actual de WhatsApp ni iniciar envíos de mensajes.

## Pruebas obligatorias antes de habilitarlo
1. Encontrar un producto por nombre y devolver solo campos permitidos.
2. Encontrar un servicio por rubro/localidad.
3. Buscar inmuebles por venta/alquiler y localidad; si no hay publicaciones, decirlo claramente.
4. Excluir publicaciones no disponibles y comercios pausados/suspendidos.
5. Confirmar que ninguna respuesta incluye teléfonos, domicilios exactos, IDs de propietarios, datos de pedidos, pagos, tokens o comisiones.
6. Probar texto vacío, excesivo, caracteres especiales y filtros inválidos.
7. Simular caída/timeout de Supabase y comprobar que no se inventan resultados.
8. Confirmar que la función no envía mensajes ni toca WhatsApp/Instagram.

## Criterio de habilitación
Primero implementar y probar el buscador en una rama/preview. Solo después de revisar los resultados se evaluará habilitarlo para el asistente. La conexión con un proveedor de IA y la integración oficial de WhatsApp son trabajos separados y requieren configuración y aprobación propias.
