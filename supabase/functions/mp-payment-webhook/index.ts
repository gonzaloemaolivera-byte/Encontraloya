// Encontralo Ya — mp-payment-webhook
// Valida la firma, consulta el pago directamente en Mercado Pago y delega
// el registro/confirmación a una RPC transaccional que serializa por pedido.
//
// Requiere: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (o SUPABASE_SECRET_KEYS.default),
// MP_CLIENT_ID, MP_CLIENT_SECRET, MP_TOKEN_ENCRYPTION_KEY y MP_WEBHOOK_SECRET.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-signature, x-request-id",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "text/plain; charset=utf-8",
  "Cache-Control": "no-store",
};
const reply = (status: number, message = "ok") =>
  new Response(message, { status, headers: cors });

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
const fromB64Url = (value: string) => {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
  return Uint8Array.from(
    atob(normalized + "=".repeat((4 - normalized.length % 4) % 4)),
    (char) => char.charCodeAt(0),
  );
};
async function decrypt(value: string): Promise<string> {
  const [ivPart, cipherPart] = value.split(".");
  if (!ivPart || !cipherPart) throw new Error("Token cifrado inválido");
  const raw = fromB64Url(env("MP_TOKEN_ENCRYPTION_KEY"));
  if (raw.length !== 32) throw new Error("Clave de cifrado inválida");
  const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["decrypt"]);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: fromB64Url(ivPart) },
    key,
    fromB64Url(cipherPart),
  );
  return new TextDecoder().decode(plain);
}
async function encrypt(value: string): Promise<string> {
  const raw = fromB64Url(env("MP_TOKEN_ENCRYPTION_KEY"));
  if (raw.length !== 32) throw new Error("Clave de cifrado inválida");
  const key = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv },
    key,
    new TextEncoder().encode(value),
  );
  let binary = "";
  for (const byte of new Uint8Array(cipher)) binary += String.fromCharCode(byte);
  return btoa(String.fromCharCode(...iv)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "") +
    "." + btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}
