# Prototipo de asistente FAQ sin API

Este prototipo agrega `/asistente-ayuda.html`, una página de orientación con respuestas predefinidas en JavaScript del navegador.

## Qué hace
- Responde preguntas frecuentes sobre búsqueda, registro de comercios, publicaciones, contacto, precios y seguimiento.
- Ofrece accesos directos a la plataforma y al panel de comercios.
- No requiere cuenta de proveedor de IA, API key, Edge Function ni secreto.
- No envía mensajes ni guarda conversaciones.

## Límites importantes
- No es una IA generativa: reconoce palabras clave y devuelve respuestas preparadas.
- No consulta el catálogo, los datos de comercios ni el estado real de pedidos.
- No confirma precios, stock, pagos, ventas ni disponibilidad.
- Las respuestas deben revisarse y ampliarse a medida que evoluciona la plataforma.

## Seguridad y publicación
- El archivo se entrega en una rama y PR para revisión.
- No modifica `index.html`, configuración de Supabase, datos ni funciones desplegadas.
- La página no queda enlazada desde la portada hasta que se revise su contenido y se apruebe una integración visual.
- Para producción, integrar el asistente como widget en la portada y probar primero en un deploy preview.
