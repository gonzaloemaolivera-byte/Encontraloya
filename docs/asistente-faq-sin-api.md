# Prototipo de asistente de ayuda sin API

Este prototipo agrega `/asistente-ayuda.html`, una página de orientación con respuestas predefinidas en JavaScript del navegador.

## Qué hace
- Orienta sobre compras y búsquedas, registro gratuito de comercios, comisión, publicaciones, precios y disponibilidad, servicios y oficios, contacto, pagos, acceso y seguimiento de pedidos.
- Reconoce consultas habituales con y sin tildes, signos de puntuación y distintas formas de escribir.
- Ofrece temas rápidos para las consultas más frecuentes.
- Incluye accesos directos a la plataforma y al panel de comercios.
- No requiere cuenta de proveedor de IA, API key, Edge Function ni secreto.
- No envía mensajes ni guarda conversaciones.

## Respuestas comerciales vigentes
- El registro de comercios y trabajadores independientes es gratuito.
- La comisión vigente informada por el proyecto es del 2% por venta y es configurable.
- Los precios y la disponibilidad publicados son de referencia y deben confirmarse con el comercio o profesional.

## Límites importantes
- No es una IA generativa: clasifica consultas mediante reglas y devuelve respuestas preparadas.
- No consulta el catálogo, los datos de comercios ni el estado real de pedidos.
- No confirma precios finales, stock, pagos, ventas, entregas ni disponibilidad.
- No debe pedir contraseñas ni datos completos de tarjetas.
- Ante una consulta no reconocida, invita a reformularla o contactar al comercio; no inventa información.

## Seguridad y publicación
- El archivo se entrega en una rama y PR para revisión.
- No modifica `index.html`, configuración de Supabase, datos ni funciones desplegadas.
- La página no queda enlazada desde la portada hasta que se revise su contenido y se apruebe una integración visual.
- Para producción, integrar el asistente como widget en la portada y probar primero en un deploy preview.
