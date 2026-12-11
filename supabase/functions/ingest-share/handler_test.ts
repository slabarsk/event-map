// Çalıştırma: deno test supabase/functions
import { assertEquals } from "jsr:@std/assert@1";

import { type Draft, draftRequest, istanbulNow, type RawDraft, sanitizeDraft, type ShareInput } from "./extract.ts";
import { createHandler, MAX_CAPTION, normalizeSourceUrl, type ShareDeps } from "./handler.ts";

const USER_JWT = "user-jwt";
const USER_ID = "00000000-0000-0000-0000-0000000000a1";
const PNG = "iVBORw0KGgo="; // geçerli base64, içerik önemsiz
const CAPTION = "Cuma 21:00'de Alsancak Sahne'de akustik konser! Giriş 250 TL.";

const DRAFT: Draft = {
  title: "Akustik Konser",
  description: null,
  starts_at: "2026-12-11T18:00:00.000Z",
  ends_at: null,
  venue_name: "Alsancak Sahne",
  address: "Alsancak",
  category: "concert",
  price_min: 250,
  price_max: 250,
  is_free: false,
  ticket_url: null,
  requires_registration: false,
  city: "izmir",
  in_izmir: true,
};

function fakeDeps(overrides: Partial<ShareDeps> = {}) {
  const calls = { extract: [] as ShareInput[], match: [] as string[], geocode: [] as string[] };
  const deps: ShareDeps = {
    userIdFromToken: (jwt) => Promise.resolve(jwt === USER_JWT ? USER_ID : null),
    extract: (input) => {
      calls.extract.push(input);
      return Promise.resolve(DRAFT);
    },
    matchVenue: (name) => {
      calls.match.push(name);
      return Promise.resolve(null);
    },
    geocode: (q) => {
      calls.geocode.push(q);
      return Promise.resolve({ lat: 38.437, lng: 27.143, label: "Alsancak, Konak, İzmir" });
    },
    now: () => new Date("2026-12-07T12:00:00Z"),
    ...overrides,
  };
  return { deps, calls };
}

function request(
  body: unknown,
  init: { method?: string; auth?: string | null; raw?: string } = {},
): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  const auth = init.auth === undefined ? `Bearer ${USER_JWT}` : init.auth;
  if (auth !== null) headers.set("Authorization", auth);
  const method = init.method ?? "POST";
  return new Request("http://localhost/ingest-share", {
    method,
    headers,
    body: method === "GET" ? undefined : (init.raw ?? JSON.stringify(body)),
  });
}

async function call(deps: ShareDeps, req: Request) {
  const res = await createHandler(deps)(req);
  const text = await res.text();
  return { status: res.status, body: text.startsWith("{") ? JSON.parse(text) : text };
}

function quiet(): () => void {
  const [err, warn] = [console.error, console.warn];
  console.error = () => {};
  console.warn = () => {};
  return () => {
    console.error = err;
    console.warn = warn;
  };
}

// ---------------------------------------------------------------- yetki ve istek

Deno.test("OPTIONS 200, GET 405", async () => {
  const { deps } = fakeDeps();
  assertEquals((await call(deps, request(null, { method: "OPTIONS" }))).status, 200);
  assertEquals((await call(deps, request(null, { method: "GET" }))).status, 405);
});

Deno.test("Authorization yoksa ya da anon anahtarıysa 401, Claude çağrılmaz", async () => {
  const { deps, calls } = fakeDeps();
  assertEquals((await call(deps, request({ caption: CAPTION }, { auth: null }))).status, 401);
  assertEquals((await call(deps, request({ caption: CAPTION }, { auth: "Bearer anon-key" }))).status, 401);
  assertEquals(calls.extract.length, 0);
});

Deno.test("auth servisine ulaşılamazsa 503", async () => {
  const restore = quiet();
  try {
    const { deps } = fakeDeps({ userIdFromToken: () => Promise.reject(new Error("down")) });
    const res = await call(deps, request({ caption: CAPTION }));
    assertEquals(res.status, 503);
    assertEquals(res.body.error, "auth_unavailable");
  } finally {
    restore();
  }
});

Deno.test("geçersiz JSON 400", async () => {
  const { deps } = fakeDeps();
  assertEquals((await call(deps, request(null, { raw: "{bozuk" }))).status, 400);
  assertEquals((await call(deps, request([1, 2]))).status, 400);
});

Deno.test("yalnızca bağlantı: 422 needs_content, bağlantı normalize edilir", async () => {
  const { deps, calls } = fakeDeps();
  const res = await call(
    deps,
    request({ url: "Şuna bak https://www.instagram.com/p/DAbc123/?igsh=MTFrN2Rk&utm_source=ig" }),
  );
  assertEquals(res.status, 422);
  assertEquals(res.body.error, "needs_content");
  assertEquals(res.body.source_url, "https://www.instagram.com/p/DAbc123/");
  assertEquals(calls.extract.length, 0);
});

