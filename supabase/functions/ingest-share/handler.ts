// ingest-share isteğinin mantığı. Claude, Supabase ve Mapbox dışarıdan verilir;
// böylece doğrulama ve akış ağ ve anahtar olmadan test edilir (handler_test.ts).
//
// Bu function veritabanına YAZMAZ: yalnızca taslak döndürür. Kullanıcı onay
// formunda düzeltip gönderince etkinlik submit_shared_event RPC'siyle pending
// olarak yazılır. Görsel hiçbir yerde saklanmaz ve loglanmaz; yalnızca bu
// istekte Claude'a gider (KVKK: görseldeki kişilerin rızası).

import { type Draft, httpUrl, IMAGE_TYPES, type ImageType, type ShareInput } from "./extract.ts";

/** ~5 MB görsel (base64 4/3 büyür). */
export const MAX_IMAGE_BASE64 = 7_000_000;
/** Instagram açıklama sınırı 2.200 karakter; payla birlikte. */
export const MAX_CAPTION = 3_000;
/** Görsel yoksa açıklamada en az bu kadar metin olmalı. */
export const MIN_CAPTION = 15;

export interface VenueMatch {
  id: string;
  name: string;
  address: string | null;
  lat: number;
  lng: number;
}

export interface GeoPoint {
  lat: number;
  lng: number;
  label: string;
}

export interface ShareDeps {
  /** JWT'nin ait olduğu kullanıcı; anon anahtar ya da geçersiz token için null. */
  userIdFromToken(jwt: string): Promise<string | null>;
  /** Taslak; gönderi etkinlik değilse null. Claude'a ulaşılamazsa fırlatır. */
  extract(input: ShareInput, now: Date): Promise<Draft | null>;
  /** Bilinen mekân (match_venue). */
  matchVenue(name: string): Promise<VenueMatch | null>;
  /** İzmir ile sınırlı Mapbox geocoding; anahtar yoksa ya da bulunamazsa null. */
  geocode(query: string): Promise<GeoPoint | null>;
  now?: () => Date;
}

export const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function bearerToken(req: Request): string | null {
  const match = /^Bearer\s+(\S+)\s*$/i.exec(req.headers.get("Authorization") ?? "");
  return match ? match[1] : null;
}

/**
 * Paylaşılan metindeki ilk web bağlantısı. Instagram bağlantılarında izleme
 * parametreleri (`?igsh=…`, `utm_*`) atılır ve adres tek biçime getirilir.
 */
export function normalizeSourceUrl(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const found = /https?:\/\/[^\s<>"']+/i.exec(v);
  const url = httpUrl(found ? found[0] : null);
  if (!url) return null;
  const u = new URL(url);
  const host = u.hostname.toLowerCase();
  if (host === "instagram.com" || host.endsWith(".instagram.com") || host === "instagr.am") {
    const path = u.pathname.endsWith("/") ? u.pathname : `${u.pathname}/`;
    return `https://www.instagram.com${path}`;
  }
  return url;
}

function parseImage(v: unknown): ShareInput["image"] | "invalid" {
  if (v === undefined || v === null) return null;
  if (typeof v !== "object") return "invalid";
  const { media_type: mediaType, data } = v as Record<string, unknown>;
  if (typeof mediaType !== "string" || !IMAGE_TYPES.includes(mediaType as ImageType)) return "invalid";
  if (typeof data !== "string" || data.length === 0) return "invalid";
  if (data.length > MAX_IMAGE_BASE64) return "invalid";
  if (data.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(data)) return "invalid";
  return { mediaType: mediaType as ImageType, data };
}

type VenueSuggestion = {
  id: string | null;
  name: string | null;
  address: string | null;
  lat: number | null;
  lng: number | null;
  /** known: kayıtlı mekân; geocoded: Mapbox önerisi (kullanıcı onaylar); none: konum yok. */
  match: "known" | "geocoded" | "none";
};

async function resolveVenue(deps: ShareDeps, draft: Draft): Promise<VenueSuggestion> {
  const name = draft.venue_name;
  const none: VenueSuggestion = {
    id: null,
    name,
    address: draft.address,
    lat: null,
    lng: null,
    match: "none",
  };
  if (!name && !draft.address) return none;

  if (name) {
    const known = await deps.matchVenue(name);
    if (known) {
      return {
        id: known.id,
        name: known.name,
        address: known.address,
        lat: known.lat,
        lng: known.lng,
        match: "known",
      };
    }
  }
  // Mapbox yalnızca İzmir içinde arar; açıkça başka şehirdeyse yanlış eşleşir.
  if (draft.city === "elsewhere") return none;

  let point = await deps.geocode([name, draft.address].filter(Boolean).join(", "));
  if (!point && name && draft.address) point = await deps.geocode(draft.address);
  if (!point) return none;
  return {
    id: null,
    name,
    address: draft.address ?? point.label,
    lat: point.lat,
    lng: point.lng,
    match: "geocoded",
  };
}

export function createHandler(deps: ShareDeps): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

    const token = bearerToken(req);
    if (token === null) return json({ error: "unauthorized" }, 401);
    let userId: string | null;
    try {
      userId = await deps.userIdFromToken(token);
    } catch (error) {
      console.error("ingest-share: token doğrulanamadı", (error as Error).name);
      return json({ error: "auth_unavailable" }, 503);
    }
    if (userId === null) return json({ error: "unauthorized" }, 401);

    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
        return json({ error: "invalid_json" }, 400);
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return json({ error: "invalid_json" }, 400);
    }

    const image = parseImage(body.image);
    if (image === "invalid") return json({ error: "invalid_image" }, 400);
    const caption = typeof body.caption === "string" ? body.caption.trim() : "";
    if (caption.length > MAX_CAPTION) return json({ error: "caption_too_long" }, 400);
    const sourceUrl = normalizeSourceUrl(body.url);

    // Bağlantı tek başına okunamaz (Instagram sunucudan çekilmez): görsel ya da
    // açıklama gerekir. Uygulama bu durumda ekran görüntüsü ister.
    if (!image && caption.length < MIN_CAPTION) {
      return json({ error: "needs_content", source_url: sourceUrl }, 422);
    }

    const input: ShareInput = { url: sourceUrl, caption: caption || null, image };
    let draft: Draft | null;
    try {
      draft = await deps.extract(input, deps.now?.() ?? new Date());
    } catch (error) {
      // Görsel, açıklama ve kullanıcı kimliği loglanmaz.
      console.warn("ingest-share: çıkarım başarısız", (error as Error).name);
      return json({ error: "extract_unavailable", source_url: sourceUrl }, 503);
    }
    if (draft === null) {
      return json({ is_event: false, draft: null, venue: null, source_url: sourceUrl });
    }

    let venue: VenueSuggestion;
    try {
      venue = await resolveVenue(deps, draft);
    } catch (error) {
      // Mekân bulunamasa da taslak kullanılabilir; kullanıcı formda seçer.
      console.warn("ingest-share: mekân eşleştirilemedi", (error as Error).name);
      venue = {
        id: null,
        name: draft.venue_name,
        address: draft.address,
        lat: null,
        lng: null,
        match: "none",
      };
    }

    return json({ is_event: true, draft, venue, source_url: sourceUrl });
  };
}
