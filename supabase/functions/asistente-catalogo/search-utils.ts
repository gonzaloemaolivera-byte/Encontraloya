// Helpers puros del catálogo. Sin acceso a red ni a Supabase.
export function cleanText(value: unknown, max: number): string {
  if (typeof value !== "string") return "";
  return value.trim().replace(/[\\u0000-\\u001f\\u007f]/g, "").slice(0, max);
}

// Permite letras, números, espacios y guiones; elimina sintaxis de filtros.
export function filterText(value: string): string {
  return value.replace(/[^\\p{L}\\p{N}\\s-]/gu, " ").replace(/\\s+/g, " ").trim();
}
