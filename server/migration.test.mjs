import assert from "node:assert/strict";
import { createHmac, pbkdf2Sync } from "node:crypto";
import { test } from "node:test";
import { NextRequest } from "next/server.js";
import { handleApi } from "./api.mjs";
import { hashPassword } from "./auth.mjs";
import { parseMovieRequest, recommendations } from "./recommendations.mjs";
import { createUser, query, timestampNow } from "./db.mjs";

process.env.VOID_SQLITE_PATH = ":memory:";
process.env.POSTGRES_DB = "";
process.env.TMDB_ACCESS_TOKEN = "";
process.env.OLLAMA_ENABLED = "0";
delete process.env.OLLAMA_BASE_URL;
delete process.env.OLLAMA_MODEL;
process.env.DJANGO_SECRET_KEY = "test-secret";
process.env.BREVO_API_KEY = "test-only";
process.env.BREVO_SENDER_EMAIL = "sender@example.test";
process.env.BREVO_SENDER_NAME = "Void Cinema Test";
delete process.env.VOID_PUBLIC_ORIGIN;
delete process.env.VOID_TRUSTED_ORIGINS;
delete process.env.VOID_SECURE_COOKIES;
delete process.env.VOID_TRUST_PROXY;
const film = { id: "12345678-example", title: "Castle", release_date: "1986", director: "Director", producer: "Producer", rt_score: "90" };

test("accepts same-origin Vercel registration and rejects a different origin", async () => {
  const host = "void-cinematic-ssvz.vercel.app";
  const request = client(`https://${host}`);
  const register = origin => request("/register?lang=en", {
    method: "POST", headers: { host, origin }, body: {},
  });
  assert.equal((await register(`https://${host}`)).status, 400);
  assert.equal((await register("https://other-project.vercel.app")).status, 403);
});

test("public search groups people and unique movies, and uses weekly trends for an empty query", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  const feature = { media_type: "movie", id: 1934, title: "A Feature", genre_ids: [18], vote_count: 10, vote_average: 7.4 };
  t.mock.method(globalThis, "fetch", async url => {
    if (url.pathname.endsWith("/trending/movie/week")) return Response.json({ results: [feature] });
    assert.equal(url.pathname, "/3/search/multi");
    assert.equal(url.searchParams.get("include_adult"), "false");
    return Response.json({ results: [
      { media_type: "person", id: 42, name: "Test Director", known_for: [feature] },
      feature,
      { media_type: "movie", id: 1935, title: "Excluded", adult: true },
    ] });
  });
  const get = client();
  const result = await get("/api/search?q=Test%20Director&lang=en");
  assert.equal(result.status, 200);
  assert.deepEqual(result.data.people.map(person => person.name), ["Test Director"]);
  assert.deepEqual(result.data.movies.map(movie => [movie.title, movie.rating]), [["A Feature", 74]]);
  assert.ok(result.data.genres.includes("Drama"));
  assert.equal((await get("/api/search?lang=en")).data.movies[0].title, "A Feature");
});

function client(base = "http://localhost", defaultHeaders = {}) {
  let cookie;
  let token;
  return async function request(path, { method = "GET", body, csrf = true, headers = {} } = {}) {
    headers = { ...defaultHeaders, ...headers };
    if (body !== undefined) headers["content-type"] ??= "application/json";
    if (cookie) headers.Cookie = cookie;
    if (token && csrf) headers["X-CSRFToken"] = token;
    const url = new URL(path, base);
    const response = await handleApi(new NextRequest(url, { method, headers, body: JSON.stringify(body) }), url.pathname);
    if (response.headers.has("set-cookie")) cookie = response.headers.get("set-cookie").split(";")[0];
    const data = await response.json();
    if (data.csrf_token) token = data.csrf_token;
    return { status: response.status, data, headers: response.headers };
  };
}

