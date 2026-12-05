// Encontralo Ya — buscador público de catálogo para el asistente.
// Solo lectura. Usa la clave anon y respeta RLS; nunca usa service_role.
// No envía mensajes ni consulta pedidos, pagos o datos de compradores.

const SUPABASE_URL = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info",
  "Access-Control-Max-Age": "86400",
};

const PRODUCT_FIELDS = [
  "id", "nombre", "descripcion", "categoria", "precio", "moneda",
  "disponible", "tipo", "imagen_url", "imagenes_urls",
  "operacion_inmueble", "periodo_alquiler", "tipo_propiedad",
  "ambientes", "dormitorios", "banos", "superficie_total_m2",
  "superficie_cubierta_m2",
].join(",");

// Solo se devuelven datos públicos de identificación del comercio.
// No incluir teléfono, dirección, contacto, propietario ni comisión.
const COMMERCE_FIELDS =
  "comercio:comercios!inner(id,nombre,rubro,localidad,provincia,codigo_postal,cobertura_localidades,logo_url)";

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json; charset=utf-8" },
  });
}

function textoSeguro(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const valueTrimmed = value.trim();
  if (!valueTrimmed || valueTrimmed.length > max) return null;
  if (!/^[\p{L}\p{N}\s.'-]+$/u.test(valueTrimmed)) return null;
  return valueTrimmed;
}

function codigoPostalSeguro(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const normalized = value.trim().replace(/\s+/g, "").toUpperCase();
  return /^(\d{4}|[A-Z]\d{4}[A-Z]{3})$/.test(normalized)
    ? normalized
    : null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  if (req.method !== "POST") return json(405, { ok: false, mensaje: "Método no permitido." });
  if (!SUPABASE_URL || !ANON_KEY) {
    return json(503, { ok: false, mensaje: "El catálogo no está configurado para consultas." });
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(400, { ok: false, mensaje: "Solicitud inválida." });
  }

  const termino = textoSeguro(body?.q, 120);
  const localidad = body?.localidad == null ? null : textoSeguro(body.localidad, 80);
  const provincia = body?.provincia == null ? null : textoSeguro(body.provincia, 80);
  const rubro = body?.rubro == null ? null : textoSeguro(body.rubro, 80);
  const codigoPostal = body?.codigo_postal == null ? null : codigoPostalSeguro(body.codigo_postal);
  const tipo = body?.tipo == null ? null : body.tipo;
  const operacion = body?.operacion == null ? null : body.operacion;

  if (body?.q != null && !termino) {
    return json(400, { ok: false, mensaje: "La búsqueda debe tener hasta 120 caracteres y no incluir operadores." });
  }
  if (body?.localidad != null && !localidad) {
    return json(400, { ok: false, mensaje: "La localidad no es válida." });
  }
  if (body?.provincia != null && !provincia) {
    return json(400, { ok: false, mensaje: "La provincia no es válida." });
  }
  if (body?.rubro != null && !rubro) {
    return json(400, { ok: false, mensaje: "El rubro no es válido." });
  }
  if (body?.codigo_postal != null && !codigoPostal) {
    return json(400, { ok: false, mensaje: "El código postal debe ser de 4 números o un CPA argentino completo." });
  }
  if (tipo != null && !["producto", "servicio", "inmueble"].includes(String(tipo))) {
    return json(400, { ok: false, mensaje: "El tipo de publicación no es válido." });
  }
  if (operacion != null && !["venta", "alquiler"].includes(String(operacion))) {
    return json(400, { ok: false, mensaje: "La operación inmobiliaria no es válida." });
  }
  if (!termino && !localidad && !provincia && !rubro && !codigoPostal && !tipo && !operacion) {
    return json(400, { ok: false, mensaje: "Indicá qué producto, servicio o inmueble querés encontrar." });
  }

  const params = new URLSearchParams();
  params.set("select", `${PRODUCT_FIELDS},${COMMERCE_FIELDS}`);
  params.set("disponible", "eq.true");
  params.set("comercio.estado_publicacion", "eq.activo");
  params.set("order", "created_at.desc");
  params.set("limit", "10");

  if (tipo === "producto" || tipo === "servicio") {
    params.set("tipo", `eq.${tipo}`);
  } else if (tipo === "inmueble") {
    params.set("or", "(operacion_inmueble.not.is.null,categoria.ilike.*inmueble*)");
  }
  if (operacion) params.set("operacion_inmueble", `eq.${operacion}`);
  if (localidad) params.set("comercio.localidad", `ilike.*${localidad}*`);
  if (provincia) params.set("comercio.provincia", `ilike.*${provincia}*`);
  if (rubro) params.set("comercio.rubro", `ilike.*${rubro}*`);
  if (codigoPostal) params.set("comercio.codigo_postal", `eq.${codigoPostal}`);

  if (termino) {
    const pattern = `*${termino}*`;
    const searchOr = `or(nombre.ilike.${pattern},descripcion.ilike.${pattern},categoria.ilike.${pattern})`;
    const existingOr = params.get("or");
    if (existingOr) {
      params.delete("or");
      params.set("and", `(or${existingOr},${searchOr})`);
    } else {
      params.set("or", `(nombre.ilike.${pattern},descripcion.ilike.${pattern},categoria.ilike.${pattern})`);
    }
  }

  try {
    const response = await fetch(
      `${SUPABASE_URL}/rest/v1/productos?${params.toString()}`,
      {
        method: "GET",
        headers: {
          apikey: ANON_KEY,
          Authorization: `Bearer ${ANON_KEY}`,
          Accept: "application/json",
        },
      },
    );

    if (!response.ok) {
      return json(502, { ok: false, mensaje: "No pudimos verificar el catálogo en este momento." });
    }

    const rows = await response.json();
    if (!Array.isArray(rows)) {
      return json(502, { ok: false, mensaje: "La respuesta del catálogo no fue válida." });
    }

    return json(200, {
      ok: true,
      consultado_en: new Date().toISOString(),
      cantidad: rows.length,
      resultados: rows,
      mensaje: rows.length
        ? "Resultados de publicaciones activas. El comercio debe confirmar precio y disponibilidad."
        : "No encontramos publicaciones que coincidan con esos filtros.",
    });
  } catch {
    return json(503, { ok: false, mensaje: "No pudimos verificar el catálogo. No hay resultados confirmados." });
  }
});
