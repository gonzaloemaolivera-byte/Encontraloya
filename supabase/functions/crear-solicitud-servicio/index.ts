import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";
import {
  createServiceRequestHandler,
  type AdminClient,
} from "./handler.ts";

Deno.serve(createServiceRequestHandler({
  getEnv: (name) => Deno.env.get(name),
  createAdmin: (url, key) => createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
  }) as unknown as AdminClient,
}));