async function sellerToken(admin: ReturnType<typeof createClient>, row: any): Promise<string> {
  const access = await decrypt(row.access_token_enc);
  const expires = row.expires_at ? new Date(row.expires_at).getTime() : 0;
  if (Number.isFinite(expires) && expires > Date.now() + 30 * 24 * 60 * 60 * 1000) {
    return access;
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
    throw new Error("No se pudo renovar la autorización del vendedor en el mismo entorno");
  }

  const expiresAt = new Date(Date.now() + Number(data.expires_in || 15552000) * 1000).toISOString();
  const { error } = await admin.from("mercado_pago_tokens_privado").update({
    access_token_enc: await encrypt(String(data.access_token)),
    refresh_token_enc: await encrypt(String(data.refresh_token)),
    expires_at: expiresAt,
    public_key: data.public_key || row.public_key,
    live_mode: Boolean(data.live_mode),
    scope: data.scope || row.scope,
    actualizado_at: new Date().toISOString(),
  }).eq("comercio_id", row.comercio_id);
  if (error) throw error;
  return String(data.access_token);
}
async function validSignature(req: Request, dataId: string): Promise<boolean> {
  const signature = req.headers.get("x-signature") || "";
  const requestId = req.headers.get("x-request-id") || "";
  const fields: Record<string, string> = {};
  for (const part of signature.split(",")) {
    const index = part.indexOf("=");
    if (index > 0) fields[part.slice(0, index).trim()] = part.slice(index + 1).trim();
  }
  if (!fields.ts || !fields.v1 || !requestId || !dataId || !/^[0-9a-f]+$/i.test(fields.v1)) {
    return false;
  }
  // Mercado Pago exige el ID de data.id en minúsculas al formar el manifiesto.
  const manifest = `id:${dataId.toLowerCase()};request-id:${requestId};ts:${fields.ts};`;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(env("MP_WEBHOOK_SECRET")),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const digest = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(manifest)),
  );
  const expected = Array.from(digest).map((byte) => byte.toString(16).padStart(2, "0")).join("");
  if (expected.length !== fields.v1.length) return false;
  let difference = 0;
  for (let index = 0; index < expected.length; index++) {
    difference |= expected.charCodeAt(index) ^ fields.v1.toLowerCase().charCodeAt(index);
  }
  return difference === 0;
}
function validUuid(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, "Method not allowed");
  if (!(req.headers.get("content-type") || "").toLowerCase().includes("application/json")) {
    return reply(415, "Unsupported content type");
  }

  try {
    const rawBody = await req.text();
    if (new TextEncoder().encode(rawBody).length > 32_768) {
      return reply(413, "Payload too large");
    }
    let body: Record<string, any>;
    try {
      const parsed = JSON.parse(rawBody);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return reply(400, "Invalid notification");
      }
      body = parsed;
    } catch {
      return reply(400, "Invalid JSON");
    }

    const url = new URL(req.url);
    const topic = url.searchParams.get("type") || url.searchParams.get("topic") || String(body.type || "");
    if (topic !== "payment") return reply(200);

    const dataId = url.searchParams.get("data.id") || url.searchParams.get("id") ||
      String(body.data?.id || "");
    if (!/^\d{1,32}$/.test(dataId)) return reply(400, "Invalid payment ID");
    if (!await validSignature(req, dataId)) return reply(401, "Invalid signature");

    const sellerId = String(body.user_id || "");
    if (!/^\d{1,32}$/.test(sellerId)) return reply(400, "Invalid seller");

    const key = serviceKey();
    if (!key) throw new Error("Supabase service key missing");
    const admin = createClient(env("SUPABASE_URL"), key, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Un seller puede vincular más de un comercio; se recuperan candidatos y
    // se valida el comercio definitivo contra external_reference del pago.
    const { data: connections, error: connectionsError } = await admin
      .from("conexiones_mercado_pago")
      .select("comercio_id,usuario_mercado_pago_id,estado")
      .eq("usuario_mercado_pago_id", sellerId)
      .eq("estado", "conectado")
      .limit(20);
    if (connectionsError) throw connectionsError;
    if (!connections?.length) return reply(503, "Seller connection unavailable; retry later");

    let payment: any = null;
    let matchedTokenRow: any = null;
    let matchedCommerceId = "";
    for (const connection of connections) {
      const { data: tokenRow, error: tokenError } = await admin
        .from("mercado_pago_tokens_privado")
        .select("*")
        .eq("comercio_id", connection.comercio_id)
        .maybeSingle();
      if (tokenError) throw tokenError;
      if (!tokenRow || String(tokenRow.usuario_mercado_pago_id) !== sellerId) continue;

      const token = await sellerToken(admin, tokenRow);
      const response = await fetch(
        "https://api.mercadopago.com/v1/payments/" + encodeURIComponent(dataId),
        { headers: { Authorization: "Bearer " + token, Accept: "application/json" } },
      );
      if (!response.ok) {
        if (response.status === 404) continue;
        throw new Error("Mercado Pago payment lookup failed: " + response.status);
      }
      const candidate = await response.json().catch(() => ({}));
      if (String(candidate.id) !== dataId || String(candidate.collector_id) !== sellerId) {
        return reply(400, "Payment seller mismatch");
      }
      const candidateOrder = String(candidate.external_reference || "");
      if (!validUuid(candidateOrder)) return reply(400, "Invalid order reference");

      const { data: order, error: orderError } = await admin.from("pedidos")
        .select("id,comercio_id,total,moneda")
        .eq("id", candidateOrder)
        .maybeSingle();
      if (orderError) throw orderError;
      if (!order || order.comercio_id !== connection.comercio_id) continue;

      payment = candidate;
      matchedTokenRow = tokenRow;
      matchedCommerceId = connection.comercio_id;
      break;
    }

    if (!payment || !matchedTokenRow || !matchedCommerceId) {
      // No registrar pagos de otro comercio o de una cuenta desconectada.
      return reply(503, "Payment could not be matched to a connected commerce; retry later");
    }

    if (String(payment.currency_id || "") !== "ARS") return reply(400, "Currency mismatch");
    if (
      typeof payment.live_mode !== "boolean" ||
      Boolean(payment.live_mode) !== Boolean(matchedTokenRow.live_mode)
    ) return reply(400, "Environment mismatch");

    const orderId = String(payment.external_reference);
    const { data: order, error: orderError } = await admin.from("pedidos")
      .select("id,comercio_id,total,moneda")
      .eq("id", orderId)
      .maybeSingle();
    if (orderError) throw orderError;
    if (!order || order.comercio_id !== matchedCommerceId) return reply(400, "Order mismatch");

    const amount = Number(payment.transaction_amount);
    if (!Number.isFinite(amount) || Math.abs(amount - Number(order.total)) > 0.01) {
      return reply(400, "Transaction amount mismatch");
    }
    if (String(payment.status) === "approved") {
      const paidAmount = Number(payment.transaction_details?.total_paid_amount ?? amount);
      if (!Number.isFinite(paidAmount) || Math.abs(paidAmount - Number(order.total)) > 0.01) {
        return reply(400, "Paid amount mismatch");
      }
    }

    const { data: result, error: processError } = await admin.rpc(
      "registrar_pago_mercado_pago_seguro",
      {
        p_evento: {
          pedido_id: orderId,
          comercio_id: matchedCommerceId,
          payment_id: String(payment.id),
          seller_id: sellerId,
          payment_status: String(payment.status || ""),
          importe: amount,
          moneda: String(payment.currency_id || ""),
          live_mode: Boolean(payment.live_mode),
          marketplace_fee: payment.marketplace_fee ?? null,
          fecha_aprobacion: payment.date_approved || null,
          datos_operativos: {
            payment_id: String(payment.id),
            payment_status: String(payment.status || ""),
            status_detail: payment.status_detail || null,
            live_mode: Boolean(payment.live_mode),
            marketplace_fee: payment.marketplace_fee ?? null,
            transaction_amount: amount,
            total_paid_amount: payment.transaction_details?.total_paid_amount ?? null,
            notification_action: body.action || null,
            notification_id: body.id || null,
          },
        },
      },
    );
    if (processError) throw processError;
    if (!result?.ok) throw new Error("Payment RPC returned an invalid result");

    // Si fue un segundo pago aprobado, la RPC ya guardó la incidencia en
    // la misma transacción y NO confirmó el pedido ni volvió a cobrar comisión.
    if (result.duplicado) {
      console.error("Mercado Pago duplicate payment recorded for manual review", {
        pedido_id: orderId,
        payment_id: String(payment.id),
      });
    }
    return reply(200);
  } catch (error) {
    console.error("mp-payment-webhook", error);
    // 500 permite que Mercado Pago reintente; no se responde 200 si no quedó
    // registrado el evento de forma duradera.
    return reply(500, "Webhook processing failed");
  }
});
