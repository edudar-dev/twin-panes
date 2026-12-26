/** The path of a website screenshot: its view, theme and appearance, then its content's hash. */
export const SHOT_PATH = /^\/shots\/[a-z]+-[a-z]+-(?:light|dark)\.[0-9a-f]{16}\.webp$/;

/** Answers a request for a screenshot from the R2 bucket that holds them. */
export async function serveShot(request, bucket) {
  const object = await bucket[request.method === "HEAD" ? "head" : "get"](new URL(request.url).pathname.slice(1));
  if (!object) return new Response("Not Found", { status: 404 });
  // The name carries the content's hash, so what it names never changes.
  const headers = { "content-type": "image/webp", "cache-control": "public, max-age=31536000, immutable", etag: object.httpEtag };
  return new Response(request.method === "HEAD" ? null : object.body, { headers });
}
