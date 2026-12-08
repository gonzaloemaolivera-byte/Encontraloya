# Encontralo Ya

Plataforma argentina que conecta compradores con comercios, profesionales, servicios e inmuebles.

**Propuesta de valor:** una sola plataforma para encontrar productos, profesionales y servicios de toda Argentina.

## Funcionalidades del proyecto

- Catálogo de productos y comercios.
- Publicaciones de profesionales y servicios.
- Sección de inmuebles para venta y alquiler.
- Contacto y seguimiento de pedidos/solicitudes.
- Paneles para comercios y administración.
- Integración con Mercado Pago y flujo de checkout.
- Comisión de plataforma prevista para el lanzamiento: **2%**, sujeta a la configuración vigente y a la validación del circuito de liquidación.
- Experiencias adaptadas a dispositivos móviles y preparación para instalación como aplicación web (PWA).

## Estado técnico y límites conocidos

Este repositorio contiene funcionalidades en distintas etapas de desarrollo. Los cambios en ramas y pull requests no deben considerarse publicados en el sitio productivo hasta que hayan sido revisados, integrados y desplegados.

En particular:

- La conciliación de comisiones con reportes oficiales de Mercado Pago continúa en etapa de prueba; no debe afirmarse que está validada de punta a punta.
- Algunas mejoras de seguridad, administración, mensajería y experiencia móvil permanecen en pull requests de revisión.
- La disponibilidad, los precios, los pagos y las liquidaciones deben confirmarse mediante los sistemas y registros correspondientes.
- No se deben compartir tokens, claves privadas ni credenciales en el repositorio.

## Entorno publicado

Sitio de prueba/publicación actualmente utilizado para revisión:
https://genuine-nasturtium-f4db10.netlify.app/

La URL puede cambiar al configurar un dominio propio.

## Información para desarrollo

Antes de desplegar cambios:

1. Revisar el pull request y sus pruebas.
2. Confirmar que las migraciones se ejecutaron únicamente en el entorno previsto.
3. Verificar los flujos de autenticación, publicaciones, pedidos y pagos.
4. No aplicar cambios a producción sin autorización expresa y una validación previa.

## Mensaje de la plataforma

“Una idea que conecta compradores y comercios”.

La disponibilidad y los precios deben ser confirmados por cada comercio.
