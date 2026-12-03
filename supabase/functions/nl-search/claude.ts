// Claude ile soru -> SearchFilter çevirisi: prompt, şema ve istek gövdesi.
// index.ts (Edge Function) ve eval/nlsearch_eval.ts (ölçüm) aynı prompt'u
// buradan kullanır; prompt değişikliği iki yerde de geçerli olur.

import Anthropic from "npm:@anthropic-ai/sdk@1.14.0";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk@1.14.0/helpers/zod";
import { z } from "npm:zod@4.6.7";

import { CATEGORIES, sanitizeFilter, type SearchFilter, TIME_WINDOWS } from "./filter.ts";

export const DEFAULT_MODEL = "claude-haiku-5-5";

export const FilterSchema = z.object({
  categories: z.array(z.enum(CATEGORIES)),
  free_only: z.boolean(),
  max_price: z.number().nullable(),
  time_window: z.enum(TIME_WINDOWS),
  near_me: z.boolean(),
  radius_m: z.number().nullable(),
});

export const SYSTEM = `Sen İzmir etkinlik haritası uygulamasının arama ayrıştırıcısısın. Kullanıcının Türkçe (bazen İngilizce) sorusunu etkinlik filtresine çevirirsin. Yalnızca soruda açıkça istenen ya da güçlü biçimde ima edilen filtreleri doldur; tahmin yürütme.

Alanlar:
- categories: concert (konser, canlı müzik, caz, opera dışı müzik), theatre (tiyatro, opera, bale, müzikal), exhibition (sergi, müze, galeri), festival, standup (stand-up, komedi), workshop (atölye, kurs), cinema (film, gösterim), talk (söyleşi, konferans, panel), sports (spor, maç, koşu, yoga), family (çocuk, aile), party (parti, DJ), other. Kategori belirtilmemişse boş liste.
- free_only: "ücretsiz", "bedava", "parasız" gibi ifadelerde true.
- max_price: "200 TL altı", "en fazla 300 lira" gibi bir üst sınır varsa TL cinsinden sayı; yoksa null. "Ucuz" gibi belirsiz ifadeler için null.
- time_window: tonight (bu akşam, bu gece, akşam), today (bugün), tomorrow (yarın, yarın akşam), this_weekend (hafta sonu, cumartesi, pazar), this_week (bu hafta), upcoming (zaman belirtilmemiş).
- near_me: "yakınımda", "yakında", "civarda", "etrafımda", "yürüme mesafesinde" ya da bir mesafe verildiyse true. Bir semt adı (ör. Alsancak) tek başına near_me değildir.
- radius_m: mesafe verildiyse metre ("3 km" -> 3000, "yürüme mesafesi" -> 1500); yoksa null.`;

/** İstanbul saatiyle "26 Kasım 2026 Perşembe 14:05" — "bu akşam" gibi ifadeler için bağlam. */
export function istanbulNow(now: Date): string {
  return new Intl.DateTimeFormat("tr-TR", {
    timeZone: "Europe/Istanbul",
    dateStyle: "full",
    timeStyle: "short",
  }).format(now);
}

/** messages.parse gövdesi (format hariç); önbellek anahtarı da bundan üretilir. */
export function filterRequest(query: string, now: Date, model = DEFAULT_MODEL) {
  return {
    model,
    max_tokens: 2048,
    system: SYSTEM,
    messages: [{
      role: "user" as const,
      content: `Şu an (İzmir): ${istanbulNow(now)}\nSoru: ${query}`,
    }],
  };
}

/** Claude'dan filtre ister. Ret ya da boş çıktıda null; API hataları fırlatılır. */
export async function claudeFilter(
  client: Anthropic,
  query: string,
  now: Date,
  model = DEFAULT_MODEL,
): Promise<SearchFilter | null> {
  const response = await client.messages.parse({
    ...filterRequest(query, now, model),
    output_config: { effort: "low", format: zodOutputFormat(FilterSchema) },
  });
  if (response.stop_reason === "refusal" || !response.parsed_output) return null;
  return sanitizeFilter(response.parsed_output);
}