test("retains Django passwords, movie data, verification and permissions", async t => {
  const password = "legacy password";
  const hash = pbkdf2Sync(password, "legacySalt", 1000, 32, "sha256").toString("base64");
  const encoded = `pbkdf2_sha256$1000$legacySalt$${hash}`;
  const email = "member@example.test";
  const user = await createUser({ email, name: "Legacy Member", password: encoded });
  await createUser({ email: "admin@example.test", name: "Admin", password: encoded, admin: true });
  const code = "012345";
  const digest = createHmac("sha256", process.env.DJANGO_SECRET_KEY).update(`moviedb-email:${email}:${code}`).digest("hex");
  await query("UPDATE accounts_user SET code_hash = ?, code_expires_at = ?, code_sent_at = ? WHERE id = ?",
    digest, timestampNow(Date.now() + 60_000), timestampNow(), user.id);

  const movieId = 4_000_000_000 + 0x12345678;
  await query("INSERT INTO accounts_savedmovie (user_id, movie_id, kind, created_at) VALUES (?, ?, 'WATCHLIST', ?)",
    user.id, movieId, timestampNow());
  await query("INSERT INTO accounts_review (user_id, movie_id, rating, summary, updated) VALUES (?, ?, 70, 'Legacy review', ?)",
    user.id, movieId, timestampNow());
  t.mock.method(globalThis, "fetch", async url => {
    assert.equal(String(url), "https://ghibliapi.vercel.app/films");
    return Response.json([film]);
  });

  const request = client();
  const login = () => request("/login", { method: "POST", body: { username: email, password } });
  assert.equal((await request("/api/session")).data.user, null);
  assert.equal((await login()).data.verification_required, true);
  assert.equal((await request("/api/auth/verify", { method: "POST", body: { code: "999999" } })).status, 400);
  assert.equal((await request("/api/auth/verify", { method: "POST", body: { code } })).data.user.email, email);
  assert.equal((await request("/api/catalog?q=castle&genre=Animation&y1=1986&y2=1986")).data.items[0].id, movieId);
  assert.equal((await request("/api/person?name=Director")).data.filmography.DIRECTED[0].id, movieId);
  assert.equal((await request("/api/collection")).data.WATCHLIST[0].id, movieId);
  assert.equal((await request(`/api/movie?id=${movieId}`)).data.mine.summary, "Legacy review");

  const save = body => request("/movies/collection", { method: "POST", body });
  assert.equal((await save({ movie_id: movieId, action: "like", active: true })).status, 200);
  assert.equal((await request("/api/collection")).data.LIKED.length, 1);
  assert.equal((await save({ movie_id: movieId, action: "like", active: false })).status, 200);
  const review = { method: "POST", body: { movie_id: movieId, rating: 0, summary: "Updated" } };
  assert.equal((await request("/movies/review", { ...review, csrf: false })).status, 403);
  assert.equal((await request("/movies/review", review)).status, 200);
  assert.equal((await request(`/api/movie?id=${movieId}`)).data.mine.rating, 0);
  assert.equal((await request("/admin/dashboard")).status, 403);
  const fallback = await request("/api/recommendations", { method: "POST", body: { messages: ["Animation"] } });
  assert.equal(fallback.status, 200);
  assert.equal(fallback.data.items[0].title, "Castle");

  const admin = client();
  assert.equal((await admin("/login", { method: "POST", body: { username: "admin@example.test", password } })).data.user.role, "admin");
  assert.deepEqual((await admin("/admin/dashboard")).data.counts, { users: 2, reviews: 1 });
  assert.equal((await admin("/api/admin/users")).data.items.length, 2);
  assert.equal((await admin(`/movies/review?movie_id=${movieId}&author=${user.id}`, { method: "DELETE" })).status, 200);
  assert.equal((await request(`/api/movie?id=${movieId}`)).data.mine, null);
  assert.equal((await request("/logout", { method: "POST" })).status, 200);
  assert.equal((await request("/api/collection")).status, 403);
});

