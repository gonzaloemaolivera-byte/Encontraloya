import { cleanText, filterText, readBodyLimited } from "./search-utils.ts";

Deno.test("cleanText rechaza tipos no textuales y recorta longitud", () => {
  if (cleanText(123, 10) !== "") throw new Error("debe rechazar números");
  if (cleanText("  hola  ", 10) !== "hola") throw new Error("debe recortar espacios");
  if (cleanText("abcdefgh", 4) !== "abcd") throw new Error("debe limitar longitud");
});

Deno.test("cleanText elimina caracteres de control", () => {
  if (cleanText("a\\u0000b\\u001fc", 20) !== "abc") throw new Error("debe quitar controles");
});

Deno.test("filterText elimina sintaxis PostgREST y conserva texto español", () => {
  const result = filterText("  rodillo, pintura (látex) % OR  ");
  if (result !== "rodillo pintura látex OR") {
    throw new Error("resultado inesperado: " + result);
  }
});

Deno.test("filterText conserva letras acentuadas, números y guiones", () => {
  if (filterText("José 123 zona-oeste") !== "José 123 zona-oeste") {
    throw new Error("no debe perder caracteres válidos");
  }
});

Deno.test("readBodyLimited acepta un cuerpo dentro del límite", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    body: JSON.stringify({ termino: "rodillo" }),
  });
  const result = await readBodyLimited(request, 100);
  if (result !== '{"termino":"rodillo"}') throw new Error("no leyó el cuerpo correctamente");
});

Deno.test("readBodyLimited rechaza un cuerpo mayor al límite", async () => {
  const request = new Request("https://example.test", {
    method: "POST",
    body: "x".repeat(100),
  });
  const result = await readBodyLimited(request, 20);
  if (result !== null) throw new Error("debió rechazar el cuerpo grande");
});
