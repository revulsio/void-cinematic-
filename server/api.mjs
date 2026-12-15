import { NextResponse } from "next/server.js";
import * as auth from "./auth.mjs";
import { browse, details, genreIds, HttpError, itemById, person, searchSuggestions, shortPicks } from "./catalog.mjs";
import { first, query, timestampNow, transaction } from "./db.mjs";
import { recommendations } from "./recommendations.mjs";
import * as profile from "./profile.mjs";
import * as memberships from "./membership.mjs";

function integer(value, { low = 1, high = 9_999_999_999, required = false } = {}) {
  if ((value == null || value === "") && !required) return null;
  if (!["string", "number"].includes(typeof value) || !/^\d{1,10}$/.test(String(value))) {
    throw new HttpError(400, "Invalid numeric filter or ID.");
  }
  const result = Number(value);
  if (result < low || result > high) throw new HttpError(400, "Numeric value is out of range.");
  return result;
}

const movieId = value => integer(value, { required: true });

async function catalog({ params, language }) {
  const page = integer(params.get("page"), { high: 500 }) || 1;
  const range = { low: 1880, high: 2100 };
  const start = integer(params.get("y1"), range);
  const end = integer(params.get("y2"), range);
  const genre = params.get("genre") || "";
  if ((start && end && start > end) || (genre && !genreIds.has(genre))) throw new HttpError(400, "Check your year range and genre.");
  return browse({ q: (params.get("q") || "").slice(0, 200), genre, start, end, sort: params.get("sort") || "popular", page, language });
}

const picks = new Map([
  ["comedy", { genre: "Comedy" }],
  ["thriller", { genre: "Thriller" }],
  ["short", { short: true }],
]);

async function quickPicks({ params, language }) {
  const filter = picks.get(params.get("mood"));
  if (!filter) throw new HttpError(400, "Invalid movie preference.");
  const { items } = await browse({ ...filter, language });
  return { items: filter.short ? await shortPicks(items, language) : items.slice(0, 3) };
}

async function movieDetails({ params, language, user }) {
  const id = movieId(params.get("id"));
  const result = await details(id, language);
  const rows = user ? await query(`SELECT r.*, u.full_name, p.display_name, p.username AS profile_username, p.visibility, m.edited, m.spoiler
    FROM accounts_review r JOIN accounts_user u ON u.id = r.user_id
    LEFT JOIN void_profile p ON p.user_id = r.user_id
    LEFT JOIN void_review_meta m ON m.user_id = r.user_id AND m.movie_id = r.movie_id
    WHERE r.movie_id = ? AND u.is_active = TRUE AND (r.user_id = ? OR (
      EXISTS (SELECT 1 FROM void_profile_access WHERE owner_id = r.user_id AND viewer_id = ? AND blocked = FALSE)
      AND NOT EXISTS (SELECT 1 FROM void_profile_access WHERE owner_id = ? AND viewer_id = r.user_id AND blocked = TRUE)
    )) ORDER BY CASE WHEN r.user_id = ? THEN 0 ELSE 1 END, r.updated DESC LIMIT 50`,
  id, user.id, user.id, user.id, user.id) : [];
  const reviews = rows.flatMap(row => {
    const owner = String(row.user_id) === String(user?.id);
    const privacy = JSON.parse(row.visibility || "{}");
    if (!owner && (privacy.profile !== true || privacy.reviews !== true)) return [];
    return [{ who: row.display_name || row.full_name || "Void Cinema",
      isuser: true, rating: row.rating, summary: row.summary, owner, author: String(row.user_id),
      profile_id: Number(row.user_id), profile_username: row.profile_username || `member-${row.user_id}`,
      updated: row.updated, edited: !!row.edited, spoiler: !!row.spoiler }];
  });
  const saved = user ? await query("SELECT kind FROM accounts_savedmovie WHERE user_id = ? AND movie_id = ?", user.id, id) : [];
  return { ...result, reviews, mine: reviews.find(review => review.owner) ?? null, collection: saved.map(row => row.kind) };
}

