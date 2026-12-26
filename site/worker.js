import { landingPage } from "./page.js";
import { makeDisk } from "./public/concept/disk.js";
import { documentHtml } from "./public/concept/document.js";
import { serveShot, SHOT_PATH } from "./shot-store.js";

const HTML_HEADERS = { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300" };
/** Where the concept's page takes its text. */
const DOCUMENTS = "<!-- documents -->";
let documents;

/** The concept's page with its text in it, for visitors without scripts and for search engines. */
async function conceptPage(request, assets) {
  // Asked for whole: the file's validators don't cover the text put into it.
  const file = await assets.fetch(new Request(new URL("/concept/", request.url)));
  if (!file.ok) return file;
  documents ??= documentHtml(makeDisk());
  const html = (await file.text()).replace(DOCUMENTS, () => documents);
  // Revalidated like the scripts beside it, which expect this version's elements.
  const headers = { ...HTML_HEADERS, "cache-control": "public, max-age=0, must-revalidate" };
  return new Response(request.method === "HEAD" ? null : html, { headers });
}

/**
 * Serves the landing page at "/" and the concept's at "/concept/", which wrangler.json sends
 * here first, and the screenshots from R2. Files in public/ are served by Cloudflare before
 * this runs.
 */
export default {
  async fetch(request, env) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET, HEAD" } });
    }
    const { pathname } = new URL(request.url);
    if (pathname === "/concept/") return conceptPage(request, env.ASSETS);
    if (SHOT_PATH.test(pathname)) return serveShot(request, env.SHOTS);
    if (pathname !== "/" && pathname !== "/index.html") {
      return new Response("Not Found", { status: 404 });
    }
    return new Response(request.method === "HEAD" ? null : landingPage(), { headers: HTML_HEADERS });
  }
};
