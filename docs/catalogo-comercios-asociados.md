# Catálogo de comercios asociados — propuesta técnica

## Objetivo

Preparar Encontralo Ya para comercializar productos aportados por comercios proveedores, sin exigir stock propio y sin alterar el circuito actual de publicaciones, pedidos ni pagos.

## Alcance de esta etapa

Esta rama documenta el diseño y los criterios de implementación. No modifica la base de datos, las funciones de pago ni los datos existentes.

## Hallazgos de la revisión de Supabase (solo lectura)

- `public.productos` contiene los datos públicos del producto (nombre, descripción, categoría, precio, moneda, disponibilidad e imágenes) y tiene RLS habilitado.
- La política pública permite leer productos asociados a comercios activos. La política de propietarios permite administrar productos vinculados a comercios cuyo `propietario_id` coincide con el usuario autenticado.
- `public.comercios` también tiene RLS habilitado; el propietario se identifica mediante `propietario_id`.
- La tabla pública de productos no tiene hoy un campo de costo mayorista. No agregar ese dato allí: la lectura pública de la fila podría exponerlo, ya que RLS controla filas y no oculta columnas individuales.
- Existe un esquema `private` con tablas protegidas por RLS. En la inspección actual, `anon`, `authenticated` y `service_role` no tienen privilegio USAGE sobre ese esquema; solo `postgres` lo tiene. No asumir que el frontend ni las Edge Functions pueden consultarlo directamente.
- La revisión fue de solo lectura: no se alteraron tablas, políticas, datos, pagos ni pedidos.

### Decisión técnica preliminar

Mantener `public.productos` exclusivamente para los datos que puede consumir el catálogo público. Guardar costo de proveedor, margen y condiciones privadas en una estructura separada dentro de un esquema no expuesto, con acceso administrativo explícito y validado en backend. Antes de crearla hay que definir cómo se identifica de forma segura al administrador y qué mecanismo backend autorizado leerá/escribirá esos datos. No conceder acceso al esquema privado a roles públicos por comodidad.

## Modelo comercial

Cada publicación asociada debe distinguir:

- **Comercio proveedor:** quién tiene y entrega el producto.
- **Precio de proveedor:** dato privado, visible solo para administración autorizada.
- **Precio de venta:** importe visible para el comprador.
- **Margen bruto estimado:** precio de venta menos precio de proveedor; no equivale a ganancia neta.
- **Stock y disponibilidad:** estado confirmado por el proveedor y fecha de última confirmación.
- **Modalidad de entrega:** retiro, entrega del proveedor o envío coordinado; solo mostrar opciones confirmadas.
- **Estado de abastecimiento:** pendiente de confirmar, confirmado, reservado, agotado.

## Reglas de privacidad y seguridad

1. Nunca enviar precio de proveedor ni margen privado al catálogo público, al comprador ni al panel de otro comercio.
2. El comercio proveedor solo puede ver y administrar sus propios datos y pedidos asignados.
3. El precio final y la disponibilidad deben confirmarse antes de aceptar el pedido.
4. No marcar un producto como disponible si el proveedor no lo confirmó.
5. No activar cobros, comisiones ni split nuevos en esta etapa.
6. No cambiar ni eliminar comercios, productos, usuarios, pedidos o pagos existentes.

## Flujo de operación propuesto

1. Administración incorpora un comercio proveedor con autorización.
2. Se cargan productos con precio proveedor, precio público, stock y condiciones de entrega.
3. El comprador consulta o realiza un pedido según el flujo habilitado.
4. Antes de confirmar, se valida disponibilidad, precio y entrega con el proveedor.
5. El proveedor prepara y entrega; el pedido conserva trazabilidad.
6. Administración registra el margen estimado y concilia el resultado real.

## Implementación por etapas

### Etapa A — revisión de esquema y permisos
- Inspeccionar tablas, RPC, RLS y Edge Functions actuales.
- Definir si el vínculo proveedor-publicación requiere tabla nueva o campos adicionales.
- Diseñar permisos RLS para datos privados de costos y márgenes.
- No ejecutar migraciones hasta revisar compatibilidad y plan de reversión.

