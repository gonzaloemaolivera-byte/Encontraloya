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

## Hallazgos de la revisión de las funciones antiguas (PR #8)

Estos hallazgos son de lectura del código de la rama `mp-circuito-seguro`; no prueban qué versión está desplegada actualmente.

1. **Vencimiento del código de seguimiento:** `crear-pedido` guarda el hash del código con vencimiento de 60 minutos. La RPC `consultar_estado_pedido` también exige que ese mismo registro no haya vencido. Por lo tanto, el comprador podría perder acceso al seguimiento después de una hora, aunque el pedido siga en curso. Solución: separar la autorización breve para iniciar el checkout del código de seguimiento del pedido, o diseñar vencimientos distintos y explícitos.
2. **Pagos duplicados para un mismo pedido:** el webhook usa idempotencia por ID de pago, lo cual protege reintentos de la misma notificación. No alcanza por sí solo para impedir que dos pagos distintos queden aprobados para un mismo pedido. Hace falta una protección atómica por pedido y una política para pagos adicionales.
3. **Reintentos de creación de pedidos:** la función crea un pedido antes de guardar el token privado. Si falla el guardado del token, el pedido ya existe. La respuesta avisa que no se debe reenviar, pero el circuito debe permitir recuperar la autorización o identificar el pedido sin duplicarlo.
4. **Límites de entrada y abuso:** la función de creación de pedido no limita el tamaño del cuerpo antes de parsearlo. La huella de IP usa cabeceras de proxy alternativas; antes de confiar en ellas debe verificarse cuáles son controladas por la infraestructura. El rate limit de instancia no reemplaza un límite global.
5. **Webhook:** valida firma y consulta el pago a Mercado Pago, y comprueba vendedor, referencia, moneda, entorno e importe. Falta completar pruebas de replay/orden de eventos, concurrencia, dos pagos aprobados para un pedido y consistencia entre comisión calculada y comisión efectivamente aplicada.
6. **Desconexión OAuth:** `main` ya tiene una función autenticada que elimina los tokens guardados y actualiza el estado local. Antes de describirla como revocación completa, hay que verificar si también revoca el permiso en Mercado Pago o si solo elimina las credenciales locales.

## Condiciones para recuperar las funciones

1. Crear el pedido en servidor, recalculando precios, cantidades, comercio y comisión desde datos confiables; no aceptar totales del navegador.
2. Emitir un token aleatorio de al menos 256 bits, guardar únicamente su hash y asociarlo al pedido. Separar la duración de autorización del checkout y la duración del seguimiento.
3. Exigir `pedido_id + checkout_token` al crear/reutilizar la preferencia.
4. Verificar comercio conectado, identidad de vendedor, moneda ARS, importe, entorno TEST/PROD y comisión del lado servidor.
5. Procesar el webhook solo después de validar la firma y consultar el pago directamente a Mercado Pago; verificar vendedor, referencia, importe y moneda.
6. Hacer idempotentes las notificaciones y garantizar que solo un pago aprobado pueda liquidar un pedido; definir el tratamiento de cobros duplicados.
7. No confirmar un pedido por el simple retorno del navegador.
8. Probar aprobados, pendientes, rechazados, cancelados, reembolsos, duplicados, tokens inválidos/vencidos, eventos repetidos/fuera de orden y cuentas de vendedor/comprador de prueba.

## Revisión adicional: RPC de pedidos y preferencia

La lectura de `20261128230000_comisiones_flexibles_por_comercio.sql` confirma que el repositorio establece el **2% como comisión general**: actualiza `configuracion_plataforma` a `2.00`, y `obtener_comision_plataforma()` usa `0.02` como fallback. La migración histórica anterior insertaba 5% solo cuando no existía la fila; la migración posterior la actualiza a 2%. Además, el creador del pedido toma la tarifa personalizada del comercio cuando existe y, si no, la general. Por eso el código de la RPC versionada sí refleja la decisión de 2% como valor general, aunque un comercio pueda tener una tarifa personalizada. **El valor actualmente desplegado en Supabase todavía debe verificarse con una consulta de solo lectura.** La documentación antigua del README que dice “5% actual” está desactualizada y debe corregirse antes de activar el flujo.

La RPC `crear_pedido_marketplace` recalcula en servidor los precios y subtotales a partir de los productos disponibles del comercio, exige moneda ARS y calcula/guarda la comisión; no confía en el total enviado por el navegador. Esto es una base correcta. Antes de recuperarla, falta comprobar reglas de stock, duplicados de un mismo producto en el carrito, estado/publicación del comercio y consistencia con el esquema desplegado.

