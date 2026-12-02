// Encontralo Ya — crear-pedido
// Crea el pedido con precios y comisión calculados por la RPC de servidor.
// Emite un token aleatorio de 256 bits: el hash queda privado en Supabase.
// El vencimiento de checkout (60 min) es independiente del seguimiento (90 días).

const SUPABASE_URL =
  Deno.env.get("SUPABASE_URL") ?? Deno.env.get("SUPABASE") ?? "";
const SERVICE_KEY = (() => {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try {
    const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}");
    return typeof secretKeys.default === "string" ? secretKeys.default : "";
  } catch {
    return "";
  }
})();

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "apikey, authorization, content-type, x-client-info, prefer",
  "Access-Control-Max-Age": "86400",
  "Cache-Control": "no-store",
};

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json; charset=utf-8" },
  });
}

function hex(bytes: Uint8Array): string {
  return Array.from(bytes).map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return hex(new Uint8Array(digest));
}

function validUuid(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
}

// Sólo se toma el encabezado que agrega la infraestructura perimetral de Cloudflare.
// No se confía en x-forwarded-for/x-real-ip enviados por el cliente.
async function fingerprint(req: Request): Promise<string | null> {
  const trustedIp = req.headers.get("cf-connecting-ip")?.trim();
  if (!trustedIp || trustedIp.length > 64) return null;
  const salt = Deno.env.get("CHECKOUT_RATE_SALT");
  if (!salt) {
    console.error("CHECKOUT_RATE_SALT no está configurado; se omite huella de rate-limit.");
    return null;
  }
  return await sha256(trustedIp + "|" + salt);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  if (req.method !== "POST") return json(405, { ok: false, mensaje: "Método no permitido." });

  const contentType = req.headers.get("content-type") || "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return json(415, { ok: false, mensaje: "El formato de la solicitud no es válido." });
  }

  const declaredLength = Number(req.headers.get("content-length") || "0");
  if (declaredLength > 32_768) {
    return json(413, { ok: false, mensaje: "La solicitud es demasiado grande." });
  }

  let rawBody = "";
  try {
    rawBody = await req.text();
    if (new TextEncoder().encode(rawBody).length > 32_768) {
      return json(413, { ok: false, mensaje: "La solicitud es demasiado grande." });
    }
  } catch {
    return json(400, { ok: false, mensaje: "No pudimos leer la solicitud." });
  }

  let body: Record<string, unknown>;
  try {
    const parsed = JSON.parse(rawBody);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return json(400, { ok: false, mensaje: "Solicitud inválida." });
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return json(400, { ok: false, mensaje: "El contenido JSON no es válido." });
  }

  // Campo trampa: responder genéricamente para no revelar validaciones a bots.
  if (typeof body.website === "string" && body.website.trim() !== "") {
    return json(200, { ok: true, mensaje: "Solicitud recibida." });
  }

  const comercioId = typeof body.comercio_id === "string" ? body.comercio_id.trim() : "";
  const nombre = typeof body.comprador_nombre === "string" ? body.comprador_nombre.trim() : "";
  const email = typeof body.comprador_email === "string" ? body.comprador_email.trim() : "";
  const telefono = typeof body.comprador_telefono === "string" ? body.comprador_telefono.trim() : "";
  const direccion = typeof body.direccion_entrega === "string" ? body.direccion_entrega.trim() : "";
  const notas = typeof body.notas === "string" ? body.notas.trim() : "";
  const items = body.items;

  if (!validUuid(comercioId)) return json(400, { ok: false, mensaje: "Comercio inválido." });
  if (nombre.length < 2 || nombre.length > 120) return json(400, { ok: false, mensaje: "Ingresá tu nombre." });
  if (telefono.length < 8 || telefono.length > 30) return json(400, { ok: false, mensaje: "Ingresá un teléfono válido." });
  if (email.length > 160 || (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) {
    return json(400, { ok: false, mensaje: "Revisá el correo electrónico." });
  }
  if (direccion.length > 300 || notas.length > 1000) {
    return json(400, { ok: false, mensaje: "Algún dato supera el largo permitido." });
  }
  if (!Array.isArray(items) || items.length < 1 || items.length > 30) {
    return json(400, { ok: false, mensaje: "El carrito debe tener entre 1 y 30 productos." });
  }

  const normalized = items.map((item: unknown) => {
    const value = item && typeof item === "object" ? item as Record<string, unknown> : {};
    return {
      producto_id: typeof value.producto_id === "string" ? value.producto_id : "",
      cantidad: Number(value.cantidad),
    };
  });

  if (normalized.some((item) =>
    !validUuid(item.producto_id) ||
    !Number.isFinite(item.cantidad) ||
    item.cantidad <= 0 ||
    item.cantidad > 999
  )) {
    return json(400, { ok: false, mensaje: "Revisá los productos y cantidades del carrito." });
  }

  if (!SUPABASE_URL || !SERVICE_KEY) {
    console.error("Faltan variables de entorno de Supabase para crear pedidos.");
    return json(503, { ok: false, mensaje: "El sistema de pedidos todavía no está disponible." });
  }

  try {
    const rpcResponse = await fetch(`${SUPABASE_URL}/rest/v1/rpc/crear_pedido_marketplace`, {
      method: "POST",
      headers: {
        apikey: SERVICE_KEY,
        Authorization: `Bearer ${SERVICE_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        p_comercio_id: comercioId,
        p_items: normalized,
        p_comprador_nombre: nombre,
        p_comprador_email: email || null,
        p_comprador_telefono: telefono,
        p_direccion_entrega: direccion || null,
        p_notas: notas || null,
        p_huella: await fingerprint(req),
      }),
    });

    const data = await rpcResponse.json().catch(() => null);
    if (!rpcResponse.ok) {
      const message = typeof data?.message === "string" ? data.message : "";
      console.error("RPC crear_pedido_marketplace:", rpcResponse.status, message);
      if (/Demasiados intentos/i.test(message)) {
        return json(429, { ok: false, mensaje: "Recibimos varios intentos desde esta conexión. Esperá unos minutos y volvé a intentar." });
      }
      if (/no está disponible|requiere consultar precio|pesos argentinos|cantidad|pedido|nombre|teléfono|comercio|comisión|correo|dirección|notas|producto/i.test(message)) {
        return json(400, { ok: false, mensaje: message });
      }
      return json(500, { ok: false, mensaje: "No pudimos registrar el pedido. Intentá nuevamente." });
    }

    if (!data?.ok || !data?.pedido_id || !validUuid(String(data.pedido_id))) {
      console.error("La RPC no devolvió un pedido válido.");
      return json(500, { ok: false, mensaje: "No se recibió confirmación del pedido." });
    }

    const checkoutToken = hex(crypto.getRandomValues(new Uint8Array(32)));
    const tokenHash = await sha256(checkoutToken);
    const now = Date.now();
    const checkoutExpires = new Date(now + 60 * 60 * 1000).toISOString();
    const trackingExpires = new Date(now + 90 * 24 * 60 * 60 * 1000).toISOString();

    const tokenResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/checkout_tokens_privado?on_conflict=pedido_id`,
      {
        method: "POST",
        headers: {
          apikey: SERVICE_KEY,
          Authorization: `Bearer ${SERVICE_KEY}`,
          "Content-Type": "application/json",
          Prefer: "resolution=merge-duplicates,return=minimal",
        },
        body: JSON.stringify({
          pedido_id: data.pedido_id,
          token_hash: tokenHash,
          expira_at: trackingExpires,
          checkout_expira_at: checkoutExpires,
          seguimiento_expira_at: trackingExpires,
        }),
      },
    );

    if (!tokenResponse.ok) {
      const detail = await tokenResponse.text().catch(() => "");
      console.error("Pedido creado pero no se pudo guardar el token privado:", tokenResponse.status, detail.slice(0, 500));
      // No reintentar automáticamente: la RPC ya creó el pedido y un nuevo intento
      // podría duplicarlo. La recuperación debe hacerse desde administración.
      return json(503, {
        ok: false,
        pedido_registrado: true,
        pedido_id: data.pedido_id,
        mensaje: "El pedido quedó registrado, pero no pudimos habilitar su acceso seguro. Contactá al comercio antes de volver a intentarlo.",
      });
    }

    return json(200, { ...data, checkout_token: checkoutToken });
  } catch (error) {
    console.error("Error inesperado al crear pedido:", error);
    return json(500, { ok: false, mensaje: "No pudimos registrar el pedido. Intentá nuevamente." });
  }
});
