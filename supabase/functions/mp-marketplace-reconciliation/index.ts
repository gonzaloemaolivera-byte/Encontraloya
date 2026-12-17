import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-reconciliation-admin-key",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
};
const ADMIN_EMAIL = "administracionencontraloya@gmail.com";
const REPORT_API = "https://api.mercadopago.com/v1/reports/marketplace_sellers_sales";
const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: cors });
const env = (name: string) => {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing environment variable: " + name);
  return value;
};
function constantTimeEqual(left: string, right: string) {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  let difference = a.length ^ b.length;
  const length = Math.max(a.length, b.length);
  for (let i = 0; i < length; i++) {
    difference |= (a[i] ?? 0) ^ (b[i] ?? 0);
  }
  return difference === 0;
}
const mpHeaders = (token: string) => ({
  Authorization: "Bearer " + token,
  "Content-Type": "application/json",
  Accept: "application/json",
});

async function requireAdmin(req: Request) {
  // Dashboard/Test de Sandbox puede usar una clave administrativa dedicada.
  // La verificación JWT del gateway permanece activa y esta clave no se devuelve.
  const configuredKey = Deno.env.get("MP_RECONCILIATION_ADMIN_KEY") || "";
  const suppliedKey = req.headers.get("x-reconciliation-admin-key") || "";
  if (configuredKey && suppliedKey && suppliedKey.length <= 512 &&
      constantTimeEqual(configuredKey, suppliedKey)) {
    return "admin-key";
  }

  // La aplicación conserva la autenticación normal por JWT y correo administrador.
  const authorization = req.headers.get("authorization") || "";
  const match = authorization.match(/^Bearer\s+(.+)$/i);
  if (!match) throw new Error("AUTH_REQUIRED");
  const authClient = createClient(env("SUPABASE_URL"), env("SUPABASE_ANON_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await authClient.auth.getUser(match[1]);
  if (error || data.user?.email?.toLowerCase() !== ADMIN_EMAIL) throw new Error("ADMIN_ONLY");
  return match[1];
}

async function mpRequest(token: string, path: string, init: RequestInit = {}) {
  const response = await fetch("https://api.mercadopago.com" + path, {
    ...init,
    headers: { ...mpHeaders(token), ...(init.headers || {}) },
  });
  const text = await response.text();
  let data: any = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = text; }
  if (!response.ok) {
    console.error("Marketplace report API error", response.status, typeof data === "string" ? data.slice(0, 300) : data?.message || data?.error || "unknown");
    throw new Error("MERCADOPAGO_API_" + response.status);
  }
  return data;
}

function parseRows(payload: any): any[] {
  if (Array.isArray(payload)) return payload;
  if (Array.isArray(payload?.data)) return payload.data;
  if (Array.isArray(payload?.results)) return payload.results;
  if (Array.isArray(payload?.rows)) return payload.rows;
  throw new Error("REPORT_FORMAT_UNSUPPORTED");
}

function field(row: any, key: string): string {
  const found = Object.keys(row || {}).find((candidate) => candidate.toUpperCase() === key);
  return found ? String(row[found] ?? "") : "";
}
function money(value: unknown): number {
  const normalized = String(value ?? "").trim().replace(",", ".");
  const parsed = Number(normalized);
  return Number.isFinite(parsed) ? parsed : NaN;
}
function withinCent(a: number, b: number) {
  return Number.isFinite(a) && Number.isFinite(b) && Math.abs(a - b) <= 0.01;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply(405, { ok: false, message: "Método no permitido." });

  try {
    await requireAdmin(req);
    const body = await req.json().catch(() => ({}));
    const action = String(body.action || "");

    // Estado de configuración: informa únicamente presencia/ausencia, nunca valores secretos.
    if (action === "status") {
      const configuration = {
        platform_access_token: Boolean(Deno.env.get("MP_PLATFORM_ACCESS_TOKEN")),
        report_email: Boolean(Deno.env.get("MP_MARKETPLACE_REPORT_EMAIL")),
        report_structure_id: Boolean(Deno.env.get("MP_MARKETPLACE_REPORT_STRUCTURE_ID")),
        report_notifier_id: Boolean(Deno.env.get("MP_MARKETPLACE_REPORT_NOTIFIER_ID")),
      };
      const missing = Object.entries(configuration).filter(([, configured]) => !configured).map(([key]) => key);
      return reply(200, {
        ok: true,
        ready: missing.length === 0,
        configuration,
        missing,
        message: missing.length === 0
          ? "La configuración de conciliación está completa."
          : "Faltan secretos de configuración. No se realizaron llamadas ni cambios en Mercado Pago.",
      });
    }

    const token = env("MP_PLATFORM_ACCESS_TOKEN");
    const admin = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"), {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    if (action === "setup") {
      // Crear únicamente los recursos faltantes permite reintentar un setup parcial
      // sin duplicar la estructura o el notificador ya creados en Mercado Pago.
      let structureId = Deno.env.get("MP_MARKETPLACE_REPORT_STRUCTURE_ID") || "";
      let notifierId = Deno.env.get("MP_MARKETPLACE_REPORT_NOTIFIER_ID") || "";

      if (!structureId) {
        const structure = await mpRequest(token, REPORT_API + "/structures", {
          method: "POST",
          body: JSON.stringify({
            display_timezone: "GMT-03",
            name: "Encontralo Ya - conciliación Marketplace",
            file_format: { prefix: "encontralo-ya-marketplace", column_separator: ";", decimal_separator: "." },
            columns: [
              "COLLECTOR", "COLLECTOR_NICKNAME", "PAYMENT", "STATUS_DESCRIPTION",
              "STATUS_DETAIL", "PURCHASE_ORDER", "PAYMENT_METHOD_TYPE", "TRANSACTION_AMOUNT",
              "DATE_CREATED", "DATE_APPROVED", "MARKETPLACE_FEE_AMOUNT",
              "MERCADOPAGO_FEE_AMOUNT", "TOTAL_PAID_AMOUNT", "NET_RECEIVED_AMOUNT",
            ].map((key) => ({ key, alias: "" })),
          }),
        });
        if (!structure?.id) throw new Error("REPORT_STRUCTURE_ID_MISSING");
        structureId = String(structure.id);
      }

      if (!notifierId) {
        try {
          const recipients = [env("MP_MARKETPLACE_REPORT_EMAIL")];
          const notifier = await mpRequest(token, "/v1/reports/notifiers", {
            method: "POST",
            body: JSON.stringify({
              type: "email",
              data: { recipients },
              description: "Notificaciones privadas de conciliación de Encontralo Ya",
            }),
          });
          if (!notifier?.id) throw new Error("REPORT_NOTIFIER_ID_MISSING");
          notifierId = String(notifier.id);
        } catch (error) {
          // Se devuelve el ID de estructura para guardarlo como secreto antes de reintentar.
          return reply(207, {
            ok: false,
            status: "partial_setup",
            structure_id: structureId,
            notifier_id: null,
            message: "La estructura quedó creada. Guardá structure_id como MP_MARKETPLACE_REPORT_STRUCTURE_ID y volvé a ejecutar setup; se creará solamente el notificador faltante.",
          });
        }
      }

      return reply(200, {
        ok: true,
        status: "configured",
        message: "Configuración completa. Guardá los identificadores como secretos de Supabase; no son credenciales.",
        structure_id: structureId,
        notifier_id: notifierId,
      });
    }

    if (action === "create_statement") {
      const orderId = String(body.order_id || "");
      const start = new Date(String(body.date_start || ""));
      const end = new Date(String(body.date_end || ""));
      if (!/^[0-9a-f-]{36}$/i.test(orderId) || !Number.isFinite(start.getTime()) ||
          !Number.isFinite(end.getTime()) || start >= end || end.getTime() - start.getTime() > 366 * 86400000) {
        return reply(400, { ok: false, message: "Pedido o intervalo de fechas inválido (máximo un año)." });
      }
      const { data: payment, error } = await admin.from("pagos")
        .select("pedido_id, estado, importe, datos_operativos")
        .eq("pedido_id", orderId).eq("proveedor", "mercado_pago").maybeSingle();
      if (error || !payment || payment.estado !== "aprobado" || !payment.datos_operativos?.payment_id) {
        return reply(404, { ok: false, message: "No encontramos un pago aprobado de Mercado Pago para ese pedido." });
      }
      const structureId = env("MP_MARKETPLACE_REPORT_STRUCTURE_ID");
      const notifierId = env("MP_MARKETPLACE_REPORT_NOTIFIER_ID");
      const statement = await mpRequest(token, REPORT_API + "/statements", {
        method: "POST",
        body: JSON.stringify({
          user_description: ("Conciliación EY " + orderId.slice(0, 8)).slice(0, 50),
          created_by: "automatic",
          origin: { type: "date_range", data: { date_start: start.toISOString(), date_end: end.toISOString() } },
          structure_id: Number(structureId),
          notifiers_id: [Number(notifierId)],
        }),
      });
      const statementId = statement?.request_id ?? statement?.id;
      if (!statementId) throw new Error("REPORT_STATEMENT_ID_MISSING");
      return reply(200, {
        ok: true,
        order_id: orderId,
        payment_id: String(payment.datos_operativos.payment_id),
        statement_id: String(statementId),
        message: "Reporte solicitado. Esperá a que Mercado Pago lo marque como disponible y luego ejecutá reconcile.",
      });
    }

    if (action === "reconcile") {
      const orderId = String(body.order_id || "");
      const statementId = String(body.statement_id || "");
      if (!/^[0-9a-f-]{36}$/i.test(orderId) || !/^\d+$/.test(statementId)) {
        return reply(400, { ok: false, message: "Pedido o identificador de reporte inválido." });
      }
      const { data: payment, error: paymentError } = await admin.from("pagos")
        .select("pedido_id, estado, importe, datos_operativos")
        .eq("pedido_id", orderId).eq("proveedor", "mercado_pago").maybeSingle();
      if (paymentError || !payment || payment.estado !== "aprobado") {
        return reply(404, { ok: false, message: "No encontramos el pago aprobado." });
      }
      const operational = payment.datos_operativos || {};
      const paymentId = String(operational.payment_id || "");
      const collectorId = String(operational.collector_id || "");

      // La tabla de comisiones es la fuente contable principal. El campo
      // operativo del pago se conserva como respaldo para registros históricos.
      const { data: commission, error: commissionError } = await admin
        .from("comisiones")
        .select("importe_comision")
        .eq("pedido_id", orderId)
        .maybeSingle();
      if (commissionError) throw commissionError;
      const expectedFee = money(commission?.importe_comision ?? operational.marketplace_fee);
      if (!paymentId || !collectorId || !Number.isFinite(expectedFee)) {
        return reply(409, { ok: false, message: "El pago no tiene una comisión registrada y datos suficientes para conciliar." });
      }
      const statement = await mpRequest(token, REPORT_API + "/statements/" + encodeURIComponent(statementId));
      if (String(statement?.status || "").toLowerCase() !== "available") {
        return reply(202, { ok: false, status: statement?.status || "unknown", message: "Mercado Pago todavía no tiene disponible el reporte." });
      }
      const downloaded = await mpRequest(token, REPORT_API + "/statements/" + encodeURIComponent(statementId) + "/download?format=json");
      const rows = parseRows(downloaded);
      const row = rows.find((item) => field(item, "PAYMENT") === paymentId);
      if (!row) return reply(202, { ok: false, status: "payment_not_in_report", message: "El reporte todavía no contiene ese pago. No se modificó la comisión." });

      const reportCollector = field(row, "COLLECTOR");
      const reportAmount = money(field(row, "TRANSACTION_AMOUNT"));
      const reportFee = money(field(row, "MARKETPLACE_FEE_AMOUNT"));
      const reportNet = money(field(row, "NET_RECEIVED_AMOUNT"));
      if (reportCollector !== collectorId || !withinCent(reportAmount, Number(payment.importe))) {
        return reply(409, { ok: false, status: "identity_mismatch", message: "El reporte no coincide con el vendedor o el importe del pago. No se modificó la comisión." });
      }
      if (!withinCent(reportFee, expectedFee)) {
        return reply(409, {
          ok: false, status: "fee_mismatch",
          expected_fee: expectedFee, reported_fee: Number.isFinite(reportFee) ? reportFee : null,
          message: "El importe de comisión del reporte no coincide con el calculado. No se marcó como cobrado.",
        });
      }

      const { data: reconciliation, error: reconciliationError } = await admin.rpc(
        "registrar_conciliacion_marketplace",
        {
          p_pedido_id: orderId,
          p_payment_id: paymentId,
          p_collector_id: reportCollector,
          p_statement_id: statementId,
          p_transaction_amount: reportAmount,
          p_marketplace_fee: reportFee,
          p_net_received: Number.isFinite(reportNet) ? reportNet : null,
        },
      );
      if (reconciliationError) throw reconciliationError;
      if (!reconciliation?.ok) {
        return reply(409, {
          ok: false,
          status: reconciliation?.reason || "database_reconciliation_rejected",
          message: "La base de datos no confirmó la conciliación. No se marcó como cobrada.",
        });
      }

      return reply(200, {
        ok: true, status: "reconciled", order_id: orderId, payment_id: paymentId,
        marketplace_fee_confirmed: reportFee,
        net_received_amount_reported: Number.isFinite(reportNet) ? reportNet : null,
        statement_id: statementId,
        message: "Mercado Pago confirmó la comisión en su reporte de ventas Marketplace.",
      });
    }

    return reply(400, { ok: false, message: "Acción inválida. Usá status, setup, create_statement o reconcile." });
  } catch (error) {
    const message = String(error);
    if (message === "Error: AUTH_REQUIRED" || message.includes("AUTH_REQUIRED")) return reply(401, { ok: false, message: "Iniciá sesión como administrador." });
    if (message.includes("ADMIN_ONLY")) return reply(403, { ok: false, message: "Acceso exclusivo de administración." });
    if (message.includes("Missing environment variable")) {
      const missing = message.split(":").pop()?.trim() || "configuración";
      return reply(503, { ok: false, status: "configuration_required", missing, message: "Falta configurar un secreto de conciliación en Supabase." });
    }
    console.error("mp-marketplace-reconciliation", message);
    return reply(502, { ok: false, message: "No pudimos completar la conciliación con Mercado Pago." });
  }
});