La función antigua `mp-create-preference` vuelve a leer pedido, productos, comercio conectado y comisión guardada, y envía `marketplace_fee` con el importe de comisión del pedido. Sin embargo:
- No envía una clave de idempotencia a Mercado Pago; dos solicitudes concurrentes pueden crear dos preferencias antes de que el registro local permita reutilizar una.
- La reutilización de preferencia depende de una lectura previa y una escritura posterior, no de una reserva atómica.
- El detalle de cada producto se representa como una línea con cantidad 1 y subtotal como precio unitario, agregando la cantidad al título. El total puede coincidir, pero debe probarse la presentación y el desglose que ve el comprador.
- El webhook compara el importe total cobrado, pero no verifica todavía que la comisión realmente aplicada por Mercado Pago coincida con la comisión guardada para el pedido.

## Requisitos adicionales antes de recuperar el webhook

La protección debe ser transaccional en la base de datos: una restricción o RPC atómica debe asegurar que un pedido solo pueda tener un pago aprobado. Si llega un segundo ID de pago aprobado, debe quedar en revisión/duplicado y no volver a confirmar ni liquidar la comisión; se debe definir un procedimiento seguro de devolución o intervención manual. La idempotencia por ID de pago sigue siendo necesaria, pero no resuelve ese caso.

También debe verificarse la comisión aplicada con el dato que Mercado Pago devuelve al consultar el pago, cuando corresponda para el producto/API usado. No se debe marcar la comisión como cobrada basándose únicamente en el importe calculado localmente.

## Protección de esquema preparada en esta rama

Se agregó `20261202200000_checkout_lifetimes_y_pago_unico.sql` (no aplicada):

- Agrega `checkout_expira_at` y `seguimiento_expira_at` sin borrar la columna anterior. Copia el vencimiento existente a la nueva columna de seguimiento para conservar el comportamiento de los registros ya creados.
- Reemplaza `consultar_estado_pedido` para validar el vencimiento de seguimiento, independiente del checkout.
- Crea un índice único parcial que impide más de un pago Mercado Pago con estado `aprobado` por pedido. Si ya existen pedidos con dos aprobados, la migración aborta y exige revisión previa; no elimina ni cambia pagos.

**Importante:** el índice es una última barrera atómica, no reemplaza el manejo de duplicados en el webhook. La función recuperada deberá capturar el conflicto de unicidad de un segundo pago aprobado, conservar sus datos con un estado de revisión (por ejemplo, `duplicado_revision`) y responder 200 al proveedor después de registrar el incidente, sin confirmar de nuevo el pedido ni cobrar otra comisión. No debe marcarse un segundo pago como aprobado ni sobrescribirse el pago ganador.

- Al completar un pedido, el trigger existente de reseñas extiende ahora también `seguimiento_expira_at` a 90 días, manteniendo compatibilidad con las funciones de reseñas que todavía leen `expira_at`.

La función nueva `crear-pedido` deberá guardar explícitamente ambos vencimientos (checkout breve y seguimiento más largo). `mp-create-preference` deberá validar solo `checkout_expira_at`. La consulta de seguimiento ya usa `seguimiento_expira_at` con compatibilidad temporal para registros previos. Hasta que esas funciones se adapten, el cambio de esquema por sí solo no completa el flujo.

## Primera función recuperada: `crear-pedido`

Se incorporó `supabase/functions/crear-pedido/index.ts` a esta rama, adaptada al esquema de vencimientos separado:

- Conserva la validación de comercio, comprador, productos y cantidades; la RPC sigue siendo la autoridad para recalcular precios y comisión desde la base de datos.
- Limita el cuerpo JSON a 32 KiB y exige `Content-Type: application/json`.
- Sólo utiliza `cf-connecting-ip` como huella perimetral; no confía en `x-forwarded-for` ni `x-real-ip` que puedan llegar desde el cliente.
- Emite un secreto aleatorio de 256 bits, almacena únicamente su SHA-256 y devuelve el secreto al comprador.
- Fija vencimiento de checkout a 60 minutos y seguimiento a 90 días, manteniendo `expira_at` como compatibilidad con el trigger de reseñas existente.
- Si el pedido se crea pero falla el guardado del token, devuelve el identificador del pedido y advierte que no debe repetirse el checkout automáticamente.