test("allows only the configured tunnel and keeps origin, CSRF and cookie checks", async t => {
  const tunnel = "https://16v9ms09-5001.asse.devtunnels.ms";
  const host = new URL(tunnel).host;
  process.env.VOID_TRUSTED_ORIGINS = tunnel;
  t.after(() => delete process.env.VOID_TRUSTED_ORIGINS);
  const request = client("http://127.0.0.1:5001");
  const login = headers => request("/login?lang=en", { method: "POST", headers, body: {} });
  for (const headers of [
    { host, origin: tunnel },
    { host, referer: tunnel + "/flutter/" },
    { host: "127.0.0.1:5001", origin: tunnel, "sec-fetch-site": "same-origin" },
    { host: "localhost:5001", origin: "http://localhost:5001" },
    { host: "127.0.0.1:5001", origin: "http://127.0.0.1:5001" },
  ]) {
    assert.equal((await login(headers)).status, 400); // Reached login validation.
  }
  for (const headers of [
    { host, origin: "https://not-configured.asse.devtunnels.ms" },
    { host, origin: tunnel, "sec-fetch-site": "cross-site" },
    { host, origin: "null", referer: tunnel + "/flutter/" },
    { host, origin: "http://localhost:5001" },
    { host, referer: "bad-url" },
    { host: "internal:5001", origin: tunnel, "x-forwarded-host": host, "x-forwarded-proto": "https" },
  ]) {
    assert.equal((await login(headers)).data.error, "Invalid request origin.");
  }
  assert.equal((await request("/login", { method: "POST", headers: { host } })).status, 403);
  for (const [authority, secure] of [[host, true], ["127.0.0.1:5001", false]]) {
    const session = await client("https://127.0.0.1:5001")("/api/session", {
      headers: { host: authority, "x-forwarded-proto": "https" },
    });
    assert.equal(/; secure(?:;|$)/i.test(session.headers.get("set-cookie")), secure);
  }
  process.env.VOID_TRUST_PROXY = "1";
  t.after(() => delete process.env.VOID_TRUST_PROXY);
  const forwarded = { host: "internal:5001", origin: tunnel, "x-forwarded-host": host, "x-forwarded-proto": "https" };
  assert.equal((await login(forwarded)).status, 400);
  assert.equal((await login({ ...forwarded, "x-forwarded-proto": "https,http" })).status, 403);
  assert.equal((await login({ ...forwarded, "x-forwarded-host": "unlisted.example" })).status, 403);
  process.env.VOID_TRUSTED_ORIGINS = "https://*.devtunnels.ms";
  assert.equal((await login({ host, origin: tunnel })).status, 403);
});

test("registers, resends and verifies a new account; grounds recommendations in the catalog", async t => {
  process.env.OLLAMA_ENABLED = "1";
  t.after(() => { process.env.OLLAMA_ENABLED = "0"; });
  const codes = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    if (url === "https://api.brevo.com/v3/smtp/email") {
      const payload = JSON.parse(options.body);
      assert.equal(options.method, "POST");
      assert.equal(options.headers["api-key"], "test-only");
      assert.deepEqual(payload.sender, { email: "sender@example.test", name: "Void Cinema Test" });
      assert.deepEqual(payload.to, [{ email: "new@example.test" }]);
      assert.equal(payload.subject, "Void Cinema — Verify your email");
      assert.match(payload.htmlContent, /#09090F/);
      assert.match(payload.textContent, /10 minutes|10 минут/);
      const code = payload.textContent.match(/\b\d{6}\b/)[0];
      assert.ok(payload.htmlContent.includes(code));
      codes.push(code);
      return Response.json({ messageId: "mocked" }, { status: 201 });
    }
    if (String(url) === "https://ghibliapi.vercel.app/films") return Response.json([film]);
    assert.equal(String(url), "http://127.0.0.1:11434/api/chat");
    const payload = JSON.parse(options.body);
    const { candidates } = JSON.parse(payload.messages[1].content);
    assert.equal(payload.model, "qwen2.5:1.5b");
    assert.equal(payload.stream, false);
    assert.equal(candidates[0][1], "Castle");
    return Response.json({ message: { content: JSON.stringify({ ids: [1, candidates[0][0], candidates[0][0]] }) } });
  });
  const tunnel = "https://16v9ms09-5001.asse.devtunnels.ms";
  process.env.VOID_TRUSTED_ORIGINS = tunnel;
  t.after(() => delete process.env.VOID_TRUSTED_ORIGINS);
  const request = client("http://127.0.0.1:5001", {
    host: new URL(tunnel).host, origin: tunnel,
  });
  const email = "new@example.test";
  const password = "a secure new password";
  const register = await request("/register", { method: "POST", body: {
    full_name: "New User", email, password, confirm_password: password, accept_terms: true,
  } });
  assert.equal(register.status, 201);
  assert.match(register.headers.get("set-cookie"), /; Secure/i);
  assert.equal(register.data.pending_email, email);
  assert.equal(register.data.user, null);
  assert.ok(register.data.resend_after > 0 && register.data.resend_after <= 60);
  assert.ok((await request("/api/session")).data.resend_after > 0);
  const duplicate = await client()("/register", { method: "POST", body: {
    full_name: "Duplicate User", email, password, confirm_password: password, accept_terms: true,
  } });
  assert.equal(duplicate.status, 409);
  assert.equal(codes.length, 1);
  assert.equal((await request("/api/collection")).status, 403);
  const resend = () => request("/api/auth/resend", { method: "POST" });
  const verify = code => request("/api/auth/verify", { method: "POST", body: { code } });
  assert.equal((await resend()).status, 429);
  await query("UPDATE accounts_user SET code_expires_at = ? WHERE email = ?", timestampNow(Date.now() - 1), email);
  assert.equal((await verify(codes[0])).status, 400);
  await query("UPDATE accounts_user SET code_sent_at = ? WHERE email = ?", timestampNow(Date.now() - 61_000), email);
  assert.equal((await request("/api/session")).data.resend_after, 0);
  const resent = await resend();
  assert.equal(resent.status, 200);
  assert.ok(resent.data.resend_after > 0 && resent.data.resend_after <= 60);
  assert.equal(codes.length, 2);
  assert.equal((await verify(codes[0])).status, 400);
  for (let attempt = 2; attempt <= 5; attempt++) {
    assert.equal((await verify(codes[0])).status, attempt === 5 ? 429 : 400);
  }
  assert.equal((await verify(codes[1])).status, 400);
  await query("UPDATE accounts_user SET code_sent_at = ? WHERE email = ?", timestampNow(Date.now() - 61_000), email);
  assert.equal((await resend()).status, 200);
  assert.equal((await verify(codes.at(-1))).data.user.email, email);
  assert.equal((await verify(codes.at(-1))).status, 403);
  const response = await request("/api/recommendations", { method: "POST", body: { messages: ["Something animated"] } });
  assert.equal(response.status, 200);
  assert.equal(response.data.mode, "ollama");
  assert.deepEqual(response.data.items.map(item => item.title), ["Castle"]);
  assert.equal((await request("/logout", { method: "POST" })).status, 200);
  assert.equal((await request("/login", { method: "POST", body: { username: email, password } })).data.user.email, email);
});

