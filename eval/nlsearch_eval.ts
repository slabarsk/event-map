// NL arama ölçümü (eval/run_eval.py --only nlsearch tarafından çağrılır).
//
// stdin:  { now, queries: [{id, query}], modes: ["rules", "claude"], cache_dir, use_cache }
// stdout: { results: { rules: {id: filter}, claude: {id: filter|null} }, usage }
//
// Üretimdeki kod kullanılır: kural tabanlı yol filter.ts, Claude yolu claude.ts
// (aynı prompt, şema ve sanitizeFilter). Claude yanıtları önbelleğe yazılır;
// aynı istek tekrar ücretlendirilmez.

import Anthropic from "npm:@anthropic-ai/sdk@1.14.0";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk@1.14.0/helpers/zod";
import { z } from "npm:zod@4.6.7";

import { FilterSchema, filterRequest } from "../supabase/functions/nl-search/claude.ts";
import { ruleBasedFilter, sanitizeFilter, type SearchFilter } from "../supabase/functions/nl-search/filter.ts";

interface Input {
  now: string;
  queries: Array<{ id: string; query: string }>;
  modes: string[];
  cache_dir: string;
  use_cache: boolean;
}

const input: Input = JSON.parse(await new Response(Deno.stdin.readable).text());
const now = new Date(input.now);
const usage = { api_calls: 0, cache_hits: 0, input_tokens: 0, output_tokens: 0 };
const results: Record<string, Record<string, SearchFilter | null>> = {};

async function sha256(text: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function readCache(path: string): Promise<unknown | undefined> {
  try {
    return JSON.parse(await Deno.readTextFile(path));
  } catch {
    return undefined;
  }
}

async function claudeRaw(client: Anthropic, query: string): Promise<unknown | null> {
  const request = filterRequest(query, now);
  const key = await sha256(JSON.stringify({ request, effort: "low", schema: z.toJSONSchema(FilterSchema) }));
  const path = `${input.cache_dir}/${key}.json`;
  if (input.use_cache) {
    const hit = await readCache(path) as { parsed: unknown } | undefined;
    if (hit) {
      usage.cache_hits++;
      return hit.parsed;
    }
  }
  const response = await client.messages.parse({
    ...request,
    output_config: { effort: "low", format: zodOutputFormat(FilterSchema) },
  });
  usage.api_calls++;
  usage.input_tokens += response.usage.input_tokens;
  usage.output_tokens += response.usage.output_tokens;
  const parsed = response.stop_reason === "refusal" ? null : response.parsed_output ?? null;
  await Deno.mkdir(input.cache_dir, { recursive: true });
  await Deno.writeTextFile(
    path,
    JSON.stringify({ model: request.model, stop_reason: response.stop_reason, parsed, usage: response.usage }),
  );
  return parsed;
}

if (input.modes.includes("rules")) {
  results.rules = Object.fromEntries(input.queries.map((q) => [q.id, ruleBasedFilter(q.query)]));
}

if (input.modes.includes("claude")) {
  const client = new Anthropic({ maxRetries: 3 });
  results.claude = {};
  // Küçük paralellik: rate limit'e takılmadan makul süre.
  const queue = [...input.queries];
  const worker = async () => {
    for (let q = queue.shift(); q; q = queue.shift()) {
      try {
        const raw = await claudeRaw(client, q.query);
        results.claude[q.id] = raw === null ? null : sanitizeFilter(raw);
      } catch (error) {
        console.error(`nlsearch ${q.id}: ${(error as Error).message}`);
        results.claude[q.id] = null;
      }
    }
  };
  await Promise.all([worker(), worker(), worker(), worker()]);
}

console.log(JSON.stringify({ results, usage }));
