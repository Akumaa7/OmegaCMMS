import { canonicalJson, isCronRotationPayload, verifyCronHmac } from "../_shared/cron-hmac.ts";

const assert = (condition: boolean, message: string) => {
  if (!condition) throw new Error(message);
};

const toHex = (value: ArrayBuffer) =>
  Array.from(new Uint8Array(value), (byte) => byte.toString(16).padStart(2, "0")).join("");

async function signatureFor(secret: string, timestamp: string, body: string) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return toHex(await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(timestamp + "." + body),
  ));
}

Deno.test("accepts valid signature after canonicalizing JSONB whitespace", async () => {
  const secret = "test-secret-with-at-least-20-characters";
  const nowMs = 1_800_000_000_000;
  const timestamp = String(Math.floor(nowMs / 1000));
  const parsed = JSON.parse('{"action": "rotate"}');
  const canonical = canonicalJson(parsed);
  const signature = await signatureFor(secret, timestamp, canonical);

  assert(canonical === '{"action":"rotate"}', "JSON canonicalization must remove JSONB whitespace");
  assert(await verifyCronHmac(secret, timestamp, signature, canonical, nowMs), "valid signature was rejected");
});

Deno.test("matches PostgreSQL JSONB key ordering recursively", () => {
  const parsed = JSON.parse('{"z":1,"aa":2,"b":3,"action":"rotate","é":4,"a":5,"nested":{"long":1,"x":2}}');
  const canonical = canonicalJson(parsed);
  assert(
    canonical === '{"a":5,"b":3,"z":1,"aa":2,"é":4,"action":"rotate","nested":{"x":2,"long":1}}',
    "canonical JSON must match PostgreSQL JSONB key ordering at every object depth",
  );
});

Deno.test("accepts only the exact cron rotation payload", () => {
  assert(isCronRotationPayload({ action: "rotate" }), "valid cron payload was rejected");
  assert(!isCronRotationPayload({ action: "rotate", extra: true }), "extra fields were accepted");
  assert(!isCronRotationPayload({ action: "status" }), "wrong action was accepted");
  assert(!isCronRotationPayload(null), "null payload was accepted");
  assert(!isCronRotationPayload(["rotate"]), "array payload was accepted");
});

Deno.test("rejects a body altered after signing", async () => {
  const secret = "test-secret-with-at-least-20-characters";
  const nowMs = 1_800_000_000_000;
  const timestamp = String(Math.floor(nowMs / 1000));
  const signature = await signatureFor(secret, timestamp, '{"action":"rotate"}');

  assert(!await verifyCronHmac(secret, timestamp, signature, '{"action":"status"}', nowMs), "altered body was accepted");
});

Deno.test("rejects expired timestamps", async () => {
  const secret = "test-secret-with-at-least-20-characters";
  const timestamp = "1799999000";
  const signature = await signatureFor(secret, timestamp, '{"action":"rotate"}');

  assert(!await verifyCronHmac(secret, timestamp, signature, '{"action":"rotate"}', 1_800_000_000_000), "expired signature was accepted");
});

Deno.test("rejects malformed signatures and timestamps", async () => {
  const nowMs = 1_800_000_000_000;
  const timestamp = String(Math.floor(nowMs / 1000));

  assert(!await verifyCronHmac("secret", timestamp, "not-a-signature", "{}", nowMs), "malformed signature was accepted");
  assert(!await verifyCronHmac("secret", "not-a-timestamp", "a".repeat(64), "{}", nowMs), "malformed timestamp was accepted");
});
