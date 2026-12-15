# Catálogo de comercios asociados — propuesta técnica

## Objetivo

Preparar Encontralo Ya para comercializar productos aportados por comercios proveedores, sin exigir stock propio y sin alterar el circuito actual de publicaciones, pedidos ni pagos.

## Alcance de esta etapa

Esta rama documenta el diseño y los criterios de implementación. No modifica la base de datos, las funciones de pago ni los datos existentes.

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