**Pendiente antes de aprobar:** probar la función en entorno local/staging; verificar que el runtime inyecte alguna de las variables de clave soportadas; confirmar el header de IP confiable en el gateway real; y resolver la recuperación administrativa de pedidos creados cuando falle la inserción del token. La huella de rate-limit queda omitida si falta `CHECKOUT_RATE_SALT` o el header perimetral, por lo que esa limitación debe resolverse con rate limiting global antes de producción.

## Límites de esta revisión

La inspección del repositorio no demuestra qué funciones o migraciones están desplegadas actualmente en Supabase. Eso requiere una verificación separada de solo lectura antes de planificar cualquier despliegue.

Esta rama no autoriza aplicar migraciones, cambiar secretos, conectar/desconectar cuentas, fusionar a `main` ni publicar funciones.


## Segunda función recuperada: `mp-create-preference`

Se incorporó `supabase/functions/mp-create-preference/index.ts` a esta rama, todavía sin desplegar:

- Valida `pedido_id + checkout_token` contra el hash privado y exige que no haya vencido `checkout_expira_at` (con compatibilidad temporal para tokens antiguos que sólo tienen `expira_at`).
- Comprueba que el pedido siga pendiente, que el importe sea positivo en ARS, que no exista ya un pago aprobado y que la conexión OAuth corresponda al mismo vendedor.
- Renueva el token OAuth cifrado cuando corresponde y exige que la renovación conserve el mismo entorno TEST/PROD.
- Usa la comisión ya guardada para ese pedido; no calcula ni aplica un porcentaje fijo en esta función.
- Envía a Mercado Pago una clave estable `X-Idempotency-Key` derivada del ID del pedido, de modo que los reintentos del mismo checkout puedan reutilizar la operación. La API de preferencias también tiene un ejemplo oficial de uso de esa cabecera en el SDK de Mercado Pago.
- Configura el vencimiento de la preferencia para que no supere el plazo de autorización del checkout y guarda la referencia/preferencia para reutilizarla.

**Pendiente de prueba:** verificar en cuentas TEST que el endpoint de preferencias acepte la cabecera de idempotencia en el flujo OAuth usado, que el enlace devuelto corresponda al entorno del vendedor y que la preferencia no sobreviva al vencimiento del checkout. La idempotencia externa reduce duplicados ante reintentos, pero no sustituye la revisión transaccional de los pagos ni el webhook. El código aún debe pasar revisión y pruebas en un entorno aislado antes de desplegarse.


## Tercera parte recuperada: webhook Mercado Pago

Se añadió `supabase/functions/mp-payment-webhook/index.ts` a esta rama, junto con la RPC transaccional de la migración `20261202210000_webhook_pago_atomico.sql`.

El webhook:
- Acepta sólo POST JSON y limita el tamaño del cuerpo.
- Valida `x-signature` y `x-request-id` con HMAC-SHA256 usando `MP_WEBHOOK_SECRET`, construyendo el manifiesto con `data.id` en minúsculas.
- Consulta el pago directamente a la API de Mercado Pago con la credencial OAuth del vendedor; no confía en el estado que trae el navegador ni en el cuerpo de la notificación para decidir si se cobró.
- Verifica vendedor/collector, comercio, pedido, moneda ARS, importe, importe pagado y entorno TEST/producción.
- Pasa a la RPC el importe de `marketplace_fee` devuelto por Mercado Pago. La RPC lo compara con la comisión guardada para ese pedido; si falta o no coincide, registra el pago como `en_disputa` y no confirma el pedido ni marca la comisión como cobrada.
- Reconoce `in_mediation` como `en_disputa`. Los eventos `partially_refunded`, si el proveedor los devuelve, también se derivan a revisión: el reembolso parcial requiere consultar el detalle de devoluciones y no se calcula ni revierte automáticamente en esta versión.
- Envía el evento a `registrar_pago_mercado_pago_seguro`, que bloquea el pedido dentro de una transacción y serializa notificaciones concurrentes.
- Si aparece un segundo ID de pago aprobado para el mismo pedido, guarda el registro como `duplicado_revision` y devuelve 200 sólo después de que la RPC confirmó el guardado; no vuelve a confirmar el pedido ni vuelve a marcar la comisión como cobrada.
- Conserva estados aprobados y reembolsados ante notificaciones viejas; un reembolso/contracargo del primer pago revierte la comisión registrada, incluso si el pago había pasado previamente por `en_disputa`.

