import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { resolve, sep } from "node:path";
import { Readable } from "node:stream";
import { after } from "next/server";
import { handleApi } from "../../server/api.mjs";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const webRoot = resolve("flutter_app/build/web");
const background = resolve("assets/cinematic-background.jpg");
const types = {
  html: "text/html; charset=utf-8", js: "text/javascript; charset=utf-8",
  json: "application/json", wasm: "application/wasm", png: "image/png",
  jpg: "image/jpeg", ico: "image/x-icon", ttf: "font/ttf", otf: "font/otf",
  webp: "image/webp", css: "text/css; charset=utf-8",
};

async function asset(request, filename) {
  let file;
  try {
    file = await stat(filename);
    if (!file.isFile()) return new Response("Not found", { status: 404 });
  } catch (error) {
    if (error.code !== "ENOENT" && error.code !== "ENOTDIR") throw error;
    return new Response("Not found", { status: 404 });
  }
  const type = filename.split(".").at(-1);
  const tag = `W/"${file.size.toString(16)}-${Math.trunc(file.mtimeMs).toString(16)}"`;
  const headers = {
    "Content-Type": types[type] || "application/octet-stream",
    "Cache-Control": "public, no-cache",
    ETag: tag,
  };
  if (request.headers.get("if-none-match")?.split(",").map(value => value.trim()).includes(tag)) {
    return new Response(null, { status: 304, headers });
  }
  return new Response(request.method === "HEAD" ? null : Readable.toWeb(createReadStream(filename)), { headers });
}

async function dispatch(request, context) {
  const { path = [] } = await context.params;
  const pathname = "/" + path.join("/");
  if (request.method === "GET" || request.method === "HEAD") {
    if (pathname === "/" || (pathname === "/flutter" && !request.nextUrl.pathname.endsWith("/"))) {
      return new Response(null, { status: 307, headers: { Location: "/flutter/" + request.nextUrl.search } });
    }
    if (pathname === "/static/images/cinematic-background.jpg") return asset(request, background);
    if (path[0] === "profile" && path.length === 2 && /^\d{1,16}$/.test(path[1])) {
      return new Response(null, { status: 307, headers: { Location: `/flutter/profile/${path[1]}` } });
    }
    if (path[0] === "flutter") {
      if (path.length === 1) {
        for (const kind of ["movie", "profile"]) {
          const id = request.nextUrl.searchParams.get(kind);
          if (id && /^[1-9]\d{0,15}$/.test(id)) {
            return new Response(null, { status: 307, headers: { Location: `/flutter/${kind}/${id}` } });
          }
        }
      }
      if (path.slice(1).some(segment => segment.startsWith(".") || /[\\/:]/.test(segment))) {
        return new Response("Not found", { status: 404 });
      }
      const clientPath = path.slice(1).join("/");
      const isScreen = /^(?:discover|search|genres|thriller|trailers|trending|settings|profile|movie|actor|saved|recommendations|admin|membership)$/.test(clientPath)
        || clientPath === "membership/checkout"
        || /^(?:profile|movie|actor)\/[1-9]\d{0,15}$/.test(clientPath);
      const filename = resolve(webRoot, ...(path.length === 1 || isScreen ? ["index.html"] : path.slice(1)));
      if (!filename.startsWith(webRoot + sep)) return new Response("Not found", { status: 404 });
      return asset(request, filename);
    }
  }
  return handleApi(request, pathname, after);
}

export { dispatch as GET, dispatch as HEAD, dispatch as POST, dispatch as DELETE, dispatch as PUT, dispatch as PATCH };
