/**
 * Paddle Billing webhooks + device seat enforcement.
 *
 * Secrets (Firebase functions config / Secret Manager):
 *   PADDLE_WEBHOOK_SECRET  – notification destination endpoint secret
 *   PADDLE_API_KEY         – optional; for future customer portal links
 *
 * Firestore:
 *   users/{uid}/billing/current
 *   users/{uid}/billingEvents/{eventId}    (idempotency)
 *   users/{uid}/devices/{deviceId}
 *   config/billing                         (optional server toggles)
 */

import { createHmac, timingSafeEqual } from "crypto";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { HttpsError, onCall, onRequest } from "firebase-functions/v2/https";

const MAX_DESKTOP = 2;
const MAX_IOS = 1;
const MAX_ANDROID = 1;

type PlatformKind = "desktop" | "ios" | "android";

function platformKind(platform: string): PlatformKind {
  const p = (platform || "").toLowerCase();
  if (p === "ios") return "ios";
  if (p === "android") return "android";
  return "desktop";
}

function maxForKind(kind: PlatformKind): number {
  switch (kind) {
    case "ios":
      return MAX_IOS;
    case "android":
      return MAX_ANDROID;
    default:
      return MAX_DESKTOP;
  }
}

/** Verify Paddle-Signature (ts + h1 HMAC-SHA256). */
export function verifyPaddleSignature(
  rawBody: string,
  signatureHeader: string | undefined,
  secret: string,
  maxAgeSec = 300
): boolean {
  if (!signatureHeader || !secret) return false;
  const parts = Object.fromEntries(
    signatureHeader.split(";").map((p) => {
      const [k, ...rest] = p.trim().split("=");
      return [k, rest.join("=")];
    })
  );
  const ts = parts["ts"];
  const h1 = parts["h1"];
  if (!ts || !h1) return false;

  const age = Math.abs(Date.now() / 1000 - Number(ts));
  if (!Number.isFinite(age) || age > maxAgeSec) return false;

  const payload = `${ts}:${rawBody}`;
  const expected = createHmac("sha256", secret).update(payload).digest("hex");
  try {
    const a = Buffer.from(expected, "hex");
    const b = Buffer.from(h1, "hex");
    if (a.length !== b.length) return false;
    return timingSafeEqual(a, b);
  } catch {
    return false;
  }
}

function mapSubscriptionStatus(status: string | undefined): string {
  switch ((status || "").toLowerCase()) {
    case "trialing":
      return "trialing";
    case "active":
      return "active";
    case "past_due":
      return "past_due";
    case "paused":
      return "paused";
    case "canceled":
      return "canceled";
    default:
      return status || "unknown";
  }
}

function extractFirebaseUid(data: Record<string, unknown>): string | null {
  const custom = data["custom_data"];
  if (custom && typeof custom === "object") {
    const c = custom as Record<string, unknown>;
    const uid =
      c["firebase_uid"] ?? c["firebaseUid"] ?? c["uid"] ?? c["user_id"];
    if (typeof uid === "string" && uid.trim()) return uid.trim();
  }
  return null;
}

async function resolveUidFromCustomerEmail(
  email: string | undefined
): Promise<string | null> {
  if (!email) return null;
  try {
    const user = await getAuth().getUserByEmail(email);
    return user.uid;
  } catch {
    return null;
  }
}

async function upsertBilling(
  uid: string,
  patch: Record<string, unknown>
): Promise<void> {
  const ref = getFirestore().doc(`users/${uid}/billing/current`);
  await ref.set(
    {
      ...patch,
      updatedAtMs: Date.now(),
      updatedAt: FieldValue.serverTimestamp(),
    },
    { merge: true }
  );
}

