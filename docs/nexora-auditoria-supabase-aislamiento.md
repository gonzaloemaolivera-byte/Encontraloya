# Auditoría de aislamiento de datos — NEXORA AI

Fecha: 2026-12-15  
Alcance: inspección de solo lectura del módulo Amor Propio en Supabase. No se modificaron tablas, políticas, funciones ni datos.

## Resultado principal

- Se identificaron 28 tablas del módulo `ap_` en el esquema público.
- Las 28 tienen Row Level Security (RLS) activado.
- Las 28 tienen políticas RLS asociadas.
- Las políticas revisadas vinculan el `comercio_id` con un registro de `comercios` cuyo `propietario_id` coincide con `auth.uid()`.
- Las funciones `ap_` inspeccionadas usan `SECURITY INVOKER`; no se identificaron funciones del módulo con `SECURITY DEFINER`.
- Las funciones `ap_` revisadas contienen una comprobación de propiedad del comercio antes de operar.
- Las vistas `ap_panel_inicio`, `ap_agenda_detalle` y `ap_clientas_seguimiento` tienen `security_invoker=true`. Las relaciones consultadas conservan el filtro por `comercio_id`.

## Riesgo pendiente para convertirlo en producto

La aplicación actual todavía identifica el comercio mediante un UUID fijo en el frontend. Aunque las políticas de base de datos verifican que el usuario autenticado sea propietario del comercio, una instalación multiempresa debe resolver el comercio autorizado desde la identidad autenticada y no confiar en un identificador fijo o enviado libremente por el navegador.

## Hallazgos generales del proyecto Supabase

El asesor de seguridad también informó advertencias en otros objetos del proyecto, incluyendo funciones privilegiadas del marketplace y tablas sin políticas. No se deben corregir en bloque como parte de este trabajo: el proyecto Supabase también sostiene Encontralo Ya y esos objetos requieren una auditoría separada, individual y con análisis de impacto.

## Próximos pasos seguros

1. Crear un entorno de prueba independiente y datos ficticios.
2. Diseñar el vínculo usuario–comercio para NEXORA AI, sin tocar el comercio de Verónica.
3. Preparar una copia de desarrollo de la interfaz que obtenga el comercio autorizado desde la sesión.
4. Probar con dos usuarios y dos comercios ficticios: cada uno debe leer y modificar únicamente sus propios datos.
5. Revisar altas, recuperación de acceso, cierre de sesión y vistas antes de cualquier piloto comercial.

## Regla de protección

La aplicación de producción de Amor Propio y los datos de Verónica permanecen intactos. Esta auditoría no autoriza cambios en producción.
