// ingest-share: kullanıcının uygulamaya paylaştığı Instagram gönderisinden
// (afiş / ekran görüntüsü ve açıklama) etkinlik taslağı çıkarır.
//
// İstek:  POST { url?, caption?, image?: { media_type, data (base64) } }
//         (Authorization: Bearer <kullanıcı JWT'si>)
// Yanıt:  200 { is_event, draft, venue, source_url }
//         422 needs_content (yalnızca bağlantı geldi) | 401 | 400 | 503
//
// Taslak veritabanına yazılmaz; kullanıcı onaylayınca uygulama
// submit_shared_event RPC'sini çağırır ve etkinlik admin onayına düşer.
//
// Ortam: ANTHROPIC_API_KEY ve MAPBOX_SECRET_TOKEN `supabase secrets set` ile;
// SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY Supabase tarafından verilir.
// İsteğe bağlı INGEST_SHARE_MODEL (varsayılan claude-haiku-5-5).

import Anthropic from "npm:@anthropic-ai/sdk@1.14.0";
import { createClient } from "npm:@supabase/supabase-js@2.119.2";

import { claudeDraft, DEFAULT_MODEL } from "./extract.ts";
import { createHandler, type GeoPoint, type VenueMatch } from "./handler.ts";

const MODEL = Deno.env.get("INGEST_SHARE_MODEL") ?? DEFAULT_MODEL;
const MAPBOX_TOKEN = Deno.env.get("MAPBOX_SECRET_TOKEN") ?? "";
const IZMIR_BBOX = "26.2,37.8,27.9,39.1"; // minLng,minLat,maxLng,maxLat
const IZMIR_CENTER = "27.1428,38.4237"; // lng,lat

// service_role yalnızca token doğrulama ve match_venue (salt okunur) içindir.
const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false, autoRefreshToken: false } },
);

const apiKey = Deno.env.get("ANTHROPIC_API_KEY");
const claude = apiKey ? new Anthropic({ apiKey, timeout: 25_000, maxRetries: 1 }) : null;

function foldTr(s: string): string {
  return s.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase();
}

async function mapbox(path: string, params: Record<string, string>) {
  const qs = new URLSearchParams({
    country: "tr",
    bbox: IZMIR_BBOX,
    proximity: IZMIR_CENTER,
    language: "tr",
    limit: "1",
    access_token: MAPBOX_TOKEN,
    ...params,
  });
  const res = await fetch(`https://api.mapbox.com/search/${path}?${qs}`, {
    signal: AbortSignal.timeout(8_000),
  });
  if (!res.ok) return null;
  const body = await res.json();
  return body?.features?.[0] ?? null;
}

async function searchPoi(query: string): Promise<GeoPoint | null> {
  const feature = await mapbox("searchbox/v1/forward", { q: query, types: "poi" });
  if (!feature) return null;
  const [lng, lat] = feature.geometry.coordinates as [number, number];
  const props = feature.properties ?? {};
  const address = props.full_address ?? props.place_formatted;
  const name = props.name ?? query;
  return { lat, lng, label: address ? `${name}, ${address}` : name };
}

async function geocodeAddress(query: string): Promise<GeoPoint | null> {
  const q = foldTr(query).includes("izmir") ? query : `${query}, İzmir`;
  const feature = await mapbox("geocode/v6/forward", { q });
  if (!feature) return null;
  const [lng, lat] = feature.geometry.coordinates as [number, number];
  const props = feature.properties ?? {};
  return { lat, lng, label: props.full_address ?? props.name ?? q };
}

Deno.serve(createHandler({
  async userIdFromToken(jwt) {
    const { data, error } = await admin.auth.getUser(jwt);
    if (error) {
      const status = error.status ?? 0;
      if (status >= 400 && status < 500) return null;
      throw error;
    }
    return data.user?.id ?? null;
  },

  async extract(input, now) {
    if (!claude) throw new Error("ANTHROPIC_API_KEY yok");
    return await claudeDraft(claude, input, now, MODEL);
  },

  async matchVenue(name) {
    const { data, error } = await admin.rpc("match_venue", { p_name: name });
    if (error) throw new Error(`match_venue ${error.code}`);
    const row = (data as VenueMatch[] | null)?.[0];
    return row ?? null;
  },

  // Önce Search Box'ta POI (mekân) olarak, yoksa Geocoding v6 ile adres olarak
  // aranır: v6 mekân adını tanımaz, addaki sokağa ya da semte düşer
  // (eval/datasets/geocoding.jsonl: v6 %13, POI önce %87 isabet).
  async geocode(query): Promise<GeoPoint | null> {
    if (!MAPBOX_TOKEN || query.trim().length === 0) return null;
    return await searchPoi(query) ?? await geocodeAddress(query);
  },
}));
