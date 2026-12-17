import { createServiceRequestHandler, type AdminClient } from "./handler.ts";

const validBody = {
  p_publicacion_id: "00000000-0000-4000-8000-000000000001",
  p_cliente_nombre: "Cliente de prueba",
  p_cliente_telefono: "1100000000",
  p_detalle: "Prueba automatizada",
  p_destino_direccion: "Calle ficticia 123",
  p_destino_localidad: "Moreno",
};

function request(body: unknown, headers: Record<string, string> = {}) {
  return new Request("https://example.test", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });
}

function dependencies(
  rpcResult: { data: any; error: { message?: string } | null } = { data: { ok: true, solicitud_id: "demo-id", token_chat: "demo-token" }, error: null },
  onRpc: (args: Record<string, unknown>) => void = () => {},
) {
  let rpcCalls = 0;
  const admin: AdminClient = {
    rpc: async (_name, args) => {
      rpcCalls++;
      onRpc(args);
      return rpcResult;
    },
  };
  return {
    deps: {
      getEnv: (name: string) => name === "SUPABASE_URL" ? "https://sandbox.example" : "fake-server-key",
      createAdmin: (_url: string, _key: string) => admin,
      logError: () => {},
    },
    rpcCalls: () => rpcCalls,
  };
}

Deno.test("OPTIONS responde sin llamar a Supabase", async () => {
  const fake = dependencies();
  const handler = createServiceRequestHandler(fake.deps);
  const response = await handler(new Request("https://example.test", { method: "OPTIONS" }));
  if (response.status !== 200 || fake.rpcCalls() !== 0) throw new Error("Respuesta OPTIONS inesperada");
});

Deno.test("rechaza métodos distintos de POST", async () => {
  const fake = dependencies();
  const response = await createServiceRequestHandler(fake.deps)(
    new Request("https://example.test", { method: "GET" }),
  );
  if (response.status !== 405 || fake.rpcCalls() !== 0) throw new Error("No rechazó GET");
});

Deno.test("honeypot ignora el envío antes de consultar secretos o Supabase", async () => {
  let envReads = 0;
  const handler = createServiceRequestHandler({
    getEnv: () => { envReads++; return undefined; },
    createAdmin: () => { throw new Error("No debe crear cliente"); },
  });
  const response = await handler(request({ ...validBody, website: "bot" }, { "cf-connecting-ip": "203.0.113.10" }));
  const body = await response.json();
  if (response.status !== 200 || body.ignored !== true || envReads !== 0) {
    throw new Error("El honeypot no fue ignorado correctamente");
  }
});

Deno.test("sin IP perimetral confiable falla cerrado y no llama al RPC", async () => {
  const fake = dependencies();
  const response = await createServiceRequestHandler(fake.deps)(request(validBody));
  if (response.status !== 503 || fake.rpcCalls() !== 0) throw new Error("No falló cerrado ante IP ausente");
});

Deno.test("con solicitud válida calcula huella HMAC y llama al RPC simulado", async () => {
  let captured: Record<string, unknown> | undefined;
  const fake = dependencies(undefined as never, (args) => { captured = args; });
  const handler = createServiceRequestHandler({
    ...fake.deps,
    createAdmin: () => ({
      rpc: async (_name, args) => {
        captured = args;
        return { data: { ok: true, solicitud_id: "demo-id", token_chat: "demo-token" }, error: null };
      },
    }),
  });
  const response = await handler(request(validBody, { "cf-connecting-ip": "203.0.113.10" }));
  if (response.status !== 200 || typeof captured?.p_huella !== "string" ||
      !/^[a-f0-9]{64}$/.test(captured.p_huella as string)) {
    throw new Error("No generó huella ni completó la respuesta simulada");
  }
});

Deno.test("el límite de solicitudes se traduce a HTTP 429", async () => {
  const fake = dependencies({ data: null, error: { message: "Demasiados intentos recientes" } });
  const response = await createServiceRequestHandler(fake.deps)(
    request(validBody, { "cf-connecting-ip": "203.0.113.10" }),
  );
  if (response.status !== 429) throw new Error("No tradujo el límite a HTTP 429");
});
