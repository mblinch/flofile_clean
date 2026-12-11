/**
 * AI captioning on FloFile's own Anthropic key.
 *
 * FloFile sends one photo's exchange (system prompt + messages, in the
 * Messages API shape) to `aiCaption`; this adds the key, calls Claude and
 * returns the answer. The key never leaves the server, so users add none.
 *
 * Secret (Secret Manager):
 *   ANTHROPIC_API_KEY
 *     firebase functions:secrets:set ANTHROPIC_API_KEY
 *
 * Firestore:
 *   config/ai                       optional server settings:
 *     enabled: boolean                open to every signed-in user
 *                                     (default false: admins only)
 *     model: string                   default "claude-haiku-5-5"
 *     monthlyRequestLimit: number     per user, default 10000
 *   users/{uid}/aiUsage/{YYYY-MM}   requests and tokens used (Admin SDK only)
 *
 * The model, the answer format and the size of a request are fixed here,
 * and each user has a monthly cap, so a signed-in account cannot use this
 * as a general-purpose Claude endpoint or run up the bill.
 */

import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { defineSecret } from "firebase-functions/params";

const ANTHROPIC_API_KEY = defineSecret("ANTHROPIC_API_KEY");

const DEFAULT_MODEL = "claude-haiku-5-5";
const DEFAULT_MONTHLY_REQUESTS = 10000;

const MAX_SYSTEM_CHARS = 60_000;
const MAX_MESSAGES = 9;
const MAX_IMAGES = 4;
const MAX_IMAGE_B64_CHARS = 1_500_000;
const MAX_TEXT_CHARS = 20_000;

/** The one answer shape FloFile's captioner reads. */
const ANSWER_SCHEMA = {
  type: "object",
  properties: {
    action: { type: "string", enum: ["caption", "custom", "skip", "zoom"] },
    players: {
      type: "array",
      items: {
        type: "object",
        properties: {
          number: { type: "string" },
          team: { type: "string", enum: ["home", "away"] },
        },
        required: ["number", "team"],
        additionalProperties: false,
      },
    },
    verb: { anyOf: [{ type: "string" }, { type: "null" }] },
    verb_applies_to: { type: "string", enum: ["all", "first"] },
    timing: { anyOf: [{ type: "string" }, { type: "null" }] },
    text: { anyOf: [{ type: "string" }, { type: "null" }] },
    crop: {
      anyOf: [
        {
          type: "object",
          properties: {
            x: { type: "number" },
            y: { type: "number" },
            w: { type: "number" },
            h: { type: "number" },
          },
          required: ["x", "y", "w", "h"],
          additionalProperties: false,
        },
        { type: "null" },
      ],
    },
    reason: { type: "string" },
  },
  required: [
    "action",
    "players",
    "verb",
    "verb_applies_to",
    "timing",
    "text",
    "crop",
    "reason",
  ],
  additionalProperties: false,
};

type Block = Record<string, unknown>;
type Message = { role: "user" | "assistant"; content: Block[] };

/**
 * Checks the client's messages are a short user/assistant exchange of text,
 * JPEGs and the assistant's own returned blocks. Throws invalid-argument.
 */
export function validateMessages(raw: unknown): Message[] {
  const bad = (why: string) => new HttpsError("invalid-argument", why);
  if (!Array.isArray(raw) || raw.length === 0 || raw.length > MAX_MESSAGES) {
    throw bad(`messages: 1 to ${MAX_MESSAGES} expected`);
  }
  let images = 0;
  const out: Message[] = [];
  raw.forEach((m, i) => {
    const role = i % 2 === 0 ? "user" : "assistant";
    if (!m || typeof m !== "object" || (m as Message).role !== role) {
      throw bad("messages must alternate user and assistant, user first");
    }
    const content = (m as Message).content;
    if (!Array.isArray(content) || content.length === 0) {
      throw bad("message content must be a list of blocks");
    }
    for (const b of content) {
      if (!b || typeof b !== "object") throw bad("bad content block");
      const type = (b as Block).type;
      if (role === "assistant") {
        // Returned as Claude sent them (thinking blocks included).
        if (type !== "text" && type !== "thinking" && type !== "redacted_thinking") {
          throw bad(`assistant block "${String(type)}" not allowed`);
        }
        continue;
      }
      if (type === "text") {
        const text = (b as Block).text;
        if (typeof text !== "string" || text.length > MAX_TEXT_CHARS) {
          throw bad("text block too long");
        }
      } else if (type === "image") {
        const src = (b as Block).source as Block | undefined;
        if (
          !src ||
          src.type !== "base64" ||
          src.media_type !== "image/jpeg" ||
          typeof src.data !== "string" ||
          src.data.length > MAX_IMAGE_B64_CHARS
        ) {
          throw bad("image must be a base64 JPEG under about 1 MB");
        }
        if (++images > MAX_IMAGES) throw bad(`at most ${MAX_IMAGES} images`);
      } else {
        throw bad(`user block "${String(type)}" not allowed`);
      }
    }
    out.push({ role, content: content as Block[] });
  });
  if (out.length % 2 === 0) throw bad("the last message must be from user");
  return out;
}

