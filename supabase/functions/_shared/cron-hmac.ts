const toHex = (value: ArrayBuffer) =>
  Array.from(new Uint8Array(value), (byte) => byte.toString(16).padStart(2, "0")).join("");

const equalHex = (left: string, right: string) => {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index++) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
};

const encoder = new TextEncoder();

// PostgreSQL JSONB orders object keys by UTF-8 byte length, then byte value.
const compareJsonbKeys = (left: string, right: string): number => {
  const a = encoder.encode(left);
  const b = encoder.encode(right);
  if (a.length !== b.length) return a.length - b.length;
  for (let index = 0; index < a.length; index++) {
    if (a[index] !== b[index]) return a[index] - b[index];
  }
  return 0;
};

/** The cron endpoint accepts exactly one fixed operation, with no extra fields. */
export const isCronRotationPayload = (value: unknown): value is { action: "rotate" } =>
  value !== null &&
  typeof value === "object" &&
  !Array.isArray(value) &&
  Object.keys(value).length === 1 &&
  (value as Record<string, unknown>).action === "rotate";

/** Compact JSON with PostgreSQL JSONB-compatible object-key ordering. */
export const canonicalJson = (value: unknown): string => {
  if (Array.isArray(value)) {
    return `[${value.map((item) => canonicalJson(item)).join(",")}]`;
  }
  if (value !== null && typeof value === "object") {
    const object = value as Record<string, unknown>;
    return `{${Object.keys(object).sort(compareJsonbKeys).map((key) =>
      `${JSON.stringify(key)}:${canonicalJson(object[key])}`
    ).join(",")}}`;
  }
  return JSON.stringify(value) ?? "null";
};

export async function verifyCronHmac(
  secret: string,
  timestamp: string,
  signature: string,
  canonicalBody: string,
  nowMs = Date.now(),
): Promise<boolean> {
  const seconds = Number(timestamp);
  if (
    !Number.isSafeInteger(seconds) ||
    Math.abs(nowMs / 1000 - seconds) > 300 ||
    !/^[0-9a-f]{64}$/i.test(signature)
  ) return false;

  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(timestamp + "." + canonicalBody),
  );
  return equalHex(toHex(mac), signature.toLowerCase());
}
