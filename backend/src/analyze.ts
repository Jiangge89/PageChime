import { CATALOG, type CatalogSound } from "./catalog";
import { GAP_ID_PATTERN, MAX_GAP_DESCRIPTION, type SoundGap } from "./gaps";
import type { TokenUsage } from "./usage";

export const MAX_TEXT_LENGTH = 1000;
export const MAX_CONTEXT_LENGTH = 1000;
const MAX_SOUNDS = 4;
const MAX_AMBIENCE = 3;
const MAX_UPCOMING = 6;
const MAX_MISSING = 2;
const MAX_GAP_TRIGGER = 60;

export interface AnalyzeRequest {
  text: string;
  context: string;
}

export interface SoundMatch {
  id: string;
  trigger: string;
}

export interface AnalyzeResult {
  sounds: SoundMatch[];
  /** Ambience for the current scene, or null to keep the current scene. */
  ambience: string[] | null;
  /** Sounds likely to be needed soon, so the app can download them early. */
  upcoming: string[];
}

/** The analysis plus what's only for the server. */
export interface Analysis extends AnalyzeResult {
  /** Sounds the text called for that the catalog lacks. Not sent to the app. */
  missing: SoundGap[];
}

export class UpstreamError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message);
  }
}

/** A set of sounds the LLM may choose from, with the prompt built for it. */
export class SoundCatalog {
  readonly oneShotIds: Set<string>;
  readonly ambienceIds: Set<string>;
  readonly systemPrompt: string;

  has(id: string): boolean {
    return this.oneShotIds.has(id) || this.ambienceIds.has(id);
  }

  constructor(readonly sounds: CatalogSound[]) {
    this.oneShotIds = new Set(sounds.filter((s) => !s.ambience).map((s) => s.id));
    this.ambienceIds = new Set(sounds.filter((s) => s.ambience).map((s) => s.id));
    this.systemPrompt = buildSystemPrompt(sounds);
  }
}

export function catalogSection(sounds: CatalogSound[], ambience: boolean): string {
  return sounds
    .filter((s) => Boolean(s.ambience) === ambience)
    .map((s) => `- ${s.id}: ${s.description}`)
    .join("\n");
}

function buildSystemPrompt(sounds: CatalogSound[]): string {
  return `You add sound effects, in real time, to a children's story that a parent is reading aloud. You receive the story read so far (context) and the newly read text.

One-shot sounds (play once when the new text describes them happening):
${catalogSection(sounds, false)}

Ambience beds (looping background for the current setting):
${catalogSection(sounds, true)}

Return JSON: {"sounds": [{"id": "sound_id", "trigger": "phrase"}], "ambience": ["sound_id"] or null, "upcoming": ["sound_id"], "missing": [{"id": "new_sound_id", "kind": "oneShot" or "ambience", "description": "...", "trigger": "phrase"}]}
Leave out "sounds", "upcoming" and "missing" when empty, and "ambience" when null, so most answers are just {}.

Rules:
- "sounds": one-shots for things happening in the NEW text only, never for things only in the context. Skip negated events, in any language (e.g. "not a dog", "没有狗", "冇隻狗", "no hay ningún perro", "犬はいない"). At most ${MAX_SOUNDS}.
- A one-shot must be the very thing in the story making that sound, not a word that merely appears or a loose association: a crackling fire is not a fire truck, wind howling is not a wolf. Check each sound's description against what is happening; if none truly fits, leave it out (and report it as missing): a wrong sound is worse than none.
- "trigger": the shortest phrase copied verbatim from the new text that identifies the sound, in the text's own language and script, never translated (accents, kana, kanji and Hangul as written; Traditional Chinese stays Traditional, Cantonese stays Cantonese).
- "ambience": 0-${MAX_AMBIENCE} ambience ids for where the story is at the end of the new text. Use the context to understand the setting, and keep the same set while the setting doesn't change. Return null if the new text says nothing about the setting. Return [] only if the story clearly moves somewhere quiet.
- "upcoming": 0-${MAX_UPCOMING} ids (one-shots or ambience) the new text doesn't trigger but the next pages probably will: sounds of characters and places already in the story and, if you recognise a well-known tale, of its later scenes (e.g. the giant in Jack and the Beanstalk). They are downloaded in advance, so prefer sounds specific to this story over generic ones like footsteps. Only when the new text brings in a new character, place or turn of events; otherwise leave it out.
- "missing": at most ${MAX_MISSING} sounds the new text clearly calls for that no id above fits, e.g. {"id": "trumpet_fanfare", "kind": "oneShot", "description": "a royal trumpet fanfare", "trigger": "the trumpets sounded"}. Report one whenever an animal, voice, object or place in the new text would make a distinct sound and no id is a real match, even if you return nothing else. Don't stand in a loosely related id (no magic_sparkle for a witch's cackle): report it as missing instead. Give a short new snake_case id, a short English description, and as "trigger" the shortest phrase from the new text that calls for it.
- Apart from "missing", only use ids from the lists above.`;
}