function monthKey(now = new Date()): string {
  return `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, "0")}`;
}

type Auth = { uid: string; token?: { email?: string; admin?: boolean } };

export function makeAiCaption(isAdmin: (auth: Auth) => boolean) {
  return onCall(
    {
      region: "us-central1",
      secrets: [ANTHROPIC_API_KEY],
      timeoutSeconds: 120,
      memory: "256MiB",
    },
    async (request) => {
      const auth = request.auth;
      if (!auth?.uid) {
        throw new HttpsError("unauthenticated", "Sign in required");
      }
      const db = getFirestore();
      const config = (await db.doc("config/ai").get()).data() ?? {};
      if (config.enabled !== true && !isAdmin(auth)) {
        throw new HttpsError(
          "permission-denied",
          "AI captioning is not open to this account yet."
        );
      }

      const system = request.data?.system;
      if (
        typeof system !== "string" ||
        system.length === 0 ||
        system.length > MAX_SYSTEM_CHARS
      ) {
        throw new HttpsError("invalid-argument", "system prompt required");
      }
      const messages = validateMessages(request.data?.messages);

      const limit =
        typeof config.monthlyRequestLimit === "number"
          ? config.monthlyRequestLimit
          : DEFAULT_MONTHLY_REQUESTS;
      const usageRef = db.doc(`users/${auth.uid}/aiUsage/${monthKey()}`);
      const used = Number((await usageRef.get()).data()?.requests ?? 0);
      if (used >= limit) {
        throw new HttpsError(
          "resource-exhausted",
          `This month's AI captioning limit (${limit} requests) is used up.`
        );
      }

      const model =
        typeof config.model === "string" && config.model.trim()
          ? config.model.trim()
          : DEFAULT_MODEL;
      const res = await fetch("https://api.anthropic.com/v1/messages", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": ANTHROPIC_API_KEY.value(),
          "anthropic-version": "2026-10-21",
        },
        body: JSON.stringify({
          model,
          max_tokens: 4000,
          // Roster, verbs and rules repeat for every photo of a game.
          system: [
            { type: "text", text: system, cache_control: { type: "ephemeral" } },
          ],
          output_config: {
            effort: "low",
            format: { type: "json_schema", schema: ANSWER_SCHEMA },
          },
          messages,
        }),
      });
      const json = (await res.json().catch(() => null)) as Record<
        string,
        any
      > | null;
      if (!res.ok || !json) {
        // Never pass Anthropic's error text on: it can name the account.
        logger.error("aiCaption: Anthropic error", {
          status: res.status,
          type: json?.error?.type,
          message: json?.error?.message,
          uid: auth.uid,
        });
        if (res.status === 429 || res.status === 529) {
          throw new HttpsError(
            "unavailable",
            "The AI service is busy. Try again in a moment."
          );
        }
        throw new HttpsError("internal", "The AI service could not answer.");
      }

      const usage = json.usage ?? {};
      const inputTokens =
        Number(usage.input_tokens ?? 0) +
        Number(usage.cache_creation_input_tokens ?? 0) +
        Number(usage.cache_read_input_tokens ?? 0);
      const outputTokens = Number(usage.output_tokens ?? 0);
      await usageRef.set(
        {
          requests: FieldValue.increment(1),
          inputTokens: FieldValue.increment(inputTokens),
          outputTokens: FieldValue.increment(outputTokens),
          model,
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return {
        content: json.content ?? [],
        stop_reason: json.stop_reason ?? null,
        model: json.model ?? model,
        input_tokens: inputTokens,
        output_tokens: outputTokens,
      };
    }
  );
}
