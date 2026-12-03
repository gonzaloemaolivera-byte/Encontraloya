# Asesor IA web — primera integración backend

## Alcance de esta entrega
- Nueva Edge Function `asistente-ia` para conversaciones de texto.
- Usa OpenAI Responses API desde el servidor.
- Consulta el catálogo público existente cuando detecta una intención de búsqueda.
- No escribe en tablas, no modifica publicaciones, pedidos, pagos ni cuentas.
- No conserva historial de conversaciones en el servidor.
- Responde con límites de longitud y manejo genérico de errores.

## Secreto requerido
Configurar `OPENAI_API_KEY` en Supabase Secrets. Nunca pegar la clave en GitHub, código frontend, mensajes o capturas.

## Dependencias
La consulta de catálogo depende de que `asistente-catalogo` esté desplegada en Supabase y tenga su configuración de solo lectura. Si falla, el asistente debe reconocer que no pudo consultar el catálogo y no inventar resultados.

## Antes de desplegar públicamente
1. Añadir rate limiting global y persistente (el límite en memoria actual es solo defensa básica por instancia).
2. Restringir CORS a los dominios oficiales confirmados de Encontralo Ya.
3. Probar el modelo y el costo con límites de gasto del proyecto API.
4. Revisar permisos y políticas RLS del catálogo.
5. Añadir el widget web en una rama separada y probarlo en Deploy Preview.
6. Verificar derivación humana y mensajes de error.

## Seguridad y privacidad
- La clave OpenAI solo se lee desde Supabase Secrets.
- No usar service_role.
- No registrar prompts ni contenido de conversaciones.
- No pedir contraseñas, códigos ni datos bancarios.
- El modelo no puede ejecutar compras, pagos ni cambios de cuenta.
- La función no debe considerarse lista para producción hasta completar las verificaciones anteriores.

## Configuración de API
Usa OpenAI Responses API. El modelo configurado es `gpt-6.2-astra`; confirmar disponibilidad y presupuesto del proyecto API antes de activarlo.