Deno.test("kısa açıklama tek başına yetmez", async () => {
  const { deps } = fakeDeps();
  assertEquals((await call(deps, request({ caption: "konser!" }))).status, 422);
});

Deno.test("geçersiz görsel 400", async () => {
  const { deps } = fakeDeps();
  for (
    const image of [
      { media_type: "image/svg+xml", data: PNG },
      { media_type: "image/png", data: "bu base64 değil!" },
      { media_type: "image/png", data: "" },
      "metin",
    ]
  ) {
    const res = await call(deps, request({ image }));
    assertEquals(res.status, 400, JSON.stringify(image));
    assertEquals(res.body.error, "invalid_image");
  }
});

Deno.test("çok uzun açıklama 400", async () => {
  const { deps } = fakeDeps();
  const res = await call(deps, request({ caption: "a".repeat(MAX_CAPTION + 1) }));
  assertEquals(res.status, 400);
  assertEquals(res.body.error, "caption_too_long");
});

// ---------------------------------------------------------------- çıkarım

Deno.test("görsel ve açıklama Claude'a gider, bağlantı izleme parametresiz", async () => {
  const { deps, calls } = fakeDeps();
  const res = await call(
    deps,
    request({
      url: "https://instagram.com/reel/XyZ?igsh=abc",
      caption: `  ${CAPTION}  `,
      image: { media_type: "image/png", data: PNG },
    }),
  );
  assertEquals(res.status, 200);
  assertEquals(calls.extract, [{
    url: "https://www.instagram.com/reel/XyZ/",
    caption: CAPTION,
    image: { mediaType: "image/png", data: PNG },
  }]);
  assertEquals(res.body.is_event, true);
  assertEquals(res.body.draft.title, "Akustik Konser");
  assertEquals(res.body.source_url, "https://www.instagram.com/reel/XyZ/");
});

Deno.test("Claude'a ulaşılamazsa 503 extract_unavailable", async () => {
  const restore = quiet();
  try {
    const { deps } = fakeDeps({ extract: () => Promise.reject(new Error("timeout")) });
    const res = await call(deps, request({ caption: CAPTION, url: "https://www.instagram.com/p/a/" }));
    assertEquals(res.status, 503);
    assertEquals(res.body.error, "extract_unavailable");
    assertEquals(res.body.source_url, "https://www.instagram.com/p/a/");
  } finally {
    restore();
  }
});

Deno.test("etkinlik olmayan gönderi: is_event false", async () => {
  const { deps, calls } = fakeDeps({ extract: () => Promise.resolve(null) });
  const res = await call(deps, request({ image: { media_type: "image/jpeg", data: PNG } }));
  assertEquals(res.status, 200);
  assertEquals(res.body, { is_event: false, draft: null, venue: null, source_url: null });
  assertEquals(calls.match.length, 0);
});

// ---------------------------------------------------------------- mekân

Deno.test("bilinen mekân eşleşirse geocoding yapılmaz", async () => {
  const known = { id: "v1", name: "Alsancak Sahne", address: "Kıbrıs Şehitleri", lat: 38.43, lng: 27.14 };
  const { deps, calls } = fakeDeps({ matchVenue: () => Promise.resolve(known) });
  const res = await call(deps, request({ caption: CAPTION }));
  assertEquals(res.body.venue, { ...known, match: "known" });
  assertEquals(calls.geocode.length, 0);
});

Deno.test("bilinmeyen İzmir mekânı geocode edilir ama kaydedilmez", async () => {
  const { deps, calls } = fakeDeps();
  const res = await call(deps, request({ caption: CAPTION }));
  assertEquals(calls.geocode, ["Alsancak Sahne, Alsancak"]);
  assertEquals(res.body.venue, {
    id: null,
    name: "Alsancak Sahne",
    address: "Alsancak",
    lat: 38.437,
    lng: 27.143,
    match: "geocoded",
  });
});

Deno.test("ad+adres bulunamazsa yalnızca adresle denenir", async () => {
  const { deps, calls } = fakeDeps({
    geocode: (q) => {
      calls.geocode.push(q);
      return Promise.resolve(q === "Alsancak" ? { lat: 38.4, lng: 27.1, label: "Alsancak" } : null);
    },
  });
  const res = await call(deps, request({ caption: CAPTION }));
  assertEquals(calls.geocode, ["Alsancak Sahne, Alsancak", "Alsancak"]);
  assertEquals(res.body.venue.match, "geocoded");
});

