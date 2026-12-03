# Módulo de notificaciones de pedidos — fase 1

Esta fase agrega únicamente la estructura privada para registrar avisos. No envía correos ni WhatsApp y no modifica el circuito de compra, Mercado Pago, pagos, comisiones o estados de pedidos.

## Tabla `public.notificaciones_pedido`

- Una fila por aviso y destinatario.
- `clave_unica` evita encolar dos veces el mismo evento para el mismo destinatario/canal.
- `estado`, `intentos`, `proximo_intento_at`, `enviado_at` y `ultimo_error` permiten reintentos controlados y auditoría.
- RLS activado; acceso revocado a `anon` y `authenticated`; solo `service_role` puede operar la cola.
- Índices para procesar pendientes y consultar el historial por pedido.

## Próximas fases

1. Aplicar esta migración después de revisar el PR.
2. Elegir y configurar un proveedor de correo transaccional mediante secretos del servidor.
3. Crear un procesador autenticado que reclame avisos pendientes, envíe y marque resultado sin duplicar.
4. Integrar eventos de pedido y pago mediante inserciones idempotentes.
5. Probar en entorno controlado antes de habilitarlo para clientes.
6. Incorporar WhatsApp Business cuando exista una cuenta oficial y consentimiento de destinatarios.

Nunca incluir tokens de checkout, credenciales ni datos de pago en el contenido de los avisos.