async function saveMovie(context, body) {
  const user = auth.member(context);
  const id = movieId(body.movie_id);
  const kind = new Map([["watchlist", "WATCHLIST"], ["like", "LIKED"]]).get(body.action);
  if (!kind || typeof body.active !== "boolean") throw new HttpError(400, "Invalid collection action.");
  if (body.active) {
    await query(`INSERT INTO accounts_savedmovie (user_id, movie_id, kind, created_at)
      VALUES (?, ?, ?, ?) ON CONFLICT (user_id, movie_id, kind) DO NOTHING`, user.id, id, kind, timestampNow());
  } else {
    await query("DELETE FROM accounts_savedmovie WHERE user_id = ? AND movie_id = ? AND kind = ?", user.id, id, kind);
  }
  return { active: body.active };
}

async function collection(context) {
  const user = auth.member(context);
  const rows = await query("SELECT movie_id, kind FROM accounts_savedmovie WHERE user_id = ? ORDER BY created_at DESC LIMIT 40", user.id);
  const ids = [...new Set(rows.map(row => Number(row.movie_id)))];
  const movies = new Map();
  for (let index = 0; index < ids.length; index += 8) {
    await Promise.all(ids.slice(index, index + 8).map(async id => {
      try {
        movies.set(id, await itemById(id, context.language));
      } catch (error) {
        if (!(error instanceof HttpError)) throw error;
        movies.set(id, { id, title: String(id), year: "", unavailable: true });
      }
    }));
  }
  const result = { WATCHLIST: [], LIKED: [] };
  for (const row of rows) result[row.kind]?.push(movies.get(Number(row.movie_id)));
  return result;
}

async function writeReview(context, body) {
  const user = auth.member(context);
  const id = movieId(body.movie_id);
  const rating = integer(body.rating, { low: 0, high: 100, required: true });
  const summary = typeof body.summary === "string" ? body.summary.trim() : "";
  if (summary.length < 1 || summary.length > 1000) throw new HttpError(400, "Write a review between 1 and 1000 characters.");
  await transaction(async (run, postgres) => {
    if (postgres) await run("SELECT id FROM accounts_user WHERE id = ? FOR UPDATE", user.id);
    const [previous] = await run("SELECT movie_id FROM accounts_review WHERE user_id = ? AND movie_id = ?", user.id, id);
    await run(`INSERT INTO accounts_review (user_id, movie_id, rating, summary, updated) VALUES (?, ?, ?, ?, ?)
      ON CONFLICT (user_id, movie_id) DO UPDATE SET rating = excluded.rating, summary = excluded.summary, updated = excluded.updated`,
    user.id, id, rating, summary, timestampNow());
    await run(`INSERT INTO void_review_meta (user_id, movie_id, edited, spoiler) VALUES (?, ?, ?, ?)
      ON CONFLICT (user_id, movie_id) DO UPDATE SET edited = excluded.edited, spoiler = excluded.spoiler`,
    user.id, id, !!previous, body.spoiler === true);
  });
  return { ok: true };
}

async function deleteReview(context, body) {
  const user = auth.member(context);
  const values = Object.keys(body).length ? body : Object.fromEntries(context.params);
  const id = movieId(values.movie_id);
  const author = integer(values.author) ?? Number(user.id);
  if (author !== Number(user.id) && !user.is_staff) throw new HttpError(403, "You cannot delete this review.");
  await query("DELETE FROM accounts_review WHERE user_id = ? AND movie_id = ?", author, id);
  return { ok: true };
}