/** The sounds bundled in the app. */
export const BUNDLED_CATALOG = new SoundCatalog(CATALOG);

/** Validates and trims the request body; returns null if it's unusable. */
export function parseAnalyzeRequest(body: unknown): AnalyzeRequest | null {
  if (typeof body !== "object" || body === null) return null;
  const { text, context } = body as Record<string, unknown>;
  if (typeof text !== "string" || text.trim().length === 0) return null;
  if (context !== undefined && typeof context !== "string") return null;
  return {
    text: text.slice(0, MAX_TEXT_LENGTH),
    // Keep the end of the context: it's the part closest to the new text.
    context: (context ?? "").slice(-MAX_CONTEXT_LENGTH),
  };
}

export function buildUserMessage({ text, context }: AnalyzeRequest): string {
  return context ? `Story so far: ${context}\n\nNew text: ${text}` : `New text: ${text}`;
}

/** Keeps only well-formed, known sounds from the model's JSON output. */
export function sanitizeResult(content: string, catalog: SoundCatalog = BUNDLED_CATALOG): Analysis {
  let parsed: unknown;
  try {
    parsed = JSON.parse(content);
  } catch {
    throw new UpstreamError("model returned invalid JSON", 502);
  }
  const object = (typeof parsed === "object" && parsed !== null ? parsed : {}) as Record<string, unknown>;

  // One-shots are capped at MAX_SOUNDS. Ambience ids returned as sounds are
  // passed through too (the app adds them as beds), capped at MAX_AMBIENCE.
  const oneShots: SoundMatch[] = [];
  const inlineAmbience: SoundMatch[] = [];
  const seen = new Set<string>();
  for (const item of Array.isArray(object.sounds) ? object.sounds : []) {
    if (typeof item !== "object" || item === null) continue;
    const { id, trigger } = item as Record<string, unknown>;
    if (typeof id !== "string" || typeof trigger !== "string" || seen.has(id)) continue;
    const match = { id, trigger: trigger.slice(0, 200) };
    if (catalog.oneShotIds.has(id) && oneShots.length < MAX_SOUNDS) {
      seen.add(id);
      oneShots.push(match);
    } else if (catalog.ambienceIds.has(id) && inlineAmbience.length < MAX_AMBIENCE) {
      seen.add(id);
      inlineAmbience.push(match);
    }
  }

  let ambience: string[] | null = null;
  if (Array.isArray(object.ambience)) {
    ambience = [
      ...new Set(object.ambience.filter((id): id is string => typeof id === "string" && catalog.ambienceIds.has(id))),
    ];
    ambience = ambience.slice(0, MAX_AMBIENCE);
  }

  const chosen = new Set([...seen, ...(ambience ?? [])]);
  const upcoming = Array.isArray(object.upcoming)
    ? [...new Set(object.upcoming.filter((id): id is string => typeof id === "string" && catalog.has(id) && !chosen.has(id)))]
        .slice(0, MAX_UPCOMING)
    : [];

  return { sounds: [...oneShots, ...inlineAmbience], ambience, upcoming, missing: parseMissing(object.missing, catalog) };
}

export function parseMissing(value: unknown, catalog: SoundCatalog): SoundGap[] {
  const gaps: SoundGap[] = [];
  for (const item of Array.isArray(value) ? value : []) {
    if (typeof item !== "object" || item === null) continue;
    const { id, kind, description, trigger } = item as Record<string, unknown>;
    if (typeof id !== "string" || !GAP_ID_PATTERN.test(id) || catalog.has(id)) continue;
    if (kind !== "oneShot" && kind !== "ambience") continue;
    if (typeof description !== "string" || !description.trim()) continue;
    if (gaps.some((g) => g.id === id)) continue;
    const gap: SoundGap = { id, kind, description: description.trim().slice(0, MAX_GAP_DESCRIPTION) };
    if (typeof trigger === "string" && trigger.trim()) gap.trigger = trigger.trim().slice(0, MAX_GAP_TRIGGER);
    gaps.push(gap);
    if (gaps.length === MAX_MISSING) break;
  }
  return gaps;
}

export interface OpenAIOptions {
  apiKey: string;
  model: string;
  /** Told each call's token counts (for the cost dashboard and the daily cap). */
  onUsage?: (usage: TokenUsage, model: string) => void;
  catalog?: SoundCatalog;
  fetcher?: typeof fetch;
  timeoutMs?: number;
}

/** Part of a user message: text, or a picture sent at low detail. */
export type ContentPart = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string; detail: "low" } };

