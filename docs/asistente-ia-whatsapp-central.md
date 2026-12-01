# Asistente IA central de Encontralo Ya por WhatsApp

## Estado
Diseño inicial aprobado. Todavía no está conectado a un número ni recibe/envía mensajes reales. No modificar producción hasta completar pruebas.

## Objetivo
Un único número oficial de Encontralo Ya atiende consultas entrantes, entiende qué necesita la persona y la guía para:
- encontrar productos, comercios, profesionales y servicios;
- consultar información publicada y orientar al comercio correcto;
- registrarse o publicar como comercio;
- continuar una consulta con una persona cuando haga falta.

La primera versión es un asistente central. Los asistentes individuales por comercio quedan para una etapa posterior.

## Principios obligatorios
1. Responder en español rioplatense, claro, amable y breve.
2. No inventar precios, stock, horarios, cobertura, direcciones ni políticas. Usar solo datos vigentes recuperados de la plataforma; si falta información, decirlo y derivar al comercio.
3. No confirmar una compra ni cobrar por WhatsApp en esta primera versión.
4. No revelar datos privados de compradores, comercios ni conversaciones a terceros.
5. Separar estrictamente la información de cada comercio y mostrar al usuario solo datos públicos.
6. Ofrecer derivación a una persona y respetar solicitudes de dejar de recibir mensajes.
7. Registrar lo mínimo necesario, proteger tokens y secretos en Supabase Secrets y nunca en el frontend o Git.
8. Cumplir las reglas vigentes de WhatsApp Business Platform, incluidos consentimiento, ventana de atención y plantillas cuando correspondan.

## Arquitectura propuesta
- WhatsApp Business Platform / Cloud API de Meta: número central oficial y webhook.
- Supabase Edge Function `whatsapp-webhook`: GET para verificación del webhook y POST para eventos entrantes; validar el token de verificación y la autenticidad de las notificaciones según el mecanismo oficial de Meta.
- Supabase: guardar identificadores de mensajes, estado de atención, consentimiento/opt-out y contexto mínimo. Aplicar RLS y acceso de servicio solo desde Edge Functions.
- Motor IA del lado servidor: generar respuestas con instrucciones y contexto recuperado de datos públicos de Encontralo Ya. La clave del proveedor se almacena como secreto del servidor.
- Enrutamiento: detectar intención, buscar publicaciones/comercios y ofrecer el contacto público del comercio; permitir pase a atención humana.

## Flujo inicial
1. La persona escribe al número oficial.
2. El webhook valida el evento y evita procesar dos veces el mismo mensaje.
3. Se identifica la intención: buscar, publicar/vender, registrarse, ayuda o hablar con una persona.
4. Se consultan datos públicos relevantes en Supabase.
5. El modelo redacta una respuesta basada únicamente en esos datos.
6. Se envía la respuesta por Cloud API y se registra el resultado.
7. Si no hay datos suficientes, hay reclamo o la persona lo pide, se deriva a atención humana.

## Fases de implementación
### Fase 1 — Preparación (esta rama)
- Documentar arquitectura, límites, seguridad y datos/credenciales necesarios.
- No tocar flujos de Mercado Pago ni tablas actuales de pedidos.
- No desplegar webhook sin credenciales y pruebas.

### Fase 2 — Conexión Meta
Requisitos del titular:
- Meta Business Portfolio y cuenta de WhatsApp Business Platform.
- Número central dedicado o aprobado para la plataforma; confirmar que puede registrarse en Cloud API.
- Meta App con WhatsApp configurado.
- Phone Number ID, WhatsApp Business Account ID, token de acceso de sistema y token de verificación del webhook.
- URL pública HTTPS para el webhook.
Los tokens se cargarán directamente en Supabase Secrets; nunca se enviarán por chat ni se guardarán en Git.

### Fase 3 — Backend seguro
- Migración aditiva para tablas de configuración, conversaciones y mensajes.
- Edge Function con validación de webhook, idempotencia, límites antiabuso, opt-out y logging sin exponer contenido sensible.
- Integración con proveedor IA desde servidor y recuperación acotada de información pública.

### Fase 4 — Pruebas
- Verificación GET del webhook.
- Mensajes de texto entrantes y salientes en número de prueba.
- Duplicados, errores de Meta, mensajes fuera de ventana, opt-out y derivación humana.
- Comprobar que jamás mezcla datos de comercios.
- Revisión de costos y límites antes de activar el número público.

### Fase 5 — Activación gradual
- Habilitar primero para pruebas internas.
- Activar el número público solo con aprobación expresa del titular y pruebas satisfactorias.

## Configuración pendiente (no incluir valores secretos en Git)
- `WHATSAPP_VERIFY_TOKEN`
- `WHATSAPP_ACCESS_TOKEN`
- `WHATSAPP_PHONE_NUMBER_ID`
- `WHATSAPP_BUSINESS_ACCOUNT_ID`
- `WHATSAPP_APP_SECRET` (para validar firma si corresponde)
- `AI_PROVIDER_API_KEY`
- `WHATSAPP_WEBHOOK_BASE_URL`

## Criterio de aceptación
El asistente solo se considerará operativo cuando un mensaje real entre por el número oficial, reciba una respuesta basada en información vigente, permita derivación humana y pase las pruebas de seguridad. La existencia de esta documentación o de una pantalla de configuración no significa que el servicio esté activo.