### Etapa B — panel administrativo
- Alta y edición de proveedor.
- Carga de costo privado, precio público, disponibilidad y entrega.
- Vista de margen bruto estimado solo para administración autorizada.

### Etapa C — experiencia pública y pedidos
- Mostrar únicamente precio público y disponibilidad confirmada.
- Identificar internamente al proveedor responsable.
- Incorporar estados de validación y abastecimiento sin romper pedidos existentes.

### Etapa D — pruebas
- Probar con datos de prueba y un proveedor piloto autorizado.
- Verificar aislamiento de costos entre comprador, comercio y administración.
- Probar pedidos, cancelaciones, falta de stock y cambios de precio.
- No desplegar a producción hasta completar pruebas y aprobación.

## Criterios de aceptación

- Un comprador nunca puede consultar el costo mayorista ni el margen.
- Un comercio no puede ver costos ni pedidos privados de otro comercio.
- La tienda puede mostrar productos de distintos proveedores.
- Un producto sin disponibilidad confirmada no se presenta como disponible.
- El flujo de pedidos y Mercado Pago existente permanece sin cambios hasta una etapa de integración revisada y aprobada.


## Revisión del mecanismo administrativo existente (solo lectura)

La base real ya contiene el control centralizado `private.usuario_es_admin_encontralo_ya()`. La función es `SECURITY DEFINER`, tiene `search_path` vacío y no concede ejecución directa a `anon` ni a `authenticated`. Las operaciones administrativas públicas existentes (`listar_comercios_administracion()`, `administrar_estado_comercio(...)` y `emitir_codigo_reclamo_administracion(...)`) son también `SECURITY DEFINER`, tienen `search_path` vacío, permiten ejecución a `authenticated` y la deniegan a `anon`; la validación administrativa se realiza dentro de la función del servidor.

El control identifica administración mediante una cuenta de Supabase Auth con correo confirmado y una dirección autorizada codificada en la función privada. No existe en lo inspeccionado una tabla genérica de roles administrativos. La interfaz del panel llama a RPC administrativas, pero la autorización efectiva no depende de ocultar botones en el navegador: se verifica en PostgreSQL.

### Decisión para el módulo de costos

Reutilizar el mismo control centralizado del servidor en cualquier RPC administrativa nueva, en lugar de crear un segundo mecanismo de autorización o confiar en el frontend. Los costos y márgenes deben permanecer en tablas del esquema `private`; una futura RPC administrativa solo devolverá los campos necesarios tras validar la sesión y el control de administración. No dar `USAGE` del esquema `private` ni permisos de tabla a `anon` o `authenticated`.

Antes de implementar, revisar la definición exacta y las dependencias de la función de autorización, y definir si la cuenta administrativa actual debe seguir siendo la única autorizada o si se necesita un mecanismo formal para más administradores. No ampliar el acceso por defecto.

La comprobación de Supabase fue de solo lectura. Se verificó que las tres RPC administrativas indicadas existen en la base consultada y que sus permisos actuales permiten ejecución a `authenticated` pero no a `anon`; esto no significa que cualquier usuario autenticado pueda completar la operación, porque la comprobación de identidad administrativa está dentro de la función.


## Propuesta de estructura privada de abastecimiento (no aplicada)

Se agregó `supabase/proposals/abastecimiento-productos-privado.proposal.sql`. Está fuera de `supabase/migrations/` deliberadamente: es una propuesta para revisión y no debe ejecutarse ni desplegarse automáticamente.

La tabla propuesta `private.abastecimiento_productos` contempla un registro por producto para el MVP, con proveedor asociado opcional, costo y moneda privados, estado de disponibilidad, modalidad de entrega, costo de envío estimado, referencia y condiciones privadas, y fecha de última confirmación. Las claves foráneas usan `ON DELETE RESTRICT` para evitar que borrar accidentalmente un producto o comercio elimine registros de abastecimiento.

La tabla propuesta activa y fuerza RLS, no define políticas de acceso directo para roles de aplicación y revoca permisos de tabla a `PUBLIC`, `anon`, `authenticated` y `service_role`. El acceso futuro debe ser mediante RPC de servidor que validen `private.usuario_es_admin_encontralo_ya()`; todavía no se creó esa RPC ni se habilitó acceso desde el frontend.

