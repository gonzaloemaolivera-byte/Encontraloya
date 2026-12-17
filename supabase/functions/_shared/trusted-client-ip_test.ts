import { trustedClientIp } from "./trusted-client-ip.ts";

Deno.test("acepta la IP del encabezado perimetral", () => {
  const req = new Request("https://example.test", {
    headers: { "cf-connecting-ip": "203.0.113.10" },
  });
  if (trustedClientIp(req) !== "203.0.113.10") throw new Error("No leyó la IP confiable");
});

Deno.test("no confía en encabezados alternativos controlables por el cliente", () => {
  const req = new Request("https://example.test", {
    headers: {
      "x-forwarded-for": "198.51.100.22",
      "x-real-ip": "198.51.100.23",
    },
  });
  if (trustedClientIp(req) !== null) throw new Error("Aceptó una IP de encabezado no confiable");
});

Deno.test("rechaza valores múltiples o malformados", () => {
  const req = new Request("https://example.test", {
    headers: { "cf-connecting-ip": "203.0.113.10, 198.51.100.2" },
  });
  if (trustedClientIp(req) !== null) throw new Error("Aceptó un valor ambiguo");
});
