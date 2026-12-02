# Revisión segura del circuito Mercado Pago

## Alcance de esta rama

Esta rama parte de `main` y prepara la recuperación del circuito de pagos sin fusionar ramas antiguas ni desplegar cambios. No modifica datos de producción, secretos, cuentas vinculadas ni configuración de Mercado Pago.

## Hallazgos verificados en `main`

Ya están versionadas estas piezas:

- `estado-pedido`: consulta el estado del pedido y del pago usando el ID del pedido y el código privado de seguimiento.
- `mp-oauth-start` y `mp-oauth-callback`: inicio y retorno de OAuth.
- `mp-oauth-status`: consulta el estado de conexión del comercio.
- `mp-oauth-disconnect`: desconexión autenticada del comercio.
- `index.html`: el comprador guarda el código de seguimiento en `sessionStorage`, consulta el estado real y no toma el parámetro de retorno de Mercado Pago como confirmación del pago.
- `panel-comercio.html`: muestra el estado de conexión y permite conectar/desconectar.

## Faltantes en el árbol actual de `main`

El frontend llama a las funciones `crear-pedido` y `mp-create-preference`, y el flujo depende de `mp-payment-webhook`, pero esas tres funciones no están versionadas en el árbol actual de `main`. Deben recuperarse y revisarse antes de considerar completo el circuito.

La función `estado-pedido` y la RPC `consultar_estado_pedido` dependen de la tabla privada `checkout_tokens_privado`. La migración de esta rama deja esa estructura versionada de forma idempotente; todavía no se aplicó a Supabase.

## Comisión

La documentación y una migración histórica describen un 5%. La decisión de lanzamiento más reciente es 2%. Por eso:

- No ejecutar `establecer_comision_plataforma(0.05)`.
- No ejecutar ninguna instrucción que cambie la comisión en producción.
- Antes de integrar el checkout, verificar el valor efectivo actual en Supabase y asegurar que el cálculo del pedido y `marketplace_fee` usan la misma fuente de verdad.
- No asumir que el porcentaje guardado es 2% ni 5% hasta verificarlo.

## Condiciones para recuperar las funciones

1. Crear el pedido en servidor, recalculando precios, cantidades, comercio y comisión desde datos confiables; no aceptar totales del navegador.
2. Emitir un token aleatorio de al menos 256 bits, guardar únicamente su hash y asociarlo al pedido con vencimiento.
3. Exigir `pedido_id + checkout_token` al crear/reutilizar la preferencia.
4. Verificar comercio conectado, identidad de vendedor, moneda ARS, importe, entorno TEST/PROD y comisión del lado servidor.
5. Procesar el webhook solo después de validar la firma y consultar el pago directamente a Mercado Pago; verificar vendedor, referencia externa, importe y moneda.
6. Hacer idempotentes las notificaciones y evitar que eventos atrasados reabran pagos aprobados o reembolsados.
7. No confirmar un pedido por el simple retorno del navegador.
8. Probar aprobados, pendientes, rechazados, cancelados, reembolsos, duplicados, tokens inválidos/vencidos y cuentas de vendedor/comprador de prueba.

## Límites de esta revisión

La inspección del repositorio no demuestra qué funciones o migraciones están desplegadas actualmente en Supabase. Eso requiere una verificación separada de solo lectura antes de planificar cualquier despliegue.

Esta rama no autoriza aplicar migraciones, cambiar secretos, conectar/desconectar cuentas, fusionar a `main` ni publicar funciones.