async function handleSubscriptionEvent(
  eventId: string,
  eventType: string,
  data: Record<string, unknown>
): Promise<void> {
  let uid = extractFirebaseUid(data);
  if (!uid) {
    const customer = data["customer"] as Record<string, unknown> | undefined;
    const email =
      (typeof data["customer_email"] === "string"
        ? data["customer_email"]
        : undefined) ||
      (typeof customer?.["email"] === "string"
        ? (customer.email as string)
        : undefined);
    uid = await resolveUidFromCustomerEmail(email);
  }
  if (!uid) {
    logger.warn("billing webhook: no firebase uid", { eventId, eventType });
    return;
  }

  const eventRef = getFirestore().doc(`users/${uid}/billingEvents/${eventId}`);
  const prior = await eventRef.get();
  if (prior.exists) {
    logger.info("billing webhook: duplicate skipped", { eventId });
    return;
  }

  const status = mapSubscriptionStatus(
    typeof data["status"] === "string" ? data["status"] : undefined
  );
  const items = Array.isArray(data["items"]) ? data["items"] : [];
  const firstItem = items[0] as Record<string, unknown> | undefined;
  const price = firstItem?.["price"] as Record<string, unknown> | undefined;
  const priceId =
    (typeof price?.["id"] === "string" ? price.id : undefined) ||
    (typeof firstItem?.["price_id"] === "string"
      ? (firstItem.price_id as string)
      : undefined);

  let currentPeriodEnd: number | null = null;
  const currentBilling =
    data["current_billing_period"] as Record<string, unknown> | undefined;
  if (currentBilling && typeof currentBilling["ends_at"] === "string") {
    const ms = Date.parse(currentBilling["ends_at"] as string);
    if (!Number.isNaN(ms)) currentPeriodEnd = ms;
  }

  if (
    eventType === "subscription.canceled" ||
    eventType.endsWith(".canceled")
  ) {
    // Keep canceled status; access ends at period end if cancel_at_period_end.
  }

  await upsertBilling(uid, {
    status:
      eventType === "subscription.canceled" ? "canceled" : status,
    subscriptionId:
      typeof data["id"] === "string" ? data["id"] : FieldValue.delete(),
    customerId:
      typeof data["customer_id"] === "string"
        ? data["customer_id"]
        : FieldValue.delete(),
    priceId: priceId || FieldValue.delete(),
    cancelAtPeriodEnd: data["scheduled_change"] != null,
    currentPeriodEnd: currentPeriodEnd,
    lastEventType: eventType,
    lastEventId: eventId,
  });

  await eventRef.set({
    eventType,
    receivedAtMs: Date.now(),
    receivedAt: FieldValue.serverTimestamp(),
  });
}

export const paddleWebhook = onRequest(
  {
    region: "us-central1",
    cors: false,
    // secrets: ["PADDLE_WEBHOOK_SECRET"], // enable after `firebase functions:secrets:set`
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).send("Method Not Allowed");
      return;
    }

    const secret =
      process.env.PADDLE_WEBHOOK_SECRET ||
      process.env.PADDLE_NOTIFICATION_SECRET ||
      "";
    const rawBody =
      typeof req.rawBody !== "undefined"
        ? req.rawBody.toString("utf8")
        : typeof req.body === "string"
          ? req.body
          : JSON.stringify(req.body ?? {});

    const signature = req.get("paddle-signature") || undefined;
    if (!secret) {
      logger.error("PADDLE_WEBHOOK_SECRET not configured");
      res.status(500).send("misconfigured");
      return;
    }
    if (!verifyPaddleSignature(rawBody, signature, secret)) {
      res.status(400).send("invalid signature");
      return;
    }

    let body: Record<string, unknown>;
    try {
      body = typeof req.body === "object" && req.body
        ? (req.body as Record<string, unknown>)
        : JSON.parse(rawBody);
    } catch {
      res.status(400).send("invalid json");
      return;
    }

    const eventType = String(body["event_type"] || body["eventType"] || "");
    const eventId = String(body["event_id"] || body["eventId"] || "");
    const data = (body["data"] || {}) as Record<string, unknown>;

    try {
      if (eventType.startsWith("subscription.")) {
        await handleSubscriptionEvent(eventId || `anon_${Date.now()}`, eventType, data);
      } else if (eventType === "transaction.completed") {
        // Subscription events are authoritative; log only.
        logger.info("transaction.completed", { eventId });
      }
      res.status(200).send("ok");
    } catch (e) {
      logger.error("paddle webhook failed", e);
      res.status(500).send("error");
    }
  }
);

