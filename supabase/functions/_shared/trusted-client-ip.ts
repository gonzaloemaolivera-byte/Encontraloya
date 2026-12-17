// Solo se confía en el encabezado que el proxy perimetral debe sobrescribir.
// No usar x-forwarded-for ni x-real-ip: un cliente podría intentar falsificarlos.
export function trustedClientIp(req: Request): string | null {
  const value = req.headers.get("cf-connecting-ip")?.trim();
  if (!value || value.length > 64 || /[,\s]/.test(value)) return null;
  return value;
}
