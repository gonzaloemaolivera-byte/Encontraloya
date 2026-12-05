import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const source = await readFile(
  new URL("../supabase/functions/asistente-catalogo/index.ts", import.meta.url),
  "utf8",
);

test("el buscador solo acepta POST y responde OPTIONS para CORS", () => {
  assert.match(source, /req\.method === "OPTIONS"/);
  assert.match(source, /req\.method !== "POST"/);
});

test("el catálogo limita resultados y exige publicaciones activas", () => {
  assert.match(source, /params\.set\("disponible", "eq\.true"\)/);
  assert.match(source, /params\.set\("comercio\.estado_publicacion", "eq\.activo"\)/);
  assert.match(source, /params\.set\("limit", "10"\)/);
});

test("los tipos y operaciones están restringidos", () => {
  assert.match(source, /\["producto", "servicio", "inmueble"\]/);
  assert.match(source, /\["venta", "alquiler"\]/);
});

test("una búsqueda de servicios aplica el filtro exacto tipo=servicio", () => {
  assert.match(source, /if \(tipo === "producto" \|\| tipo === "servicio"\)\s*\{\s*params\.set\("tipo", `eq\.\$\{tipo\}`\);/);
  assert.match(source, /tipo != null && !\["producto", "servicio", "inmueble"\]\.includes\(String\(tipo\)\)/);
});

test("el filtro por rubro valida el texto antes de consultar", () => {
  assert.match(source, /const rubro = body\?\.rubro == null \? null : textoSeguro\(body\.rubro, 80\)/);
  assert.match(source, /if \(body\?\.rubro != null && !rubro\)/);
  assert.ok(source.includes('params.set("comercio.rubro", `ilike.*${rubro}*`)'));
});

test("el código postal admite CPA o cuatro dígitos, normaliza y filtra el comercio", () => {
  assert.match(source, /function codigoPostalSeguro\(value: unknown\)/);
  assert.match(source, /replace\(\/\\s\+\/g, ""\)\.toUpperCase\(\)/);
  assert.match(source, /\^\(\\d\{4\}\|\[A-Z\]\\d\{4\}\[A-Z\]\{3\}\)\$/);
  assert.match(source, /if \(body\?\.codigo_postal != null && !codigoPostal\)/);
  assert.ok(source.includes('params.set("comercio.codigo_postal", `eq.${codigoPostal}`)'));
  assert.match(source, /código postal debe ser de 4 números o un CPA argentino completo/);
});

test("los campos seleccionados no exponen datos privados ni service_role", () => {
  const productFields = source.match(/const PRODUCT_FIELDS = \[([\s\S]*?)\]\.join\(", ?"\);/)?.[1] ?? "";
  const commerceFields = source.match(/const COMMERCE_FIELDS =\s*\n\s*"([^"]+)"/)?.[1] ?? "";
  assert.ok(productFields.length > 0, "falta la lista explícita de campos de productos");
  assert.ok(commerceFields.length > 0, "falta la lista explícita de campos de comercios");
  const selectedFields = productFields + "," + commerceFields;
  for (const privateField of ["telefono", "direccion", "contacto", "propietario_id", "porcentaje_comision", "service_role"]) {
    assert.doesNotMatch(selectedFields, new RegExp(`\\\\b${privateField}\\\\b`, "i"));
  }
  assert.match(source, /SUPABASE_ANON_KEY/);
  assert.doesNotMatch(source, /SUPABASE_SERVICE_ROLE_KEY/);
});

test("si falla la consulta, no presenta resultados como confirmados", () => {
  assert.match(source, /No pudimos verificar el catálogo/);
  assert.match(source, /No hay resultados confirmados/);
});

const panelSource = await readFile(
  new URL("../panel-comercio.html", import.meta.url),
  "utf8",
);
const publicPageSource = await readFile(
  new URL("../index.html", import.meta.url),
  "utf8",
);

test("el panel carga, valida y guarda el código postal con la sesión del comercio", () => {
  assert.match(panelSource, /comercio\.codigo_postal \|\| ""/);
  assert.match(panelSource, /!raw \|\| \/\^\[0-9\]\{4\}\$\//);
  assert.match(panelSource, /\^\[A-Z\]\[0-9\]\{4\}\[A-Z\]\{3\}\$/);
  assert.match(panelSource, /Authorization: `Bearer \${session.access_token}`/);
  assert.match(panelSource, /JSON\.stringify\(\{ codigo_postal: raw \|\| null \}\)/);
});

test("la ficha pública carga el código postal y solo lo muestra si fue informado", () => {
  assert.match(publicPageSource, /localidad,provincia,codigo_postal/);
  assert.match(publicPageSource, /business\?\.codigo_postal/);
  assert.match(publicPageSource, /Código postal:<\/strong>/);
  assert.match(publicPageSource, /escapeHTML\(business\.codigo_postal\)/);
});