La migración agrega, si faltan, los campos de referencia/idempotencia/confirmación usados por el panel y el checkout, y crea índices únicos para evitar repetir un ID de pago o una clave de idempotencia. Antes de crear los índices, aborta si detecta duplicados históricos.

**Pendiente de validación obligatoria:** el repositorio no contiene una definición canónica completa de la tabla `pagos` ni demuestra el esquema actualmente desplegado. Por eso, aunque la migración usa `ADD COLUMN IF NOT EXISTS`, debe contrastarse en lectura contra Supabase y ejecutarse en una base de pruebas descartable antes de aprobarla. También hay que probar con cuentas TEST la firma real, renovaciones OAuth, reintentos, notificaciones fuera de orden, pagos distintos para un pedido, reembolsos y contracargos. No se ha desplegado ni aplicado nada.


### Matriz de pruebas obligatoria del webhook (aún no ejecutada)

| Caso | Resultado esperado |
|---|---|
| Firma inválida o ausente | 401; no se consulta ni registra el pago |
| Notificación repetida del mismo ID | Actualización idempotente; una sola fila lógica |
| Pago pendiente que luego pasa a aprobado | Se confirma el pedido una sola vez y se registra la comisión guardada |
| Dos IDs distintos, ambos aprobados | El segundo queda `duplicado_revision`; pedido y comisión no se vuelven a confirmar |
| Segundo pago que primero llegó pendiente y luego aprobado | También queda `duplicado_revision` |
| Notificación vieja pendiente/rechazada después de aprobado | El pago sigue aprobado |
| Notificación vieja aprobada después de reembolso/contracargo | El pago sigue reembolsado |
| Reembolso del pago original | Pedido reembolsado y comisión revertida una sola vez |
| Pago aprobado que pasa a `en_disputa` y luego se reembolsa/contracarga | Pedido reembolsado y comisión revertida una sola vez |
| Vendedor, comercio, importe, moneda o entorno no coincidente | No se confirma el pedido; se registra el error para reintento/revisión |

## Auditoría de esquema Supabase (solo lectura, 2026-12-02)

Se inspeccionó el proyecto real `egvchkzktjaitskcqlnr` en estado `ACTIVE_HEALTHY`, sin ejecutar DDL ni modificar filas.

Hallazgos confirmados:
- `pedidos`, `pagos`, `comisiones`, `conexiones_mercado_pago`, `mercado_pago_tokens_privado` y `checkout_tokens_privado` existen.
- Las columnas usadas por la RPC y el webhook coinciden con el esquema actual, incluidos `access_token_enc`, `refresh_token_enc`, `expires_at`, `live_mode`, `referencia_externa`, `idempotencia`, `fecha_confirmacion` y `datos_operativos`.
- `pagos` ya tiene índices únicos para `idempotencia` y `(proveedor, referencia_externa)`; la migración se corrigió para no crear índices redundantes.
- La restricción `pagos_estado_check` original no permitía `duplicado_revision` ni `duplicado_reembolsado`. La migración del PR ahora amplía explícitamente esa restricción antes de usar esos estados.
- La base no tenía pedidos con más de un pago Mercado Pago aprobado al momento de la consulta.
- El valor actual de `configuracion_plataforma.porcentaje_comision` es 2. La revisión no lo modificó.
- `checkout_tokens_privado` ya existe con RLS habilitado; las nuevas columnas de vencimiento se incorporan de forma compatible.
- La función de seguimiento existente todavía valida `expira_at`; la migración nueva cambia la validación a `seguimiento_expira_at` con fallback compatible y mantiene la extensión para reseñas.

- Comprobaciones adicionales: 10 pedidos y 10 comisiones; ningún pedido sin comisión ni comisión huérfana.
- Hay 8 tokens privados, todos con hash y vencimiento actual; 9 pagos: 1 Mercado Pago aprobado, 3 Mercado Pago pendientes y 5 pagos manuales pendientes.
- No hay pagos Mercado Pago sin referencia externa.
- Los estados actuales de pedidos y comisiones están permitidos por sus restricciones CHECK.
- La codificación AES-GCM/Base64URL del webhook coincide con la usada por el OAuth callback existente en `main`.

Corrección estática adicional:
- La migración `20261202200000_checkout_lifetimes_y_pago_unico.sql` tenía un fragmento SQL duplicado después de `COMMIT`. Se eliminó en esta rama. No se ejecutó la migración.