test("matches localhost Host and Render public origin without trusting forwarded hosts", async t => {
  const password = "a secure new password";
  const username = "origin-member@example.test";
  const member = await createUser({ email: username, name: "Origin Test Member", password: await hashPassword(password) });
  await query("UPDATE accounts_user SET email_verified = TRUE WHERE id = ?", member.id);
  const request = client("http://0.0.0.0:5001");
  const headers = { host: "localhost:5001", origin: "http://localhost:5001" };
  const options = { method: "POST", headers, body: { username, password } };
  assert.equal((await request("/login", options)).status, 200);
  assert.equal((await request("/logout", { method: "POST", headers, csrf: false })).status, 403);
  assert.equal((await request("/logout", {
    method: "POST", headers: { host: headers.host, referer: "http://localhost:5001/flutter/" },
  })).status, 200);
  assert.equal((await request("/logout", {
    method: "POST", headers: { host: headers.host, origin: "http://127.0.0.1:5001" },
  })).status, 403);
  process.env.VOID_PUBLIC_ORIGIN = "https://void-cinema.onrender.com/";
  t.after(() => delete process.env.VOID_PUBLIC_ORIGIN);
  const renderClient = client("http://internal:10000");
  const renderHeaders = { origin: "https://void-cinema.onrender.com", "x-forwarded-proto": "https" };
  const login = await renderClient("/login", { ...options, headers: renderHeaders });
  assert.equal(login.status, 200);
  const cookieAttributes = login.headers.get("set-cookie").toLowerCase().split("; ");
  for (const attribute of ["httponly", "secure", "samesite=lax"]) {
    assert.ok(cookieAttributes.includes(attribute));
  }
  for (const spoof of [
    { origin: "https://evil.example", "x-forwarded-host": "evil.example" },
    { origin: "null", referer: "https://void-cinema.onrender.com/flutter/" },
    { origin: "http://internal:10000" },
    { referer: "https://evil.example/flutter/" },
  ]) {
    assert.equal((await renderClient("/logout", { method: "POST", headers: spoof })).status, 403);
  }
  assert.equal((await renderClient("/logout", { method: "POST", headers: renderHeaders })).status, 200);
  let code;
  t.mock.method(globalThis, "fetch", async (url, { body }) => {
    assert.equal(url, "https://api.brevo.com/v3/smtp/email");
    const { htmlContent, textContent } = JSON.parse(body);
    assert.match(htmlContent, /https:\/\/void-cinema\.onrender\.com\/flutter\/icons\/Icon-192\.png/);
    assert.match(textContent, /10 минут/);
    code = textContent.match(/\b\d{6}\b/)[0];
    return new Response(null, { status: 201 });
  });
  const email = "render@example.test";
  const register = await renderClient("/register", { method: "POST", headers: renderHeaders, body: {
    full_name: "Render User", email, password, confirm_password: password, accept_terms: true,
  } });
  assert.equal(register.status, 201);
  assert.equal(register.data.pending_email, email);
  const verification = { method: "POST", headers: renderHeaders, body: { code } };
  assert.equal((await renderClient("/api/auth/verify", { ...verification, csrf: false })).status, 403);
  assert.equal((await renderClient("/api/auth/verify", verification)).data.user.email, email);
});

