import { landingPage } from "./page.js";
import { makeDisk } from "./public/immersive/disk.js";
import { documentHtml } from "./public/immersive/document.js";

const HTML_HEADERS = { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300" };
/** Where Immersive's page takes its text. */
const DOCUMENTS = "<!-- documents -->";
let documents;

/** Immersive's page with its text in it, for visitors without scripts and for search engines. */
async function immersivePage(request, assets) {
  // Asked for whole: the file's validators don't cover the text put into it.
  const file = await assets.fetch(new Request(new URL("/immersive/", request.url)));
  if (!file.ok) return file;
  documents ??= documentHtml(makeDisk());
  const html = (await file.text()).replace(DOCUMENTS, () => documents);
  // Revalidated like the scripts beside it, which expect this version's elements.
  const headers = { ...HTML_HEADERS, "cache-control": "public, max-age=0, must-revalidate" };
  return new Response(request.method === "HEAD" ? null : html, { headers });
}

/**
 * Serves the landing page at "/" and Immersive's at "/immersive/", which wrangler.json sends
 * here first. Other files in public/ are served by Cloudflare before this runs.
 */
export default {
  async fetch(request, env) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET, HEAD" } });
    }
    const { pathname, search } = new URL(request.url);
    if (pathname === "/concept" || pathname === "/concept/" || pathname === "/concept/index.html") {
      // With no fragment in Location, the browser carries the folder or file address over.
      return new Response(null, { status: 301, headers: { location: "/immersive/" + search } });
    }
    if (pathname === "/immersive/") return immersivePage(request, env.ASSETS);
    if (pathname !== "/" && pathname !== "/index.html") {
      return new Response("Not Found", { status: 404 });
    }
    return new Response(request.method === "HEAD" ? null : landingPage(), { headers: HTML_HEADERS });
  }
};