Deno.test("İzmir dışı etkinlikte geocoding yapılmaz", async () => {
  const { deps, calls } = fakeDeps({
    extract: () => Promise.resolve({ ...DRAFT, city: "elsewhere", in_izmir: false }),
  });
  const res = await call(deps, request({ caption: CAPTION }));
  assertEquals(res.body.venue.match, "none");
  assertEquals(res.body.draft.city, "elsewhere");
  assertEquals(res.body.draft.in_izmir, false);
  assertEquals(calls.geocode.length, 0);
});

Deno.test("şehir yazmıyorsa yine İzmir içinde aranır", async () => {
  const { deps, calls } = fakeDeps({
    extract: () => Promise.resolve({ ...DRAFT, address: null, city: "unstated", in_izmir: true }),
  });
  const res = await call(deps, request({ caption: CAPTION }));
  assertEquals(calls.geocode, ["Alsancak Sahne"]);
  assertEquals(res.body.draft.city, "unstated");
});

Deno.test("mekân servisi hata verse de taslak döner", async () => {
  const restore = quiet();
  try {
    const { deps } = fakeDeps({ matchVenue: () => Promise.reject(new Error("db")) });
    const res = await call(deps, request({ caption: CAPTION }));
    assertEquals(res.status, 200);
    assertEquals(res.body.venue.match, "none");
    assertEquals(res.body.venue.name, "Alsancak Sahne");
  } finally {
    restore();
  }
});

// ---------------------------------------------------------------- yardımcılar

Deno.test("normalizeSourceUrl", () => {
  assertEquals(normalizeSourceUrl(undefined), null);
  assertEquals(normalizeSourceUrl("bağlantı yok"), null);
  assertEquals(normalizeSourceUrl("javascript:alert(1)"), null);
  assertEquals(
    normalizeSourceUrl("https://www.instagram.com/p/C1/?img_index=2#x"),
    "https://www.instagram.com/p/C1/",
  );
  assertEquals(normalizeSourceUrl("http://m.instagram.com/p/C1"), "https://www.instagram.com/p/C1/");
  assertEquals(normalizeSourceUrl("https://bilet.example/etkinlik?id=5"), "https://bilet.example/etkinlik?id=5");
});

const RAW: RawDraft = {
  is_event: true,
  title: "  Ezgi Kaya   Akustik ",
  description: null,
  starts_at: "2026-12-11T21:00:00+03:00",
  ends_at: "2026-12-11T20:00:00+03:00",
  venue_name: "Alsancak Sahne",
  address: null,
  category: "concert",
  price_min: 400,
  price_max: 250,
  is_free: null,
  ticket_url: "javascript:alert(1)",
  requires_registration: false,
  city: "izmir",
};

Deno.test("sanitizeDraft: şehir durumu korunur, eski in_izmir ondan türer", () => {
  assertEquals([sanitizeDraft(RAW)!.city, sanitizeDraft(RAW)!.in_izmir], ["izmir", true]);
  const unstated = sanitizeDraft({ ...RAW, city: "unstated" })!;
  assertEquals([unstated.city, unstated.in_izmir], ["unstated", true]);
  const elsewhere = sanitizeDraft({ ...RAW, city: "elsewhere" })!;
  assertEquals([elsewhere.city, elsewhere.in_izmir], ["elsewhere", false]);
});

Deno.test("sanitizeDraft: metin, tarih, fiyat ve bağlantı temizlenir", () => {
  const d = sanitizeDraft(RAW)!;
  assertEquals(d.title, "Ezgi Kaya Akustik");
  assertEquals(d.starts_at, "2026-12-11T18:00:00.000Z");
  assertEquals(d.ends_at, null, "bitiş başlangıçtan önceyse atılır");
  assertEquals([d.price_min, d.price_max], [250, 400], "ters fiyatlar düzeltilir");
  assertEquals(d.is_free, false);
  assertEquals(d.ticket_url, null);
});

Deno.test("sanitizeDraft: ücretsizde fiyat yok, etkinlik değilse null", () => {
  assertEquals(sanitizeDraft({ ...RAW, is_free: true }), { ...sanitizeDraft(RAW)!, is_free: true, price_min: null, price_max: null });
  assertEquals(sanitizeDraft({ ...RAW, starts_at: "Cuma akşamı" })!.starts_at, null);
  assertEquals(sanitizeDraft({ ...RAW, is_event: false }), null);
});

Deno.test("draftRequest: görsel önce, metin sonra; görselsiz yalnızca metin", () => {
  const now = new Date("2026-12-07T12:05:00Z");
  assertEquals(istanbulNow(now), "2026-12-07 15:05");
  const withImage = draftRequest({ url: null, caption: "x", image: { mediaType: "image/png", data: PNG } }, now);
  const content = withImage.messages[0].content;
  assertEquals(content.map((b) => b.type), ["image", "text"]);
  const textOnly = draftRequest({ url: "https://www.instagram.com/p/a/", caption: CAPTION, image: null }, now);
  assertEquals(textOnly.messages[0].content.map((b) => b.type), ["text"]);
});