La corrección de la restricción y la eliminación de índices redundantes quedaron únicamente en la rama del PR. No se aplicó ninguna migración en Supabase.

No hay un motor PostgreSQL ni runtime Deno disponible en esta sesión para ejecutar la migración o las funciones. La revisión de esquema fue real y de solo lectura, y se hizo una corrección estática de SQL, pero la validación de sintaxis/ejecución sigue pendiente. Por eso, el código queda preparado para pruebas aisladas, no certificado como ejecutable ni listo para producción.


## Divergencia de ramas detectada (2026-12-02)

La rama `main` avanzó 3 commits desde la base de esta revisión y añadió por separado un archivo con el mismo nombre `supabase/migrations/20261202210000_webhook_pago_atomico.sql`. La versión de `main` es anterior y no incluye todas las protecciones de la versión revisada aquí. GitHub informa que la PR no es fusionable en este momento (`mergeable: false`).

No se intentó fusionar, sobrescribir ni modificar `main`. Antes de integrar habrá que resolver explícitamente el conflicto de ese archivo y volver a revisar la diferencia completa contra el `main` actualizado.

## Verificación adicional de Supabase (solo lectura, 2026-12-02)

Se volvió a consultar el esquema y el historial de migraciones del proyecto activo, sin ejecutar DDL ni modificar datos.

- La tabla `checkout_tokens_privado` en producción todavía tiene únicamente las columnas `pedido_id`, `token_hash`, `expira_at` y `creado_at`. Por lo tanto, las columnas `checkout_expira_at` y `seguimiento_expira_at` que requieren las funciones recuperadas aún dependen de la migración `20261202200000_checkout_lifetimes_y_pago_unico.sql`.
- La tabla `pagos` ya tiene `referencia_externa`, `idempotencia`, `fecha_confirmacion`, `actualizado_at` y `datos_operativos`.
- El historial de migraciones consultado no contiene todavía las tres migraciones nuevas de esta revisión.
- Supabase informa funciones Edge activas para `crear-pedido`, `mp-create-preference` y `mp-payment-webhook`. La consulta de metadatos no demuestra que su código desplegado coincida con esta rama; no se descargó ni modificó su código.

**Orden obligatorio si se autoriza una futura activación:** primero validar y aplicar las migraciones en staging/entorno descartable; luego desplegar las funciones compatibles como conjunto coordinado. No desplegar estas funciones contra el esquema actual sin la migración de vencimientos.

El asesor de seguridad de Supabase también reporta advertencias preexistentes en otras RPC/tablas del proyecto. No se cambiaron permisos ni políticas como parte de esta revisión; requieren una auditoría separada para no ampliar el alcance ni alterar accidentalmente los flujos existentes.


## Corrección de revisión: comisión aplicada y estados de disputa (2026-12-02)

Se actualizó esta rama del PR #59, sin tocar `main` ni Supabase:

- El webhook ahora transmite a la RPC el `marketplace_fee` que devuelve la consulta del pago a Mercado Pago.
- Antes de confirmar por primera vez un pago, la RPC exige que esa comisión exista y coincida (tolerancia de ARS 0,01) con `comisiones.importe_comision`. Si falta o difiere, guarda el pago como `en_disputa`; no confirma el pedido ni liquida la comisión.
- El estado `in_mediation` se conserva como `en_disputa`, sin revertir automáticamente la comisión.
- Un eventual `partially_refunded` se deriva a revisión. No se automatiza la reversión parcial: primero hay que consultar el recurso de devoluciones y definir el cálculo proporcional de comisión, para evitar registrar importes incorrectos.

Esta corrección es una revisión estática de código. Sigue pendiente ejecutar Deno/PostgreSQL, probar respuestas reales de Mercado Pago en TEST y validar la semántica del campo `marketplace_fee` con un pago real de prueba antes de habilitarla.


## Refuerzo adicional: pagos aprobados que quedan en revisión (2026-12-02)

La RPC ahora considera como posible cobro previo tanto un pago `aprobado` como uno `en_disputa` al evaluar si puede aprobar otro ID de pago para el mismo pedido. Esto cubre, entre otros, el caso en que Mercado Pago informa un pago aprobado pero la comisión aplicada falta o no coincide con la comisión guardada: el primer cobro queda en revisión y un segundo pago no debe confirmar el pedido ni liquidar otra comisión mientras el incidente siga sin resolver.

