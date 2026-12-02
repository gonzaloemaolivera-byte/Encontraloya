// Encontralo Ya — asistente-catalogo
// Endpoint de consulta pública y estrictamente de solo lectura.
// Usa únicamente SUPABASE_URL + SUPABASE_ANON_KEY; nunca service_role.
// No devuelve teléfono, dirección, contacto interno, propietario ni comisiones.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
import { cleanText, filterText, readBodyLimited } from "./search-utils.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
};

const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: cors });

const MAX_BODY = 2_048;
const MAX_RESULTS = 20;
const WINDOW_MS = 60_000;
const MAX_REQUESTS = 20;

// Límite en memoria por instancia: defensa básica, no sustituye un rate limit
// global en gateway/WAF. No se usa como control de autenticación.
const attempts = new Map<string, { started: number; count: number }>();

function allowed(key: string): boolean {
  const now = Date.now();
  const entry = attempts.get(key);
  if (!entry || now - entry.started >= WINDOW_MS) {
    attempts.set(key, { started: now, count: 1 });
    if (attempts.size > 2_000) {
      for (const [k, v] of attempts) {
        if (now - v.started >= WINDOW_MS) attempts.delete(k);
      }
    }
    return true;
  }
  entry.count += 1;
  return entry.count <= MAX_REQUESTS;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { ok: false, mensaje: "Método no permitido." });

  const contentType = (req.headers.get("content-type") || "").split(";")[0].trim().toLowerCase();
  if (contentType !== "application/json") {
    return reply(415, { ok: false, mensaje: "Se requiere una solicitud JSON." });
  }

  // Solo usamos la cabecera de IP que establece el proxy Cloudflare.
  // x-forwarded-for puede ser aportada/manipulada por el cliente.
  const ip = req.headers.get("cf-connecting-ip") || "unknown";
  if (!allowed(ip)) return reply(429, { ok: false, mensaje: "Demasiadas consultas. Probá nuevamente en un minuto." });

  let body: Record<string, unknown>;
  try {
    const raw = await readBodyLimited(req, MAX_BODY);
    if (raw === null) {
      return reply(413, { ok: false, mensaje: "Solicitud demasiado grande." });
    }
    body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error("invalid");
  } catch {
    return reply(400, { ok: false, mensaje: "Solicitud inválida." });
  }

  const termino = filterText(cleanText(body.termino, 80));
  const localidad = filterText(cleanText(body.localidad, 80));
  const categoria = filterText(cleanText(body.categoria, 80));
  const tipo = cleanText(body.tipo, 20).toLowerCase();

  if (!termino && !localidad && !categoria && !tipo) {
    return reply(400, { ok: false, mensaje: "Indicá qué buscás o en qué localidad." });
  }
  if (tipo && !["producto", "servicio"].includes(tipo)) {
    return reply(400, { ok: false, mensaje: "Tipo de búsqueda inválido." });
  }

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!url || !anonKey) {
    return reply(503, { ok: false, mensaje: "El catálogo todavía no está configurado." });
  }

  try {
    const db = createClient(url, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    let shopsQuery = db
      .from("comercios")
      .select("id,nombre,rubro,localidad,provincia,que_vende,cobertura_localidades,logo_url")
      .eq("estado_publicacion", "activo")
      .order("nombre", { ascending: true })
      .order("id", { ascending: true })
      .limit(MAX_RESULTS);

    // Un solo .or() para evitar que filtros OR repetidos se pisen en PostgREST.
    const shopOrGroups: string[] = [];
    if (termino) {
      shopOrGroups.push(
        `or(nombre.ilike.%${termino}%,rubro.ilike.%${termino}%,que_vende.ilike.%${termino}%)`,
      );
    }
    if (localidad) {
      shopOrGroups.push(
        `or(localidad.ilike.%${localidad}%,provincia.ilike.%${localidad}%,cobertura_localidades.ilike.%${localidad}%)`,
      );
    }
    if (shopOrGroups.length === 1) {
      shopsQuery = shopsQuery.or(shopOrGroups[0].slice(3, -1));
    } else if (shopOrGroups.length > 1) {
      shopsQuery = shopsQuery.or(`and(${shopOrGroups.join(",")})`);
    }
    if (categoria) shopsQuery = shopsQuery.ilike("rubro", `%${categoria}%`);

    let productsQuery = db
      .from("productos")
      .select(
        "id,nombre,descripcion,categoria,precio,moneda,tipo,imagen_url,comercio:comercios!inner(id,nombre,rubro,localidad,provincia,que_vende,cobertura_localidades,logo_url,estado_publicacion)",
      )
      .eq("disponible", true)
      .eq("comercio.estado_publicacion", "activo")
      .order("nombre", { ascending: true })
      .order("id", { ascending: true })
      .limit(MAX_RESULTS);

    if (termino) {
      productsQuery = productsQuery.or(
        `nombre.ilike.%${termino}%,descripcion.ilike.%${termino}%,categoria.ilike.%${termino}%`,
      );
    }
    // PostgREST no admite un .or() que mezcle columnas de la tabla base
    // y de la relación embebida. Para publicaciones, filtrar por localidad
    // del comercio asociado; la búsqueda de cobertura se resuelve en comercios.
    if (localidad) {
      productsQuery = productsQuery.ilike("comercio.localidad", `%${localidad}%`);
    }
    if (categoria) productsQuery = productsQuery.ilike("categoria", `%${categoria}%`);
    if (tipo) productsQuery = productsQuery.eq("tipo", tipo);

    const [shopsResult, productsResult] = await Promise.all([
      shopsQuery,
      productsQuery,
    ]);

    if (shopsResult.error || productsResult.error) {
      // No filtrar errores SQL ni detalles internos al cliente.
      return reply(500, { ok: false, mensaje: "No pudimos consultar el catálogo." });
    }

    // Segunda barrera: la respuesta solo contiene estas propiedades aunque
    // en el futuro se amplíen accidentalmente los SELECT de Supabase.
    const comercios = (shopsResult.data ?? []).map((row) => ({
      id: row.id,
      nombre: row.nombre,
      rubro: row.rubro,
      localidad: row.localidad,
      provincia: row.provincia,
      que_vende: row.que_vende,
      cobertura_localidades: row.cobertura_localidades,
      logo_url: row.logo_url,
    }));
    const publicaciones = (productsResult.data ?? []).map((row) => {
      const relatedValue = Array.isArray(row.comercio) ? row.comercio[0] : row.comercio;
      const related = relatedValue && typeof relatedValue === "object"
        ? relatedValue as Record<string, unknown>
        : {};
      return {
        id: row.id,
        nombre: row.nombre,
        descripcion: row.descripcion,
        categoria: row.categoria,
        precio: row.precio,
        moneda: row.moneda,
        tipo: row.tipo,
        imagen_url: row.imagen_url,
        comercio: {
          id: related.id,
          nombre: related.nombre,
          rubro: related.rubro,
          localidad: related.localidad,
          provincia: related.provincia,
          que_vende: related.que_vende,
          cobertura_localidades: related.cobertura_localidades,
          logo_url: related.logo_url,
        },
      };
    });

    return reply(200, {
      ok: true,
      comercios,
      publicaciones,
      limite_por_tipo: MAX_RESULTS,
      nota: "Los precios y la disponibilidad deben confirmarse con cada comercio.",
    });
  } catch {
    return reply(500, { ok: false, mensaje: "No pudimos consultar el catálogo." });
  }
});
