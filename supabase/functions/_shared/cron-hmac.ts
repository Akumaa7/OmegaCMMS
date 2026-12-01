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

/** Produces the compact JSON representation shared by Edge Function and pg_net. */
export const canonicalJson = (value: unknown): string => JSON.stringify(value);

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
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(timestamp + "." + canonicalBody),
  );
  return equalHex(toHex(mac), signature.toLowerCase());
}
