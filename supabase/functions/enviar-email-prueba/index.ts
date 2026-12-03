import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.0";

const ADMIN_EMAIL = "administracionencontraloya@gmail.com";
const FROM_EMAIL = "Encontralo Ya <onboarding@resend.dev>";
const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Método no permitido" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) return json({ error: "Falta autenticación" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const resendApiKey = Deno.env.get("RESEND_API_KEY");
  if (!supabaseUrl || !supabaseAnonKey || !resendApiKey) {
    return json({ error: "Falta configurar una variable segura del servidor" }, 500);
  }

  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user }, error: authError } = await supabase.auth.getUser();
  if (authError || !user || user.email?.toLowerCase() !== ADMIN_EMAIL) {
    return json({ error: "No autorizado" }, 403);
  }

  let body: { action?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Solicitud inválida" }, 400);
  }
  if (body.action !== "test") return json({ error: "Esta función solo admite pruebas controladas" }, 400);

  try {
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: FROM_EMAIL,
        to: [ADMIN_EMAIL],
        subject: "Prueba de correo — Encontralo Ya",
        text: "¡La conexión entre Encontralo Ya, Supabase y Resend funciona correctamente! Este es un correo de prueba enviado únicamente a la cuenta administradora.",
      }),
    });

    const result = await response.json().catch(() => ({}));
    if (!response.ok) {
      return json({ error: "Resend no pudo enviar el correo de prueba", status: response.status, details: result }, 502);
    }
    return json({ ok: true, message: "Correo de prueba aceptado por Resend", id: result.id ?? null });
  } catch {
    return json({ error: "No se pudo contactar al servicio de correo" }, 502);
  }
});
