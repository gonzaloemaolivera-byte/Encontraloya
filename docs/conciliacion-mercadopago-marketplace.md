# Conciliación de comisiones Mercado Pago Marketplace

Esta función es administrativa y de solo uso interno. No crea pagos, no reintenta cobros y no modifica pedidos. Solo marca una comisión como `cobrada` cuando el reporte oficial de ventas Marketplace confirma el mismo pago, vendedor, importe y comisión.

## Seguridad y credenciales

La función `mp-marketplace-reconciliation` conserva `verify_jwt = true` en el gateway. Para las invocaciones desde la aplicación exige un JWT válido de Supabase y valida que el usuario sea `administracionencontraloya@gmail.com`. Para invocaciones manuales desde Supabase Dashboard/Test en Sandbox, admite además el encabezado `x-reconciliation-admin-key`, comparado en tiempo constante con `MP_RECONCILIATION_ADMIN_KEY`. Esta clave concede acceso administrativo a todas las acciones de esta función: generarla con al menos 32 caracteres aleatorios, guardarla solo en Secrets y nunca enviarla por chat, navegador público o repositorio.

Configurar en **Supabase > Edge Functions > Secrets**:

- `MP_PLATFORM_ACCESS_TOKEN`: Access Token de producción de la **cuenta integradora de Encontralo Ya**. No usar el token OAuth de ningún comercio.
- `MP_MARKETPLACE_REPORT_EMAIL`: correo de administración que recibirá el aviso del reporte (debe ser un buzón controlado por la plataforma).
- `MP_RECONCILIATION_ADMIN_KEY`: clave aleatoria privada para invocaciones administrativas desde Dashboard/Test en Sandbox; no es el Access Token de Mercado Pago.
- `MP_MARKETPLACE_REPORT_STRUCTURE_ID`: se completa con el ID devuelto por la acción `setup`.
- `MP_MARKETPLACE_REPORT_NOTIFIER_ID`: se completa con el ID devuelto por la acción `setup`.

Las variables de Supabase `SUPABASE_URL`, `SUPABASE_ANON_KEY` y `SUPABASE_SERVICE_ROLE_KEY` son las habituales del runtime; no agregarlas al repositorio.

## Consultar el estado de configuración (sin modificar nada)

Desde Dashboard > Edge Functions > `mp-marketplace-reconciliation` > Test, mantener POST, agregar el encabezado `x-reconciliation-admin-key` con el valor de `MP_RECONCILIATION_ADMIN_KEY` y enviar el cuerpo siguiente. El gateway sigue requiriendo su clave pública de proyecto en `Authorization`/`apikey`.

```json
{ "action": "status" }
```

Devuelve únicamente indicadores booleanos para los cuatro secretos requeridos y una lista de los que faltan. Nunca devuelve sus valores ni realiza llamadas a Mercado Pago. Usalo antes de `setup`.

La acción `setup` crea solamente los recursos cuyos IDs todavía no estén configurados. Si Mercado Pago crea la estructura pero falla el notificador, la respuesta `partial_setup` devuelve el `structure_id`: guardalo como `MP_MARKETPLACE_REPORT_STRUCTURE_ID` y volvé a ejecutar `setup`. En el segundo intento se creará únicamente el notificador faltante. Si ambos IDs ya existen, `setup` no crea recursos adicionales.

## Flujo de configuración inicial (una sola vez)

Desde Dashboard > Edge Functions > `mp-marketplace-reconciliation` > Test, mantener POST, agregar el encabezado `x-reconciliation-admin-key` con el valor de `MP_RECONCILIATION_ADMIN_KEY` y enviar el cuerpo siguiente. El gateway sigue requiriendo su clave pública de proyecto en `Authorization`/`apikey`.

```json
{ "action": "setup" }
```

La acción crea en Mercado Pago una estructura de reporte con las columnas de pago, vendedor, comisión Marketplace y neto recibido, y un notificador de correo dirigido a `MP_MARKETPLACE_REPORT_EMAIL`. Devuelve `structure_id` y `notifier_id`. Guardá esos dos IDs como los secretos indicados arriba. Si devuelve `partial_setup`, guardá el ID disponible y repetí `setup` para completar solo el recurso faltante; no borres ni reemplaces IDs existentes.

## Solicitar el reporte para un pedido

Enviar un período que cubra la fecha de aprobación del pago. Ejemplo para el pedido de prueba #14 (UUID conocido en el registro de trabajo):

```json
{
  "action": "create_statement",
  "order_id": "2c71b4ad-d711-4225-8c65-e0ec2d46f3dd",
  "date_start": "2026-12-06T00:00:00-03:00",
  "date_end": "2026-12-07T00:00:00-03:00"
}
```

La respuesta devuelve `statement_id`. Mercado Pago puede tardar unos minutos en generar el archivo.

## Consultar y conciliar

Cuando Mercado Pago informe que el reporte está disponible, invocar:

```json
{
  "action": "reconcile",
  "order_id": "2c71b4ad-d711-4225-8c65-e0ec2d46f3dd",
  "statement_id": "ID_DEVUELTO_POR_CREATE_STATEMENT"
}
```

La función descarga el reporte JSON y busca el `PAYMENT` correspondiente. Antes de escribir, compara:

1. `PAYMENT` con el ID de pago guardado por el webhook.
2. `COLLECTOR` con el vendedor conectado al pedido.
3. `TRANSACTION_AMOUNT` con el importe del pago.
4. `MARKETPLACE_FEE_AMOUNT` con la comisión calculada por Encontralo Ya y guardada en `comisiones`.

Si todas las verificaciones coinciden, llama a la RPC transaccional `registrar_conciliacion_marketplace`, que actualiza en una sola transacción `pagos.datos_operativos` y `comisiones.estado/importe_cobrado`. Si hay diferencias, el endpoint devuelve un conflicto y deja la comisión sin marcar como cobrada.

## Despliegue

Este cambio se incorpora primero mediante una rama y un PR de revisión. No desplegar la función ni aplicar la migración en producción hasta verificar el token integrador, configurar los IDs del reporte y completar la prueba en un entorno aislado.
