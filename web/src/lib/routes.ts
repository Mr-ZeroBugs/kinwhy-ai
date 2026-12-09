import { Capacitor } from "@capacitor/core";

export function isCapacitorExport(): boolean {
  if (process.env.NEXT_PUBLIC_CAPACITOR === "1") return true;
  if (typeof window !== "undefined") {
    try {
      return Capacitor.isNativePlatform();
    } catch {
      return false;
    }
  }
  return false;
}

export function mealHref(
  id: string,
  opts?: { readonly?: boolean; profile?: string },
): string {
  const params = new URLSearchParams();
  if (opts?.readonly) params.set("readonly", "1");
  if (opts?.profile) params.set("profile", opts.profile);
  const qs = params.toString();

  if (isCapacitorExport()) {
    const capParams = new URLSearchParams({ id });
    if (opts?.readonly) capParams.set("readonly", "1");
    if (opts?.profile) capParams.set("profile", opts.profile);
    return `/meal/view?${capParams.toString()}`;
  }

  return `/meal/${encodeURIComponent(id)}${qs ? `?${qs}` : ""}`;
}
