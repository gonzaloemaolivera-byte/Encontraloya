import { trustedClientIp } from "../_shared/trusted-client-ip.ts";

export type AdminClient = {
  rpc: (name: string, args: Record<string, unknown>) => Promise<{
    data: any;
    error: { message?: string } | null;
  }>;
};

type HandlerDependencies = {
  getEnv: (name: string) => string | undefined;
  createAdmin: (url: string, key: string) => AdminClient;
  logError?: (...args: unknown[]) => void;
};

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
};

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

async function fingerprint(req: Request, secret: string): Promise<string | null> {
  const raw = trustedClientIp(req);
  if (!raw) return null;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(raw),
  );
  return Array.from(new Uint8Array(signature))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function createServiceRequestHandler(deps: HandlerDependencies) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") {
      return reply(405, { ok: false, message: "Método no permitido." });
    }

    try {
      const body = await req.json();
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        return reply(400, { ok: false, message: "Solicitud inválida." });
      }

      if (typeof body.website === "string" && body.website.trim() !== "") {
        return reply(200, { ok: true, ignored: true });
      }

      const supabaseUrl = deps.getEnv("SUPABASE_URL");
      const serviceKey = deps.getEnv("SUPABASE_SERVICE_ROLE_KEY");
      if (!supabaseUrl || !serviceKey) {
        return reply(503, { ok: false, message: "El servicio no está disponible temporalmente." });
      }

      const huella = await fingerprint(req, serviceKey);
      if (!huella) {
        return reply(503, { ok: false, message: "No pudimos validar la conexión. Intentá nuevamente." });
      }

      const admin = deps.createAdmin(supabaseUrl, serviceKey);
      const { data, error } = await admin.rpc("crear_solicitud_servicio_v2", {
        p_publicacion_id: body.p_publicacion_id,
        p_cliente_nombre: body.p_cliente_nombre,
        p_cliente_telefono: body.p_cliente_telefono,
        p_cliente_email: body.p_cliente_email ?? null,
        p_detalle: body.p_detalle,
        p_destino_direccion: body.p_destino_direccion,
        p_destino_localidad: body.p_destino_localidad,
        p_fecha_preferida: body.p_fecha_preferida ?? null,
        p_precio_propuesto: body.p_precio_propuesto ?? null,
        p_huella: huella,
      });

      if (error) {
        const msg = error.message || "";
        if (/Demasiados intentos|varias solicitudes/i.test(msg)) {
          return reply(429, { ok: false, message: msg });
        }
        if (/Servicio inválido|Ingresá|Contanos|dirección|localidad|Precio|conexión|disponible/i.test(msg)) {
          return reply(400, { ok: false, message: msg });
        }
        (deps.logError ?? console.error)("Error al crear solicitud de servicio:", msg);
        return reply(500, { ok: false, message: "No pudimos enviar la solicitud. Intentá nuevamente." });
      }

      if (!data?.ok || !data?.solicitud_id || !data?.token_chat) {
        return reply(500, { ok: false, message: "No recibimos confirmación del servidor." });
      }
      return reply(200, data);
    } catch (error) {
      (deps.logError ?? console.error)("Error inesperado en solicitudes de servicio:", error);
      return reply(400, { ok: false, message: "No pudimos interpretar los datos del formulario." });
    }
  };
}
