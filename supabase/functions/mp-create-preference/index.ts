// Encontralo Ya — mp-create-preference
// Prepara Checkout Pro para un pedido existente. El token autoriza el checkout,
// no reemplaza la verificación del webhook ni confirma el pago.
//
// Requiere los secretos OAuth/MP ya documentados en la función:
// SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (o SUPABASE_SECRET_KEYS.default),
// MP_CLIENT_ID, MP_CLIENT_SECRET, MP_TOKEN_ENCRYPTION_KEY y SITE_URL.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
};
const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: cors });

function env(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing " + name);
  return value;
}
function serviceKey(): string {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}");
    return typeof keys.default === "string" ? keys.default : "";
  } catch {
    return "";
  }
}
const fromB64 = (value: string) => {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
  return Uint8Array.from(
    atob(normalized + "=".repeat((4 - normalized.length % 4) % 4)),
    (char) => char.charCodeAt(0),
  );
};
const toB64 = (bytes: Uint8Array) => {
  let value = "";
  for (const byte of bytes) value += String.fromCharCode(byte);
  return btoa(value).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
};
async function decrypt(value: string): Promise<string> {
  const [ivText, cipherText] = value.split(".");
  if (!ivText || !cipherText) throw new Error("Token cifrado inválido");
  const raw = fromB64(env("MP_TOKEN_ENCRYPTION_KEY"));
  if (raw.length !== 32) throw new Error("Clave de cifrado inválida");
  const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["decrypt"]);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: fromB64(ivText) },
    key,
    fromB64(cipherText),
  );
  return new TextDecoder().decode(plain);
}
async function encrypt(value: string): Promise<string> {
  const raw = fromB64(env("MP_TOKEN_ENCRYPTION_KEY"));
  if (raw.length !== 32) throw new Error("Clave de cifrado inválida");
  const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv },
    key,
    new TextEncoder().encode(value),
  );
  return toB64(iv) + "." + toB64(new Uint8Array(cipher));
}
async function sellerToken(admin: ReturnType<typeof createClient>, row: any): Promise<string> {
  const accessToken = await decrypt(row.access_token_enc);
  if (row.expires_at && new Date(row.expires_at).getTime() > Date.now() + 30 * 24 * 60 * 60 * 1000) {
    return accessToken;
  }

  const form = new URLSearchParams({
    client_id: env("MP_CLIENT_ID"),
    client_secret: env("MP_CLIENT_SECRET"),
    grant_type: "refresh_token",
    refresh_token: await decrypt(row.refresh_token_enc),
  });
  const response = await fetch("https://api.mercadopago.com/oauth/token", {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" },
    body: form,
  });
  const data = await response.json().catch(() => ({}));
  if (
    !response.ok || !data.access_token || !data.refresh_token ||
    typeof data.live_mode !== "boolean" ||
    Boolean(data.live_mode) !== Boolean(row.live_mode)
  ) {
    throw new Error("No se pudo renovar la autorización en el mismo entorno de Mercado Pago");
  }

  const expiresAt = new Date(Date.now() + Number(data.expires_in || 15552000) * 1000).toISOString();
  const { error } = await admin.from("mercado_pago_tokens_privado")
    .update({
      access_token_enc: await encrypt(String(data.access_token)),
      refresh_token_enc: await encrypt(String(data.refresh_token)),
      expires_at: expiresAt,
      public_key: data.public_key || row.public_key,
      live_mode: Boolean(data.live_mode),
      scope: data.scope || row.scope,
      actualizado_at: new Date().toISOString(),
    })
    .eq("comercio_id", row.comercio_id);
  if (error) throw error;
  return String(data.access_token);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { ok: false, mensaje: "Método no permitido." });
  if (!(req.headers.get("content-type") || "").toLowerCase().includes("application/json")) {
    return reply(415, { ok: false, mensaje: "El formato de la solicitud no es válido." });
  }

  let body: Record<string, unknown>;
  try {
    const raw = await req.text();
    if (new TextEncoder().encode(raw).length > 16_384) {
      return reply(413, { ok: false, mensaje: "La solicitud es demasiado grande." });
    }
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return reply(400, { ok: false, mensaje: "Solicitud inválida." });
    }
    body = parsed as Record<string, unknown>;
  } catch {
    return reply(400, { ok: false, mensaje: "Solicitud inválida." });
  }

  const pedidoId = typeof body.pedido_id === "string" ? body.pedido_id.trim() : "";
  const checkoutToken = typeof body.checkout_token === "string" ? body.checkout_token.trim() : "";
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(pedidoId) ||
      !/^[0-9a-f]{64}$/i.test(checkoutToken)) {
    return reply(400, { ok: false, mensaje: "La autorización de pago no es válida." });
  }

  const key = serviceKey();
  if (!key) return reply(503, { ok: false, mensaje: "El servicio de pagos todavía no está configurado." });

  try {
    const admin = createClient(env("SUPABASE_URL"), key, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const tokenDigest = await crypto.subtle.digest(
      "SHA-256",
      new TextEncoder().encode(checkoutToken.toLowerCase()),
    );
    const tokenHash = Array.from(new Uint8Array(tokenDigest))
      .map((byte) => byte.toString(16).padStart(2, "0")).join("");

    const { data: order, error: orderError } = await admin.from("pedidos")
      .select("id,comercio_id,estado,total,moneda,pedido_productos(nombre_producto,cantidad,subtotal)")
      .eq("id", pedidoId)
      .maybeSingle();
    if (orderError || !order) return reply(404, { ok: false, mensaje: "No encontramos el pedido." });
    if (order.estado !== "pendiente") {
      return reply(409, { ok: false, mensaje: "Este pedido ya no está pendiente de pago." });
    }

    const { data: grant, error: grantError } = await admin.from("checkout_tokens_privado")
      .select("pedido_id,expira_at,checkout_expira_at")
      .eq("pedido_id", pedidoId)
      .eq("token_hash", tokenHash)
      .maybeSingle();
    const checkoutExpiry = grant?.checkout_expira_at || grant?.expira_at;
    if (grantError || !grant || !checkoutExpiry || new Date(checkoutExpiry).getTime() <= Date.now()) {
      return reply(403, { ok: false, mensaje: "La autorización de pago no es válida o venció." });
    }
    if (order.moneda !== "ARS" || Number(order.total) <= 0) {
      return reply(400, { ok: false, mensaje: "El pedido no tiene un total válido en pesos argentinos." });
    }

    const { data: payments, error: paymentsError } = await admin.from("pagos")
      .select("estado,datos_operativos,referencia_externa")
      .eq("pedido_id", pedidoId)
      .eq("proveedor", "mercado_pago")
      .order("creado_at", { ascending: false })
      .limit(5);
    if (paymentsError) throw paymentsError;
    if ((payments || []).some((payment: any) => payment.estado === "aprobado")) {
      return reply(409, { ok: false, mensaje: "Este pedido ya registra un pago aprobado." });
    }
    const existing = (payments || []).find((payment: any) => payment.estado === "pendiente");
    const oldUrl = existing?.datos_operativos?.checkout_url;
    if (
      existing && typeof oldUrl === "string" && oldUrl.startsWith("https://") &&
      Boolean(existing.datos_operativos?.live_mode) === Boolean(existing.datos_operativos?.live_mode)
    ) {
      return reply(200, {
        ok: true,
        checkout_url: oldUrl,
        preference_id: existing.datos_operativos?.preference_id || existing.referencia_externa || null,
        reutilizado: true,
      });
    }

    const { data: connection, error: connectionError } = await admin.from("conexiones_mercado_pago")
      .select("estado,usuario_mercado_pago_id")
      .eq("comercio_id", order.comercio_id)
      .maybeSingle();
    if (connectionError || connection?.estado !== "conectado") {
      return reply(409, { ok: false, mensaje: "Este comercio todavía no vinculó su cuenta de Mercado Pago." });
    }

    const { data: tokenRow, error: tokenError } = await admin.from("mercado_pago_tokens_privado")
      .select("*")
      .eq("comercio_id", order.comercio_id)
      .maybeSingle();
    if (tokenError || !tokenRow ||
        String(tokenRow.usuario_mercado_pago_id) !== String(connection.usuario_mercado_pago_id)) {
      return reply(409, { ok: false, mensaje: "La conexión de Mercado Pago necesita volver a autorizarse." });
    }

    const { data: commission, error: commissionError } = await admin.from("comisiones")
      .select("porcentaje,base_calculo,importe_comision")
      .eq("pedido_id", pedidoId)
      .maybeSingle();
    if (commissionError || !commission) {
      return reply(500, { ok: false, mensaje: "No pudimos validar la comisión del pedido." });
    }
    if (Number(commission.base_calculo) !== Number(order.total) ||
        !Number.isFinite(Number(commission.importe_comision)) ||
        Number(commission.importe_comision) < 0 ||
        Number(commission.importe_comision) > Number(order.total)) {
      return reply(409, { ok: false, mensaje: "La comisión guardada no coincide con el pedido. Requiere revisión." });
    }

    const token = await sellerToken(admin, tokenRow);
    const items = (order.pedido_productos || []).map((item: any) => ({
      title: String(item.nombre_producto || "Producto").slice(0, 250) +
        (Number(item.cantidad) !== 1 ? " x " + String(item.cantidad) : ""),
      quantity: 1,
      currency_id: "ARS",
      unit_price: Number(Number(item.subtotal).toFixed(2)),
    }));
    if (!items.length || items.some((item: any) => !Number.isFinite(item.unit_price) || item.unit_price <= 0)) {
      return reply(400, { ok: false, mensaje: "El pedido no tiene productos con importes válidos." });
    }

    const site = env("SITE_URL").replace(/\/$/, "");
    const supabaseUrl = env("SUPABASE_URL").replace(/\/$/, "");
    const webhook = supabaseUrl + "/functions/v1/mp-payment-webhook";
    const preference = {
      items,
      external_reference: pedidoId,
      marketplace_fee: Number(Number(commission.importe_comision).toFixed(2)),
      notification_url: webhook,
      back_urls: {
        success: site + "/index.html?pago=exito&pedido=" + encodeURIComponent(pedidoId),
        pending: site + "/index.html?pago=pendiente&pedido=" + encodeURIComponent(pedidoId),
        failure: site + "/index.html?pago=error&pedido=" + encodeURIComponent(pedidoId),
      },
      auto_return: "approved",
      expires: true,
      expiration_date_to: checkoutExpiry,
      statement_descriptor: "ENCONTRALO YA",
      metadata: { pedido_id: pedidoId, comercio_id: order.comercio_id },
    };

    // Clave determinística por pedido: reintentos concurrentes o por timeout
    // reutilizan la misma operación en Mercado Pago en lugar de crear otra preferencia.
    const idempotencyKey = "ey-checkout-" + pedidoId;
    const response = await fetch("https://api.mercadopago.com/checkout/preferences", {
      method: "POST",
      headers: {
        Authorization: "Bearer " + token,
        "Content-Type": "application/json",
        "X-Idempotency-Key": idempotencyKey,
      },
      body: JSON.stringify(preference),
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.id || !data.init_point) {
      console.error("Preference creation failed:", response.status, data.message || data.error || "sin detalle");
      return reply(502, { ok: false, mensaje: "Mercado Pago no pudo crear el checkout. Volvé a intentar." });
    }

    const checkoutUrl = tokenRow.live_mode ? String(data.init_point) : String(data.sandbox_init_point || "");
    if (!checkoutUrl) {
      return reply(502, { ok: false, mensaje: "Mercado Pago no devolvió un enlace para el entorno conectado." });
    }

    const { error: saveError } = await admin.from("pagos").upsert({
      pedido_id: pedidoId,
      medio_pago: "mercado_pago",
      proveedor: "mercado_pago",
      estado: "pendiente",
      importe: Number(order.total),
      moneda: "ARS",
      referencia_externa: String(data.id),
      idempotencia: idempotencyKey,
      datos_operativos: {
        preference_id: String(data.id),
        checkout_url: checkoutUrl,
        live_mode: Boolean(tokenRow.live_mode),
        marketplace_fee: Number(commission.importe_comision),
        created_at: new Date().toISOString(),
      },
      actualizado_at: new Date().toISOString(),
    }, { onConflict: "idempotencia" });
    if (saveError) throw saveError;

    return reply(200, { ok: true, checkout_url: checkoutUrl, preference_id: String(data.id) });
  } catch (error) {
    console.error("mp-create-preference", error);
    return reply(500, { ok: false, mensaje: "No pudimos preparar el pago. Intentá nuevamente." });
  }
});