type DeviceDoc = {
  id: string;
  platform?: unknown;
  name?: unknown;
  lastSeenAtMs?: unknown;
  createdAtMs?: unknown;
  active?: unknown;
};

async function listActiveDevices(uid: string): Promise<DeviceDoc[]> {
  const snap = await getFirestore()
    .collection(`users/${uid}/devices`)
    .where("active", "==", true)
    .get();
  return snap.docs.map((d) => ({
    id: d.id,
    ...(d.data() as Omit<DeviceDoc, "id">),
  }));
}

export const registerDevice = onCall(
  { region: "us-central1" },
  async (request) => {
    if (!request.auth?.uid) {
      throw new HttpsError("unauthenticated", "Sign in required");
    }
    const uid = request.auth.uid;
    const deviceId = String(request.data?.deviceId || "").trim();
    const platform = String(request.data?.platform || "desktop").trim();
    const name = String(request.data?.name || "Device").trim() || "Device";
    if (!deviceId) {
      throw new HttpsError("invalid-argument", "deviceId required");
    }

    const kind = platformKind(platform);
    const ref = getFirestore().doc(`users/${uid}/devices/${deviceId}`);
    const existing = await ref.get();
    if (existing.exists && existing.data()?.active !== false) {
      await ref.set(
        {
          platform,
          name,
          active: true,
          lastSeenAtMs: Date.now(),
          lastSeenAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      return { ok: true, created: false };
    }

    const active = await listActiveDevices(uid);
    const sameKind = active.filter(
      (d) => platformKind(String(d.platform || "")) === kind
    );
    if (sameKind.length >= maxForKind(kind)) {
      throw new HttpsError(
        "resource-exhausted",
        `Device limit reached for ${kind}. Deactivate another device in Settings.`,
        {
          devices: active.map((d) => ({
            id: d.id,
            platform: d.platform,
            name: d.name,
            active: true,
            lastSeenAtMs: d.lastSeenAtMs,
            createdAtMs: d.createdAtMs,
          })),
        }
      );
    }

    const now = Date.now();
    await ref.set({
      platform,
      name,
      active: true,
      createdAtMs: existing.exists
        ? existing.data()?.createdAtMs ?? now
        : now,
      createdAt: FieldValue.serverTimestamp(),
      lastSeenAtMs: now,
      lastSeenAt: FieldValue.serverTimestamp(),
    });
    return { ok: true, created: true };
  }
);

export const deactivateDevice = onCall(
  { region: "us-central1" },
  async (request) => {
    if (!request.auth?.uid) {
      throw new HttpsError("unauthenticated", "Sign in required");
    }
    const uid = request.auth.uid;
    const deviceId = String(request.data?.deviceId || "").trim();
    if (!deviceId) {
      throw new HttpsError("invalid-argument", "deviceId required");
    }
    await getFirestore().doc(`users/${uid}/devices/${deviceId}`).set(
      {
        active: false,
        deactivatedAtMs: Date.now(),
        deactivatedAt: FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
    return { ok: true };
  }
);

export const deleteMyAccount = onCall(
  { region: "us-central1" },
  async (request) => {
    if (!request.auth?.uid) {
      throw new HttpsError("unauthenticated", "Sign in required");
    }
    const uid = request.auth.uid;

    const db = getFirestore();
    // Delete known subcollections (prefs, billing, devices).
    const paths = [
      `users/${uid}/preferences`,
      `users/${uid}/billingEvents`,
      `users/${uid}/billing`,
      `users/${uid}/devices`,
    ];
    for (const colPath of paths) {
      const snap = await db.collection(colPath).get();
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      if (!snap.empty) await batch.commit();
    }
    // Parent user doc if any.
    await db.doc(`users/${uid}`).delete().catch(() => undefined);

    await getAuth().deleteUser(uid);
    return { ok: true };
  }
);