test("keeps verification pending when Brevo rejects or times out, and enforces auth limits", async t => {
  await query("DELETE FROM void_web_rate WHERE scope = ?", "auth");
  let failure = 401;
  let code;
  const fetchMock = t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, "https://api.brevo.com/v3/smtp/email");
    assert.ok(options.signal instanceof AbortSignal);
    code = JSON.parse(options.body).textContent.match(/\b\d{6}\b/)[0];
    if (typeof failure === "string") throw new DOMException("private provider details", failure);
    return Response.json({ message: "private provider details" }, { status: failure });
  });
  const request = client();
  const email = "failed@example.test";
  const password = "a secure new password";
  const result = await request("/register?lang=en", { method: "POST", body: {
    full_name: "Email Failure", email, password, confirm_password: password, accept_terms: true,
  } });
  assert.equal(result.status, 201);
  assert.equal(result.data.pending_email, email);
  assert.match(result.data.message, /email is unavailable/);
  assert.equal((await request("/api/auth/verify", { method: "POST", body: { code } })).status, 400);
  const resend = () => request("/api/auth/resend", { method: "POST" });
  assert.equal((await resend()).status, 429);
  assert.equal(fetchMock.mock.callCount(), 1);
  for (failure of [403, 400, 429, 503, "TimeoutError", "NetworkError"]) {
    await query("UPDATE accounts_user SET code_sent_at = ? WHERE email = ?", timestampNow(Date.now() - 61_000), email);
    const response = await resend();
    assert.equal(response.status, failure === 429 ? 429 : 502);
    assert.match(response.data.error, /Имэйл|Код/);
    assert.doesNotMatch(response.data.error, /private provider details/);
  }
  for (let i = 0; i < 21; i++) {
    assert.equal((await resend()).status, 429);
  }
  const limited = await resend();
  assert.equal(limited.status, 429);
  assert.match(limited.data.error, /Хэт олон хүсэлт/);
  assert.equal(fetchMock.mock.callCount(), 7);
});

test("uses English when TMDB returns a non-localized title, without replacing Mongolian titles", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  const original = { id: 1876072, title: "کانفیوزد به یاد می‌آورد" };
  const translated = { id: 2, title: "Монгол нэр" };
  t.mock.method(globalThis, "fetch", async url => {
    const language = url.searchParams.get("language");
    if (url.pathname.endsWith("/discover/movie")) {
      return Response.json({ results: language === "mn-MN" ? [original, translated] :
        [{ id: 2, title: "English name" }, { id: original.id, title: "Confused Remembers" }] });
    }
    assert.equal(url.pathname, "/3/movie/1876072");
    assert.match(url.searchParams.get("append_to_response"), /translations/);
    return Response.json({ ...original, translations: { translations: [
      { iso_639_1: "en", iso_3166_1: "US", data: { title: "Confused Remembers", overview: "An English synopsis." } },
    ] } });
  });
  const request = client();
  const catalog = await request("/api/catalog?lang=mn");
  assert.deepEqual(catalog.data.items.map(item => item.title), ["Confused Remembers", "Монгол нэр"]);
  const detail = await request("/api/movie?id=1876072&lang=mn");
  assert.equal(detail.data.title, "Confused Remembers");
  assert.equal(detail.data.description, "An English synopsis.");
});

test("anonymous short picks exclude conflicting or missing runtimes", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  const runtimes = new Map([[100, 91], [101, null], [102, 89], [103, 80], [104, 75], [105, 70]]);
  t.mock.method(globalThis, "fetch", async url => {
    if (url.pathname.endsWith("/discover/movie")) {
      assert.equal(url.searchParams.get("with_runtime.lte"), "89");
      return Response.json({ results: [...runtimes.keys()].map(id => ({ id, title: `Film ${id}` })) });
    }
    const id = Number(url.pathname.split("/").at(-1));
    return Response.json({ id, runtime: runtimes.get(id) });
  });
  const response = await client()("/api/picks?lang=en&mood=short");
  assert.equal(response.status, 200);
  assert.deepEqual(response.data.items.map(item => item.duration), [89, 80, 75]);
});