/**
 * gpt-4o / gpt-4.1 go through Chat Completions with temperature 0. The newer
 * models (gpt-5.x, the Luna ones) go through the Responses API: Chat
 * Completions never serves their requests that carry a picture from the
 * prompt cache, not even the same request twice, while the Responses API
 * caches the system prompt on every page (measured 2026-11-29; design doc
 * 8.4). They refuse temperature and take a reasoning effort, which we keep at
 * "none" so a call costs and takes about what it did before.
 */
export function usesResponsesAPI(model: string): boolean {
  return !/^gpt-(4|3)/.test(model);
}

/** The endpoint and body for one JSON-mode call. */
export function openAIRequest(
  model: string,
  system: string,
  user: string | ContentPart[],
  maxTokens: number,
): { url: string; body: Record<string, unknown> } {
  if (!usesResponsesAPI(model)) {
    return {
      url: "https://api.openai.com/v1/chat/completions",
      body: {
        model,
        messages: [
          { role: "system", content: system },
          { role: "user", content: user },
        ],
        temperature: 0,
        max_tokens: maxTokens,
        response_format: { type: "json_object" },
      },
    };
  }
  const content =
    typeof user === "string"
      ? user
      : user.map((part) =>
          part.type === "text"
            ? { type: "input_text", text: part.text }
            : { type: "input_image", image_url: part.image_url.url, detail: part.image_url.detail },
        );
  return {
    url: "https://api.openai.com/v1/responses",
    body: {
      model,
      // A system message rather than "instructions": JSON mode needs the
      // word "json" in the input, and only the system prompt has it.
      input: [
        { role: "system", content: system },
        { role: "user", content },
      ],
      max_output_tokens: maxTokens,
      reasoning: { effort: "none" },
      text: { format: { type: "json_object" } },
      // Nothing of the book is kept on OpenAI's side for later retrieval.
      store: false,
    },
  };
}

export interface OpenAIReply {
  // Chat Completions
  choices?: { message?: { content?: string } }[];
  // Responses
  output?: { type?: string; content?: { type?: string; text?: string }[] }[];
  usage?: {
    prompt_tokens?: number;
    completion_tokens?: number;
    prompt_tokens_details?: { cached_tokens?: number };
    input_tokens?: number;
    output_tokens?: number;
    input_tokens_details?: { cached_tokens?: number };
  };
}

export function replyText(json: OpenAIReply): string | undefined {
  const chat = json.choices?.[0]?.message?.content;
  if (typeof chat === "string") return chat;
  for (const item of json.output ?? []) {
    if (item.type !== "message") continue;
    const text = item.content?.find((part) => part.type === "output_text")?.text;
    if (typeof text === "string") return text;
  }
  return undefined;
}

/** Token counts of a reply from either API. */
export function replyUsage(json: OpenAIReply): TokenUsage | null {
  const u = json.usage;
  if (!u) return null;
  return {
    prompt: u.prompt_tokens ?? u.input_tokens ?? 0,
    cached: u.prompt_tokens_details?.cached_tokens ?? u.input_tokens_details?.cached_tokens ?? 0,
    output: u.completion_tokens ?? u.output_tokens ?? 0,
  };
}

/** One JSON-mode completion; returns the message content. */
export async function completeJSON(
  system: string,
  user: string | ContentPart[],
  options: OpenAIOptions & { maxTokens: number; label: string },
): Promise<string> {
  const fetcher = options.fetcher ?? fetch;
  const request = openAIRequest(options.model, system, user, options.maxTokens);
  let response: Response;
  try {
    response = await fetcher(request.url, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${options.apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(request.body),
      signal: AbortSignal.timeout(options.timeoutMs ?? 5000),
    });
  } catch (error) {
    const timedOut = error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError");
    throw new UpstreamError(timedOut ? "model timed out" : "model unreachable", timedOut ? 504 : 502);
  }

  if (!response.ok) {
    // Upstream rate limits pass through so the app can back off.
    throw new UpstreamError(`model returned ${response.status}`, response.status === 429 ? 429 : 502);
  }

  const json = (await response.json()) as OpenAIReply;
  // Token counts only, never text: what each call costs, and whether the
  // system prompt is being served from OpenAI's prompt cache.
  const usage = replyUsage(json);
  if (usage) {
    const { prompt, cached, output } = usage;
    options.onUsage?.(usage, options.model);
    console.log(`${options.label} tokens: prompt=${prompt} cached=${cached} output=${output}`);
  }
  const content = replyText(json);
  if (typeof content !== "string") throw new UpstreamError("model returned no content", 502);
  return content;
}

export async function analyzeWithOpenAI(request: AnalyzeRequest, options: OpenAIOptions): Promise<Analysis> {
  const catalog = options.catalog ?? BUNDLED_CATALOG;
  const content = await completeJSON(catalog.systemPrompt, buildUserMessage(request), {
    ...options,
    maxTokens: 280,
    label: "analyze",
  });
  return sanitizeResult(content, catalog);
}
