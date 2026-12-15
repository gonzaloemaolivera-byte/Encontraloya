# NEXORA AI — auditoría inicial de Amor Propio

Fecha: 15/12/2026

## Objetivo
Convertir la solución de gestión usada por Amor Propio en una plantilla reutilizable para otros negocios, sin modificar la instalación productiva de Verónica ni copiar datos de sus clientas.

## Hallazgos verificados en `amor-propio.html`
- La pantalla es una aplicación web móvil con acceso mediante Supabase Auth.
- La interfaz actual contiene tres secciones activas: Inicio, Agenda y Clientas.
- El panel consulta vistas y tablas con prefijo `ap_` y usa una función RPC para registrar turnos.
- El código contiene una constante fija `COMERCIO` con el identificador del comercio Amor Propio.
- El código apunta directamente al proyecto Supabase actualmente configurado para la aplicación.
- El panel muestra Belleza, Ropa, Caja y Configuración como próximas etapas; no deben ofrecerse como funciones ya terminadas.
- La sesión se conserva en el navegador mediante localStorage.

## Riesgos antes de ofrecerlo a otro comercio
1. No reutilizar el identificador fijo de Amor Propio para otro cliente.
2. No copiar ni exportar registros de clientas, turnos, teléfonos, notas o credenciales.
3. No conectar una nueva instalación a producción hasta definir y probar aislamiento de datos.
4. Revisar las políticas RLS, vistas y funciones RPC para confirmar que cada usuario solo acceda a su comercio.
5. Revisar el almacenamiento de sesión y el cierre de sesión antes de una implementación comercial.

## Próximo trabajo técnico
- Separar la configuración del comercio de la interfaz.
- Resolver el comercio autorizado desde la sesión autenticada en el servidor/base de datos, nunca confiar en un ID editable desde el navegador.
- Crear un entorno de prueba independiente con datos ficticios.
- Probar dos cuentas de prueba y verificar que ninguna pueda leer o modificar datos de la otra.
- Solo después preparar una implementación piloto para un nuevo negocio.

## Regla de protección
La instalación de Amor Propio que usa Verónica permanece intacta. Esta auditoría es documentación de desarrollo y no cambia su sistema ni sus datos.