test("password recovery expires and consumes codes, replaces the password, and revokes sessions", async t => {
  await query("DELETE FROM void_web_rate WHERE scope = ?", "auth");
  const email = "recovery@example.test";
  const password = "a unique old password";
  const newPassword = "New!Pk82";
  // Keep the initial unknown-address request and burst in one rate-limit bucket.
  let now = Math.floor(Date.now() / 3_600_000) * 3_600_000 + 10_000;
  t.mock.method(Date, "now", () => now);
  await createUser({ email, name: "Recovery", password: await hashPassword(password), admin: true });
  const codes = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, "https://api.brevo.com/v3/smtp/email");
    const data = JSON.parse(options.body);
    assert.equal(data.subject, "Void Cinema — Reset your password");
    const code = data.textContent.split("\n").find(line => /^\d{6}$/.test(line));
    assert.ok(code, "Reset email contains a six-digit code");
    assert.ok(data.htmlContent.includes("font:bold 32px"));
    codes.push(code);
    return new Response(null, { status: 201 });
  });
  const session = client();
  const recovery = client();
  const post = (request, path, body) => request(path + "?lang=en", { method: "POST", body });
  const login = (request, password) => post(request, "/login", { username: email, password });
  const requestCode = email => post(recovery, "/api/auth/password-reset/request", { email });
  const confirm = code => post(recovery, "/api/auth/password-reset/confirm",
    { email, code, password: newPassword, confirm_password: newPassword });
  assert.equal((await login(session, password)).status, 200);
  const firstRequest = await requestCode(email);
  assert.equal(firstRequest.status, 200);
  assert.deepEqual((await requestCode("unknown@example.test")).data, firstRequest.data);
  assert.equal((await requestCode(email)).status, 200);
  assert.equal(codes.length, 1);
  const wrongCode = codes[0] === "000000" ? "000001" : "000000";
  for (let attempt = 0; attempt < 5; attempt++) assert.equal((await confirm(wrongCode)).status, 400);
  const saved = await query("SELECT attempts, token_hash, expires_at - sent_at AS lifetime FROM void_password_reset");
  assert.equal(saved[0].attempts, 5);
  assert.equal(Number(saved[0].lifetime), 600_000);
  assert.ok(/^otp:[a-f0-9]{64}$/.test(saved[0].token_hash));
  assert.equal((await confirm(codes[0])).status, 400);
  now += 61_000;
  await requestCode(email);
  assert.equal((await confirm(codes[0])).status, 400);
  now += 601_000;
  assert.equal((await confirm(codes[1])).status, 400);
  await requestCode(email);
  const concurrent = await Promise.all([confirm(codes[2]), confirm(codes[2])]);
  assert.deepEqual(concurrent.map(result => result.status).sort(), [200, 400]);
  assert.equal((await confirm(codes[2])).status, 400);
  assert.equal((await session("/admin/dashboard")).status, 403);
  assert.equal((await login(recovery, password)).status, 401);
  assert.equal((await login(recovery, newPassword)).data.user.role, "admin");
  for (let attempt = 0; attempt < 5; attempt++) {
    assert.equal((await requestCode("unknown@example.test")).status, 200);
  }
  assert.equal((await requestCode("unknown@example.test")).status, 429);
});

test("reset requests return the same response before any account-specific email work", async t => {
  const email = "reset-queued@example.test";
  await createUser({ email, name: "Queued Reset", password: await hashPassword("a test-only password"), admin: true });
  const delivery = t.mock.method(globalThis, "fetch", async () => new Response(null, { status: 201 }));
  const queued = [];
  const path = "/api/auth/password-reset/request";
  const submit = address => handleApi(new NextRequest(`http://localhost${path}?lang=en`, {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ email: address }),
  }), path, action => queued.push(action));
  const [known, unknown] = await Promise.all([submit(email), submit("reset-queued-missing@example.test")]);
  assert.equal(known.status, 200);
  assert.equal(unknown.status, 200);
  assert.deepEqual(await known.json(), await unknown.json());
  assert.equal(delivery.mock.callCount(), 0);
  assert.equal(queued.length, 2);
  await Promise.all(queued.map(action => action()));
  assert.equal(delivery.mock.callCount(), 1);
});