const routes = new Map(Object.entries({
  "/health": { GET: () => ({ status: "ok", backend: "nextjs" }) },
  "/api/session": { GET: auth.sessionJson },
  "/api/membership": { GET: memberships.overview },
  "/api/membership/checkout": { POST: memberships.createInvoice },
  "/api/membership/invoice": { GET: memberships.invoice, POST: memberships.invoice },
  "/api/membership/accent": { POST: memberships.saveAccent },
  "/api/membership/design": { POST: memberships.saveDesign },
  "/api/membership/insights": { GET: memberships.insights },
  "/api/membership/collections": { GET: memberships.collections, POST: memberships.collections },
  "/api/membership/picks": { GET: memberships.diaryPicks },
  "/api/admin/membership": { GET: memberships.adminOverview, POST: memberships.adminChange },
  "/register": { POST: (context, body) => auth.register(context, body, context.english) },
  "/login": { POST: (context, body) => auth.signIn(context, body, context.english) },
  "/logout": { POST: auth.signOut },
  "/api/auth/resend": { POST: context => auth.resend(context, context.english) },
  "/api/auth/verify": { POST: (context, body) => auth.verify(context, body.code, context.english) },
  "/api/auth/password-reset/request": { POST: (context, body) => auth.requestPasswordReset(body, context.english, context.after) },
  "/api/auth/password-reset/confirm": { POST: (context, body) => auth.finishPasswordReset(body, context.english) },
  "/api/catalog": { GET: catalog },
  "/api/search": { GET: ({ params, language }) =>
    searchSuggestions((params.get("q") || "").trim().slice(0, 100), language) },
  "/api/picks": { GET: quickPicks },
  "/api/movie": { GET: movieDetails },
  "/api/person": { GET: ({ params, language }) => {
    const name = (params.get("name") || "").trim().slice(0, 150);
    const id = integer(params.get("id"), { high: 3_999_999_999 });
    if (params.has("id") && !id) throw new HttpError(400, "Invalid TMDB person ID.");
    if (!name && !id) throw new HttpError(400, "A person's name or ID is required.");
    return person(name, language, id);
  } },
  "/api/collection": { GET: collection },
  "/api/profile": { GET: profile.getProfile, POST: profile.updateProfile },
  "/api/profile/username": { GET: profile.usernameAvailable },
  "/api/profile/image": { POST: profile.profileImage },
  "/api/profile/access": { POST: profile.profileAccess },
  "/api/profile/diary": { POST: profile.diary },
  "/api/account/password": { POST: auth.changePassword },
  "/api/account/email/request": { POST: auth.requestEmailChange },
  "/api/account/email/verify": { POST: auth.verifyEmailChange },
  "/api/admin/profile-reports": { GET: async context => {
    auth.member(context, true);
    return { items: await query(`SELECT reporter_id, target_id, reason, created_at FROM void_profile_report
      ORDER BY created_at DESC LIMIT 100`) };
  } },
  "/movies/collection": { POST: saveMovie },
  "/movies/review": { POST: writeReview, DELETE: deleteReview },
  "/admin/dashboard": { GET: async context => {
    auth.member(context, true);
    const counts = await first("SELECT (SELECT COUNT(*) FROM accounts_user) AS users, (SELECT COUNT(*) FROM accounts_review) AS reviews");
    return { catalog_read_only: true, counts: { users: Number(counts.users), reviews: Number(counts.reviews) } };
  } },
  "/api/admin/users": { GET: async context => {
    auth.member(context, true);
    const page = integer(context.params.get("page"), { high: 10000 }) || 1;
    const rows = await query("SELECT * FROM accounts_user ORDER BY id LIMIT 51 OFFSET ?", (page - 1) * 50);
    return { items: rows.slice(0, 50).map(auth.publicUser), has_more: rows.length > 50 };
  } },
  "/api/recommendations": { POST: (context, body) => {
    auth.member(context);
    return recommendations(body.messages, context.language, body.memory);
  } },
}));