Reglas de negocio del MVP: un solo proveedor por producto; estado inicial `por_confirmar`; nunca publicar como disponible sin confirmación reciente; el costo de envío y la moneda deben registrarse coherentemente; no calcular ni publicar margen hasta definir cómo se comparan monedas y costos de entrega. La propuesta no cambia datos existentes, pedidos, pagos, comisiones ni la tienda publicada.

### Pendientes antes de convertirla en migración

1. Confirmar si el MVP necesita permitir productos sin proveedor vinculado temporalmente.
2. Definir vigencia de una confirmación de stock y qué hacer al vencer.
3. Definir conversión de monedas y tratamiento de envío, impuestos y comisiones antes de llamar al margen "ganancia".
4. Diseñar RPC administrativas de alta, edición y lectura; comprobar denegación a anon y usuarios autenticados no administradores.
5. Probar en una base descartable y revisar el SQL antes de cualquier despliegue.


## Verificación de relaciones y autorización (15/12/2026)

Se confirmó directamente en la base de datos, mediante consultas de solo lectura:

- `public.productos.comercio_id` referencia `public.comercios.id` y actualmente permite `NULL`. La regla de borrado de esa relación existente es `ON DELETE SET NULL`.
- `public.productos.id` es la identidad estable de la publicación. La propuesta privada lo referencia con `ON DELETE RESTRICT` para impedir que una eliminación accidental borre el registro de costo asociado.
- `private.usuario_es_admin_encontralo_ya()` confirma que existe una sesión cuyo usuario tiene el correo confirmado y coincide con la cuenta administrativa autorizada en el servidor. Es `SECURITY DEFINER`, `STABLE` y tiene `search_path` vacío. No se concede ejecución directa a `anon` ni `authenticated`.
- Por lo tanto, las futuras operaciones de costos deben pasar por RPC de servidor `SECURITY DEFINER` con `search_path = ''`, que comprueben `auth.uid()` y reutilicen el helper administrativo. El navegador no debe recibir credenciales ni acceso directo a `private`.

### Alcance real de la propuesta SQL existente

La propuesta `supabase/proposals/abastecimiento-productos-privado.proposal.sql` queda fuera de `supabase/migrations/` y no se ejecutó. Su diseño actual representa el MVP de un solo proveedor por producto (`producto_id UNIQUE`), permite dejar el proveedor sin asignar temporalmente, exige registrar un costo positivo y deja la disponibilidad inicialmente en `por_confirmar`. No habilita acceso directo a la tabla para roles de aplicación.

La relación `productos.comercio_id` identifica al comercio que publica actualmente el producto; `proveedor_comercio_id` en la tabla privada representa quién abastece y entrega. Son conceptos distintos y no deben confundirse: un comercio puede publicar una oferta de otro proveedor solo si existe un acuerdo operativo confirmado.

### Decisiones que quedan pendientes antes de crear una migración

1. Mantener un solo proveedor por publicación para el piloto; si más adelante hace falta comparar proveedores, diseñar una tabla de ofertas múltiples sin romper el historial.
2. La tabla privada no debe aceptar servicios ni inmuebles: las RPC futuras deben validar que la publicación sea de tipo producto físico antes de registrar abastecimiento.
3. Definir vencimiento de confirmación de stock y qué estado mostrar cuando venza.
4. Definir el cálculo del margen solo después de acordar moneda, envío, impuestos, comisiones y otros costos. Hasta entonces mostrar internamente solo costo registrado y precio público, sin llamarlo ganancia.
5. Crear y probar RPC administrativas de lectura/escritura en un entorno de prueba; comprobar rechazo de `anon` y de usuarios autenticados que no sean administradores.
6. No aplicar el SQL ni fusionar el PR hasta completar las pruebas y recibir aprobación explícita.

Esta verificación no modificó tablas, funciones, políticas, datos, pedidos, pagos ni la tienda publicada.


## RPC administrativas propuestas para costos privados (15/12/2026)

Se agregó al archivo de propuesta SQL, todavía fuera de `supabase/migrations/`, un diseño de dos funciones:

- `public.admin_listar_abastecimiento_producto(p_producto_id)`: devuelve los datos privados de abastecimiento y los datos mínimos de referencia del producto, solo a la cuenta administrativa autorizada.
- `public.admin_guardar_abastecimiento_producto(...)`: crea o actualiza el registro privado. Valida sesión administrativa, existencia del producto físico (`tipo = 'producto'`), comercio proveedor si se informa, moneda, costo, estado, modalidad y coherencia del costo de envío.

Ambas funciones se proponen como `SECURITY DEFINER` con `search_path = ''`, referencias calificadas y comprobación del helper privado en cada llamada. Se revoca la ejecución a `anon` y se concede solo a `authenticated`; la sesión autenticada no basta por sí sola: la función vuelve a comprobar el administrador. La tabla privada sigue sin permisos directos para roles de aplicación.

La marca de última confirmación se actualiza cuando se confirma disponibilidad o falta de stock; pasar a `por_confirmar` o `pausado` conserva la última fecha conocida, en lugar de borrarla. La RPC no modifica `public.productos.disponible`, precios públicos, pedidos, pagos ni comisiones.

### Pruebas pendientes antes de cualquier migración

- Rechazo de llamadas anónimas y de usuarios autenticados no administradores.
- Lectura y escritura exitosa solo con la cuenta administrativa autorizada.
- Rechazo de servicios e inmuebles; solo `tipo = 'producto'`.
- Rechazo de lectura directa de la tabla privada por `anon` y `authenticated`.
- Confirmación de que ninguna consulta pública, pantalla de catálogo o respuesta de pedidos expone costo o condiciones privadas.
- Revisión de permisos efectivos del propietario de las funciones en un entorno de staging.

No se ejecutó SQL en Supabase ni se creó ninguna función o tabla real. La propuesta requiere revisión, pruebas aisladas y aprobación explícita antes de convertirse en migración.


## Plan de pruebas de seguridad (15/12/2026)

Se creó `supabase/proposals/tests/abastecimiento-privado-security-test-plan.md` con 15 casos de aceptación para visitante anónimo, usuario autenticado no administrador y cuenta administrativa. Incluye inspección de permisos efectivos, rechazo de servicios/inmuebles, validación de monedas/costos/envío, ausencia de datos privados en catálogo/pedidos y conservación de la última confirmación de stock.

La consulta a Supabase confirmó que actualmente solo está disponible la rama de base `main`; no se encontró un entorno aislado de desarrollo. No se creó una rama porque podría generar cargos, y no se ejecutaron pruebas ni DDL contra producción. El plan deja expresamente como condición de salida ejecutar los 15 casos en staging antes de construir la interfaz o aplicar una migración.


## Revisión estática adicional

En la revisión de la propuesta SQL se detectó y corrigió una validación incompleta: moneda de costo, estado y modalidad ahora rechazan explícitamente NULL; también se exige moneda de envío válida cuando se informa un costo de envío. La matriz S-11 del plan de pruebas se amplió para cubrir estos casos.

Punto pendiente obligatorio en staging: verificar el propietario efectivo de ambas funciones SECURITY DEFINER y su capacidad para acceder a la tabla con FORCE ROW LEVEL SECURITY. No se ejecutó SQL ni se alteró Supabase.


## Corrección del selector de proveedores (15/12/2026)

La vista previa usa `listar_comercios_reclamo_pruebas()`, que devuelve únicamente comercios sin propietario vinculado; no debe reutilizarse como fuente de proveedores. Se agregó la RPC separada `listar_comercios_proveedores_pruebas()` en `resenas-testing` y su propuesta SQL en `supabase/proposals/listar-comercios-proveedores-pruebas.proposal.sql`. La nueva RPC lista los comercios de prueba para el selector de proveedor, exige sesión y validación del helper administrador, usa `SECURITY DEFINER` con `search_path=''`, revoca ejecución a `public`, `anon` y `service_role`, y concede ejecución a `authenticated` (la función valida admin internamente).

El panel mantiene separada la lista de comercios sin cuenta usada para códigos de reclamo y carga los proveedores mediante la RPC nueva. En staging se verificó que la consulta sin identidad no devuelve filas y que, simulando la identidad de la cuenta administradora confirmada, devuelve los tres comercios ficticios existentes. No se alteraron registros ni producción.