test("recommends up to three TMDB thrillers when local Ollama is unavailable", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  process.env.OLLAMA_ENABLED = "1";
  t.after(() => {
    process.env.TMDB_ACCESS_TOKEN = "";
    process.env.OLLAMA_ENABLED = "0";
  });
  let ollamaCalls = 0;
  let tmdbCalls = 0;
  t.mock.method(globalThis, "fetch", async url => {
    if (String(url) === "http://127.0.0.1:11434/api/chat") {
      ollamaCalls++;
      throw new TypeError("Connection refused");
    }
    tmdbCalls++;
    assert.equal(url.pathname, "/3/discover/movie");
    assert.equal(url.searchParams.get("with_genres"), "53");
    assert.equal(url.searchParams.get("language"), "mn-MN");
    return Response.json({ results: [0, 1, 2, 3, 4].map(id => ({
      id: 900000 + id, title: `Thriller ${id}`, genre_ids: [53],
      adult: id === 0,
    })) });
  });
  const request = client();
  const email = "fallback-test@example.test";
  const password = "test account password";
  await createUser({ email, name: "Fallback Test", password: await hashPassword(password), admin: true });
  assert.equal((await request("/login", { method: "POST", body: { username: email, password } })).status, 200);
  const recommend = () => request("/api/recommendations", { method: "POST", body: { messages: ["Сэтгэл зүйн триллер"] } });
  const result = await recommend();
  assert.equal(result.status, 200);
  assert.equal(result.data.mode, "catalog");
  assert.match(result.data.follow_up, /TMDB каталогоос/);
  assert.deepEqual(result.data.items.map(item => item.id), [900001, 900002, 900003]);
  for (let i = 0; i < 29; i++) assert.equal((await recommend()).status, 200);
  assert.equal((await recommend()).status, 429);
  assert.equal(ollamaCalls, 1);
  assert.equal(tmdbCalls, 1);
});

test("parses Cyrillic, romanized Mongolian and English film requests", () => {
  const cyrillic = parseMovieRequest("2015 оноос хойш 90 минутаас богино триллер");
  assert.deepEqual([cyrillic.genre, cyrillic.start, cyrillic.maxRuntime], ["Thriller", 2015, 90]);
  const roman = parseMovieRequest("setgel zuin triller 80% 2010-2020");
  assert.deepEqual([roman.genre, roman.minRating, roman.start, roman.end], ["Thriller", 8, 2010, 2020]);
  const english = parseMovieRequest("Family comedy under 1.5 hours rated 8/10");
  assert.deepEqual([english.genre, english.family, english.maxRuntime, english.minRating], ["Comedy", true, 90, 8]);
  assert.equal(parseMovieRequest("Tom Hanks togolson kino").actor, "Tom Hanks");
  assert.equal(parseMovieRequest("Movies like Inception").similarTo, "Inception");
});

test("applies actor, runtime, rating, year and family certification to TMDB discover", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  t.mock.method(globalThis, "fetch", async url => {
    assert.equal(url.searchParams.get("include_adult"), "false");
    if (url.pathname === "/3/search/person") {
      assert.equal(url.searchParams.get("query"), "Tom Hanks");
      return Response.json({ results: [{ id: 31, name: "Tom Hanks" }] });
    }
    assert.equal(url.pathname, "/3/discover/movie");
    for (const [key, expected] of Object.entries({
      with_cast: "31", "with_runtime.lte": "100", "vote_average.gte": "8",
      "primary_release_date.gte": "2015-01-01", certification_country: "US", "certification.lte": "PG",
    })) assert.equal(url.searchParams.get(key), expected);
    return Response.json({ results: [{ id: 222001, title: "Family film", release_date: "2018-05-01", genre_ids: [10751], runtime: 95 }] });
  });
  const result = await recommendations(["Family movies starring Tom Hanks, under 100 minutes since 2015 rated 8/10"], "en-US");
  assert.equal(result.mode, "catalog");
  assert.deepEqual(result.items.map(item => item.id), [222001]);
});

test("keeps country and genre across Mongolian follow-ups and replaces explicit filters", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  const queries = [];
  t.mock.method(globalThis, "fetch", async url => {
    assert.equal(url.pathname, "/3/discover/movie");
    queries.push(["with_origin_country", "with_genres", "with_runtime.lte", "with_runtime.gte"]
      .map(key => url.searchParams.get(key)));
    return Response.json({ results: [] });
  });
  const initial = "Солонгос триллер санал болго";
  const empty = await recommendations([initial, "90 минутаас богино нь?"], "mn-MN");
  assert.deepEqual(empty.items, []);
  assert.match(empty.follow_up, /Тохирох кино олдсонгүй/);
  await recommendations(["solongos triller", "90 minutaas bogino", "triller bish, ineedmiin", "100 minutaas urt"], "mn-MN");
  await recommendations([initial, "шинээр эхэлье", "инээдмийн кино"], "mn-MN");
  assert.deepEqual(queries, [
    ["KR", "53", "90", null],
    ["KR", "35", null, "100"],
    [null, "35", null, null],
  ]);
});