Caso agregado a la matriz de pruebas: **pago A aprobado por Mercado Pago, pero guardado localmente como `en_disputa` por diferencia de `marketplace_fee`; luego llega el pago B aprobado para el mismo pedido**. Resultado esperado: B queda `duplicado_revision`; no se confirma el pedido ni se liquida la comisión por B. Esta protección es una corrección estática pendiente de ejecución en PostgreSQL y de prueba con pagos TEST; no está desplegada.


## Resultado de validación automática Deno (2026-12-02)

La ejecución de GitHub Actions [run #6](https://github.com/gonzaloemaolivera-byte/Encontraloya/actions/runs/46805541842) terminó correctamente. `deno check --no-lock` pasó para las tres funciones: `crear-pedido`, `mp-create-preference` y `mp-payment-webhook`. La primera ejecución había detectado errores de tipado en las dos funciones Mercado Pago; se corrigió la anotación del cliente Supabase en esta rama y la segunda ejecución pasó.

Este resultado valida el chequeo estático TypeScript/Deno, **no** valida la ejecución de SQL, las migraciones PostgreSQL, las respuestas reales de Mercado Pago ni el flujo end-to-end con pagos TEST. Esas pruebas siguen pendientes y no se realizó ningún despliegue.


## Corrección adicional: reembolso después de una disputa (2026-12-02)

La revisión detectó que un pago podía pasar de `aprobado` a `en_disputa` (por mediación de Mercado Pago o por una diferencia de comisión) y luego recibir un evento definitivo `refunded` o `charged_back`. La versión anterior de la RPC solo revertía pedido y comisión si el estado inmediatamente anterior era `aprobado`, por lo que ese camino podía dejar una comisión cobrada sin revertir.

Se corrigió la condición en esta rama para ejecutar la reversión cuando el estado anterior sea `aprobado` **o** `en_disputa`. La operación sigue siendo idempotente: una vez guardado como `reembolsado`, una notificación repetida no vuelve a aplicar la transición. Pendiente validar en PostgreSQL y con eventos de prueba TEST; no se aplicó en Supabase.


## Reembolso de pagos en disputa sin revertir ventas ajenas (2026-12-02)

Se detectó una interacción peligrosa entre dos reglas: los pagos aprobados tardíos se retienen como `en_disputa` cuando el pedido ya no está pendiente, y los reembolsos posteriores a `en_disputa` podían cambiar el pedido a `reembolsado` y revertir la comisión aunque el pedido hubiera sido confirmado por efectivo u otra vía.

La RPC ahora conserva dos indicadores en `pagos.datos_operativos`: `pedido_confirmado_por_este_pago` y `comision_cobrada_por_este_pago`. Se establecen cuando ese ID de Mercado Pago es el que realmente confirma el pedido y liquida la comisión. Si posteriormente el pago entra en disputa y luego se reembolsa/contracarga, solo revierte esas entidades cuando los indicadores confirman que este pago las había aplicado. Un cobro tardío, duplicado o que nunca superó la revisión de comisión puede quedar registrado como reembolsado sin cambiar el pedido original ni su comisión.

También se evita que una notificación repetida de aprobado convierta nuevamente en disputa un pago que ya había confirmado correctamente el pedido y la comisión.

Casos obligatorios para PostgreSQL/TEST:
1. Pago A confirma pedido pendiente y comisión; luego pasa a disputa y se reembolsa: pedido reembolsado y comisión revertida.
2. Pedido confirmado por efectivo; llega pago MP tardío A, queda en disputa; A se reembolsa: pedido sigue confirmado y comisión de la venta original no se toca.
3. Pago A queda en disputa por diferencia de `marketplace_fee` y nunca confirma pedido/comisión; A se reembolsa: no se cambia el pedido ni se marca la comisión como revertida por A.
4. Pago A en mediación desde pendiente, sin aprobación previa, luego reembolsado: no debe tratarse como una venta confirmada por A.
5. Repetir el evento aprobado después de una aprobación válida: permanece aprobado, sin degradarse a disputa.

La corrección está solo en la rama del PR. No se aplicó a Supabase ni se desplegó. La ejecución PostgreSQL y los eventos TEST siguen pendientes.


## Auditoría de conciliación de comisiones (2026-12-02, solo lectura)

Se contrastó la lógica nueva del webhook con las funciones y estados reales de comisiones en Supabase:

- La función existente `confirmar_pago_efectivo_comercio` cambia una comisión de `pendiente` a `devengada` cuando el comercio confirma el efectivo. No aumenta `importe_cobrado`; el panel de ganancias interpreta `pendiente` y `devengada` como importes todavía no acreditados.
- El webhook de Mercado Pago propuesto usa `cobrada` y asigna `importe_cobrado = importe_comision` únicamente cuando el pago queda aprobado y supera las validaciones, incluida la coincidencia de `marketplace_fee`.
- La restricción real de `comisiones.estado` permite `pendiente`, `devengada`, `cobrada`, `liquidada` y `revertida`; `importe_cobrado` tiene una restricción de no negatividad. Por tanto, los estados escritos por la RPC son compatibles con el CHECK existente.
- En la consulta de solo lectura del 2026-12-02 había 10 comisiones: 9 `pendiente` y 1 `devengada`; ninguna figuraba como `cobrada` o `revertida`. Se observó un pedido confirmado con pago Mercado Pago aprobado cuya comisión estaba `devengada` y con `importe_cobrado = 0`. No se modificó ese registro.

**Pendiente de conciliación manual antes de habilitar la nueva RPC:** verificar el origen del pago histórico aprobado cuya comisión sigue `devengada`. No convertirlo automáticamente a `cobrada` ni alterar el importe: primero comparar el pago real de Mercado Pago, su `marketplace_fee`, el historial de notificaciones y el estado de liquidación. La función de efectivo y la nueva RPC MP tienen semánticas distintas y no deben mezclarse.

La revisión fue de solo lectura. No se modificaron comisiones, pagos, pedidos, funciones ni configuración de producción.


## Matriz de pruebas controladas antes de habilitar (2026-12-02)

Estas pruebas deben ejecutarse en un proyecto Supabase aislado y con cuentas Mercado Pago TEST. No usar pedidos ni cuentas reales de producción. Preparar para cada caso un pedido nuevo, una comisión inicial `pendiente` y una conexión de vendedor TEST válida, salvo donde se indique otro estado inicial.

| Caso | Preparación / evento actual consultado a MP | Resultado esperado |
|---|---|---|
| A. Primer pago aprobado | Pedido `pendiente`; importe ARS correcto; `marketplace_fee` igual a comisión | Pago `aprobado`; pedido `confirmado`; comisión `cobrada`; `importe_cobrado = importe_comision`; ambos indicadores de aplicación en `true`. |
| B. Reintento de webhook | Repetir la notificación del mismo ID del caso A | Respuesta idempotente; un solo registro por ID; no duplicar comisión ni alterar el pedido. |
| C. Segundo cobro | Pedido ya confirmado por el primer ID; notificar un segundo ID aprobado | Segundo pago `duplicado_revision`; primer pago sigue aprobado; no volver a confirmar ni cobrar comisión. |
| D. Reembolso del pago original | Caso A; MP informa `refunded` o `charged_back` para el mismo ID | Pago `reembolsado`; pedido `reembolsado`; comisión `revertida` e `importe_cobrado = 0`. |
| E. Cobro tardío después de efectivo | Pedido ya confirmado por efectivo; comisión `devengada`; llega un ID MP aprobado con fee correcto | Pago MP `en_disputa`; pedido y comisión de efectivo permanecen intactos; indicadores de aplicación del ID MP quedan `false`. |
| F. Reembolso del cobro tardío | Continuación del caso E; MP informa reembolso para ese ID | El pago tardío queda `reembolsado`; no se cambia el pedido ni se revierte la comisión devengada del efectivo. |
| G. Comisión incorrecta | Pedido pendiente; MP informa aprobado pero `marketplace_fee` falta o difiere más de ARS 0,01 | Pago `en_disputa`; pedido sigue pendiente; comisión sigue pendiente y sin importe cobrado. |
| H. Disputa y contracargo | Caso A; primero MP informa `in_mediation`, luego `charged_back` | En mediación: pago `en_disputa`, sin reversión prematura. Contracargo confirmado: pago `reembolsado`, pedido `reembolsado`, comisión revertida una sola vez. |
| I. Reembolso parcial | Caso A; MP informa `partially_refunded` | Pago `en_disputa`; no calcular ni ejecutar reversión parcial hasta consultar y conciliar el detalle de devoluciones. |

### Evidencia que debe guardarse por cada prueba
- ID de pedido e ID de pago TEST, sin publicar tokens ni credenciales.
- Estado consultado directamente en la API de Mercado Pago, importe, moneda, `marketplace_fee` y `live_mode`.
- Respuesta de la RPC y estados finales de `pedidos`, `pagos` y `comisiones`.
- Confirmación de que repetir el mismo evento no duplica registros ni importes.

### Criterio de aprobación
No habilitar ni desplegar hasta que todos los casos aplicables pasen, la migración se ejecute en una base de ensayo PostgreSQL compatible, y el Deno check se complete sobre el HEAD exacto de la PR. Los casos de reembolso parcial y conciliación manual deben quedar explícitamente fuera de automatización hasta contar con datos suficientes.


## Verificación de permisos del trigger de seguimiento (2026-12-02, solo lectura)

Se consultó el catálogo de PostgreSQL y los privilegios efectivos del proyecto activo, sin ejecutar cambios:

- El trigger `trg_extender_token_seguimiento_para_resena` está habilitado en `public.pedidos` (modo `O`, fires on origin).
- Su función actual `public.extender_token_seguimiento_para_resena()` pertenece a `postgres`, es `SECURITY INVOKER` y fija `search_path = ''`.
- En producción, `service_role` tiene privilegios efectivos `SELECT` y `UPDATE` sobre `checkout_tokens_privado`; `anon` y `authenticated` no tienen `SELECT`. La función de trigger no concede acceso directo a esos roles.
- La versión de la función que está actualmente desplegada solo extiende `expira_at`. La versión propuesta en esta rama extiende tanto `expira_at` como `seguimiento_expira_at`, conservando compatibilidad con las funciones de reseñas antiguas.

**Evaluación:** no se observa un bloqueo de permisos para las rutas privilegiadas que actualizan pedidos mediante `service_role` o funciones `SECURITY DEFINER` propiedad de `postgres`. El trigger no necesita ser llamado directamente por el cliente; revocar EXECUTE a `PUBLIC`, `anon` y `authenticated` no impide que PostgreSQL ejecute un trigger ya creado.

**Límite:** esta comprobación no ejecuta una transición real a `completado`, ni demuestra todos los caminos de escritura de la aplicación. La extensión del vencimiento deberá verificarse en una base aislada con un pedido de prueba y un token sintético. No se modificaron permisos, funciones, triggers, tokens ni pedidos de producción.


## Revisión estática del contrato entre Edge Functions y RPC (2026-12-02)

Se compararon los campos enviados por las tres funciones con las columnas y argumentos usados por las migraciones de checkout/webhook:

- `crear-pedido` inserta `token_hash`, `expira_at`, `checkout_expira_at` y `seguimiento_expira_at`; los nombres coinciden con la tabla y la migración de vencimientos.
- `mp-create-preference` consulta `checkout_expira_at` con compatibilidad a `expira_at`, y envía `marketplace_fee` al crear la preferencia.
- `mp-payment-webhook` consulta el pago a Mercado Pago, valida moneda, entorno e importe, y envía a `registrar_pago_mercado_pago_seguro(p_evento)` los campos `pedido_id`, `comercio_id`, `payment_id`, `seller_id`, `payment_status`, `importe`, `moneda`, `live_mode`, `marketplace_fee`, `fecha_aprobacion` y `datos_operativos`. La RPC consume esos mismos nombres.
- La función también registra en `datos_operativos` la evidencia de la notificación y los importes recibidos para facilitar conciliación.

**Resultado:** no se encontró una discrepancia nominal entre el payload del webhook y los argumentos leídos por la RPC, ni entre los nombres de columnas de vencimiento escritos y consultados por las funciones. Esta es una revisión estática del código fuente; no ejecuta la RPC ni prueba tipos, permisos, transacciones o respuestas reales de Mercado Pago. La validación SQL aislada y la matriz de nueve escenarios continúan pendientes.


## Verificación de la función SHA-256 usada por el token (2026-12-02)

Se realizó una consulta estrictamente de lectura sobre producción, sin modificar datos ni esquema, para comprobar que PostgreSQL 17.11 resuelve `pg_catalog.sha256(bytea)` y que la expresión exacta usada por la migración produce el SHA-256 estándar esperado para el vector de prueba `abc` (`ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad`). La expresión normaliza el token con `lower()` antes de calcular el hash, igual que el flujo de validación SQL.

**Resultado:** la función existe en el servidor real y el vector de prueba coincide. Esto reduce el riesgo de incompatibilidad de la función hash; no prueba todavía la ejecución completa de la migración ni el ciclo de vida de un pedido sintético. La consulta fue de solo lectura.
