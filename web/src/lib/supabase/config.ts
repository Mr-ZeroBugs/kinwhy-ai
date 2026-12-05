export function getSupabaseEnv() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL?.trim() || "";
  const rawKey =
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.trim() ||
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim() ||
    "";
  // Hard guard: never expose a Supabase secret key (sb_secret_...) in the browser.
  const anonKey = rawKey.startsWith("sb_secret_") ? "" : rawKey;
  return { url, anonKey, configured: Boolean(url && anonKey) };
}

export function isSupabaseConfigured(): boolean {
  return getSupabaseEnv().configured;
}