test("person routes use TMDB IDs, preserve all movie credit roles and handle missing or failed profiles", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  const movie = (id, extra = {}) => ({
    id, title: `Film ${id}`, media_type: "movie", poster_path: "/poster.jpg",
    release_date: "2000-05-01", ...extra,
  });
  const fetch = t.mock.method(globalThis, "fetch", async url => {
    if (url.pathname === "/3/person/612301") {
      assert.equal(url.searchParams.get("append_to_response"), "combined_credits,images,external_ids");
      return Response.json({
        name: "Profile fixture", birthday: "1972-01-12", place_of_birth: "Birthplace",
        known_for_department: "Production", biography: "A biography", popularity: 11,
        profile_path: "/portrait.jpg", images: { profiles: [{ file_path: "/photo.jpg" }] },
        external_ids: { imdb_id: "nm12345", instagram_id: "invalid/handle" },
        combined_credits: {
          cast: [...Array.from({ length: 28 }, (_, index) => movie(100 + index)),
            movie(100, { character: "Lead" }), movie(202, { media_type: "tv" })],
          crew: [
            movie(301, { department: "Directing", job: "Director" }),
            movie(302, { department: "Writing", job: "Screenplay" }),
            movie(303, { department: "Production", job: "Executive Producer", release_date: "2999-01-01" }),
          ],
        },
      });
    }
    if (url.pathname === "/3/person/612302") return Response.json({ name: "No metadata" });
    return new Response(null, { status: 503 });
  });
  const request = client();
  const profile = (await request("/api/person?id=612301&name=Different&lang=en")).data;
  assert.equal(profile.name, "Profile fixture");
  assert.equal(profile.filmography.ACTED_IN.length, 28);
  assert.deepEqual(profile.filmography.ACTED_IN.find(item => item.id === 100).roles, ["Lead"]);
  assert.equal(profile.filmography.DIRECTED[0].id, 301);
  assert.equal(profile.filmography.WROTE[0].id, 302);
  assert.equal(profile.filmography.PRODUCED[0].id, 303);
  assert.equal(profile.birthday, "1972-01-12");
  assert.match(profile.images[0].full, /original\/photo.jpg$/);
  assert.match(profile.links.IMDb, /nm12345/);
  assert.equal(profile.links.Instagram, undefined);
  assert.equal(profile.known_for.length, 8);
  assert.deepEqual(profile.upcoming.map(item => item.id), [303]);
  assert.ok(Object.values((await request("/api/person?id=612302&lang=en")).data.filmography)
    .every(items => items.length === 0));
  assert.equal((await request("/api/person?id=612303&lang=en")).status, 503);
  assert.equal((await request("/api/person?id=4000000001&lang=en")).status, 400);
  assert.equal(fetch.mock.callCount(), 3);
});

test("similar-title recommendations use real TMDB links and reject adult titles", async t => {
  process.env.TMDB_ACCESS_TOKEN = "test-only";
  t.after(() => { process.env.TMDB_ACCESS_TOKEN = ""; });
  t.mock.method(globalThis, "fetch", async url => {
    if (url.pathname === "/3/search/movie") {
      assert.equal(url.searchParams.get("query"), "Inception");
      return Response.json({ results: [{ id: 27205, title: "Inception" }] });
    }
    assert.match(url.pathname, /^\/3\/movie\/27205\/(?:recommendations|similar)$/);
    return Response.json({ results: [
      { id: 27205, title: "Inception" }, { id: 8, title: "Exclude", adult: true },
      { id: 157336, title: "Interstellar" },
    ] });
  });
  const result = await recommendations(["Inception шиг кино"], "mn-MN");
  assert.deepEqual(result.items.map(item => item.id), [157336]);
});

test("bounds JSON request bytes before parsing and rejects invalid signup fields", async () => {
  await query("DELETE FROM void_web_rate WHERE scope = ?", "auth");
  const post = body => handleApi(new NextRequest("http://localhost/register", {
    method: "POST", body, headers: { "content-type": "application/json" },
  }), "/register");
  assert.equal((await post(JSON.stringify({ full_name: "Ө".repeat(9000) }))).status, 413);
  assert.equal((await post(new Uint8Array([0x7b, 0xff]))).status, 400);
  assert.equal((await post("[]")).status, 400);
  const fields = { full_name: "Audit User", email: "invalid-email", password: "valid test password",
    confirm_password: "valid test password", accept_terms: true };
  assert.equal((await post(JSON.stringify(fields))).status, 400);
  assert.equal((await post(JSON.stringify({ ...fields, email: "audit@example.test", password: "short" }))).status, 400);
});