async function jsonBody(request, limit = 16_384) {
  if (Number(request.headers.get("content-length")) > limit) {
    throw new HttpError(413, "Request is too large.");
  }
  const reader = request.body?.getReader();
  if (!reader) return {};
  try {
    let bytes = 0;
    let raw = "";
    const decoder = new TextDecoder("utf-8", { fatal: true });
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > limit) {
        await reader.cancel().catch(() => {});
        throw new HttpError(413, "Request is too large.");
      }
      raw += decoder.decode(value, { stream: true });
    }
    raw += decoder.decode();
    const body = raw ? JSON.parse(raw) : {};
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error();
    return body;
  } catch (error) {
    if (error instanceof HttpError) throw error;
    throw new HttpError(400, "Invalid JSON payload.");
  } finally {
    reader.releaseLock();
  }
}

export async function handleApi(request, path, after) {
  const endpoint = routes.get(path);
  if (!endpoint) return NextResponse.json({ error: "Not found." }, { status: 404 });
  const method = request.method === "HEAD" ? "GET" : request.method;
  if (!Object.hasOwn(endpoint, method)) return NextResponse.json({ error: "Method not allowed." }, {
    status: 405, headers: { Allow: Object.keys(endpoint).join(", ") },
  });
  const params = request.nextUrl.searchParams;
  const english = params.get("lang") === "en";
  const context = { params, english, language: english ? "en-US" : "mn-MN", after };
  let response;
  try {
    if (!["/health", "/api/catalog", "/api/search", "/api/picks", "/api/person"].includes(path)) Object.assign(context, await auth.loadSession(request));
    if (method !== "GET") {
      auth.checkCsrf(context, request);
      if (path.startsWith("/api/membership/")) {
        const checkout = path.endsWith("/checkout");
        const polling = path.endsWith("/invoice");
        await auth.rateLimit(request, checkout ? "membership-checkout" : polling ? "membership-poll" : "membership-update",
          checkout ? 12 : polling ? 900 : 480, 3_600_000, auth.member(context), english);
      }
      if (path.startsWith("/api/profile") || path.startsWith("/api/account/")) {
        const user = auth.member(context);
        const security = path.startsWith("/api/account/");
        const image = path === "/api/profile/image";
        await auth.rateLimit(request, security ? "account-security" : image ? "profile-image" : "profile-write",
          security ? 20 : image ? 12 : 80, 3_600_000, user, english);
      }
      if (path.startsWith("/api/auth/password-reset/")) {
        await auth.rateLimit(request, "password-reset", 60, 3_600_000, null, english);
      } else if (path === "/login" || path === "/register" || path.startsWith("/api/auth/")) {
        await auth.rateLimit(request, "auth", 30, 3_600_000, null, english);
      }
      if (path === "/api/recommendations") await auth.rateLimit(request, "recommendations", 30, 3_600_000, auth.member(context), english);
    }
    const body = method === "GET" ? {} : await jsonBody(request,
      path === "/api/profile/image" ? 7_020_000 : undefined);
    if (path.startsWith("/api/auth/password-reset/")) {
      const identity = auth.resetRateIdentity(body, english);
      const sending = path.endsWith("/request");
      if (identity) await auth.rateLimit(request, sending ? "reset-send" : "reset-confirm",
        sending ? 6 : 20, 3_600_000, null, english, identity);
    }
    const result = await endpoint[method](context, body);
    response = NextResponse.json(result, { status: path === "/register" ? 201 : 200 });
  } catch (error) {
    if (!(error instanceof HttpError)) console.error("Void Cinema request failed", path,
      path.startsWith("/api/auth/password-reset/") || path.startsWith("/api/account/") ||
      path.startsWith("/api/profile") ? "Request could not be completed." : error);
    response = NextResponse.json({ error: error instanceof HttpError ? error.message : "Server error." },
      { status: error instanceof HttpError ? error.status : 500 });
  }
  response.headers.set("Cache-Control", "no-store");
  if (context.cookie) response.cookies.set("void_next_session", context.cookie.value, {
    maxAge: context.cookie.maxAge, path: "/", httpOnly: true, sameSite: "lax",
    secure: auth.secureSessionCookie(request),
  });
  return response;
}
