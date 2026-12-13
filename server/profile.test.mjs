import assert from "node:assert/strict";
import { mkdtemp, rm, rmdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { NextRequest } from "next/server.js";
import sharp from "sharp";
import { handleApi } from "./api.mjs";
import { hashPassword } from "./auth.mjs";
import { closeDatabase, createUser, first } from "./db.mjs";

const testPostgresPort = process.env.VOID_PROFILE_TEST_POSTGRES_PORT;
const temp = testPostgresPort ? null : await mkdtemp(join(tmpdir(), "void-profile-test-"));
const databasePath = temp ? join(temp, "profile.sqlite3") : "";
Object.assign(process.env, {
  VOID_SQLITE_PATH: databasePath, POSTGRES_DB: testPostgresPort ? "void_profile_test" : "", TMDB_ACCESS_TOKEN: "test",
  BREVO_API_KEY: "test", BREVO_SENDER_EMAIL: "test@example.invalid",
  VOID_SECRET_KEY: "test-profile-signing-secret", VOID_PUBLIC_ORIGIN: "",
  VOID_TRUSTED_ORIGINS: "", VOID_TRUST_PROXY: "", VOID_SECURE_COOKIES: "",
});
if (testPostgresPort) {
  Object.assign(process.env, {
    POSTGRES_HOST: "127.0.0.1", POSTGRES_PORT: testPostgresPort, POSTGRES_USER: "void_profile_test",
    POSTGRES_PASSWORD: process.env.VOID_PROFILE_TEST_POSTGRES_PASSWORD || "", POSTGRES_SSLMODE: "disable",
  });
}
after(async () => {
  await closeDatabase();
  if (!temp) return;
  for (const suffix of ["", "-shm", "-wal"]) await rm(databasePath + suffix, { force: true });
  await rmdir(temp);
});

function client() {
  let cookie, csrf;
  return async (url, body, method = body === undefined ? "GET" : "POST") => {
    const target = new URL(url, "http://localhost:5001");
    target.searchParams.set("lang", "en");
    const headers = { "content-type": "application/json" };
    if (cookie) headers.cookie = cookie;
    if (csrf) headers["x-csrf-token"] = csrf;
    const response = await handleApi(new NextRequest(target, {
      method, headers, body: body === undefined ? undefined : JSON.stringify(body),
    }), target.pathname);
    if (response.headers.has("set-cookie")) cookie = response.headers.get("set-cookie").split(";")[0];
    const json = await response.json();
    if (json.csrf_token) csrf = json.csrf_token;
    return { status: response.status, json };
  };
}

test("profiles persist real selections, media, diary and reviews with opt-in viewer permissions", async t => {
  const password = "test profile password";
  const user = await createUser({ email: "owner@example.invalid", name: "Owner", password: await hashPassword(password), admin: true });
  const friend = await createUser({ email: "viewer@example.invalid", name: "Viewer", password: await hashPassword(password), admin: true });
  t.mock.method(globalThis, "fetch", async url => {
    assert.ok(url instanceof URL && url.hostname === "api.themoviedb.org");
    const id = +url.pathname.split("/").at(-1);
    return Response.json({ id, title: "Film " + id, release_date: "2003-01-01",
      vote_count: 100, vote_average: 8, runtime: 105, genres: [{ id: 18 }] });
  });
  const owner = client(), viewer = client(), anon = client();
  const path = "/api/profile?id=" + user.id;
  assert.equal((await anon(path)).status, 403);
  assert.equal((await owner("/login", { username: user.email, password })).status, 200);
  assert.equal((await viewer("/login", { username: friend.email, password })).status, 200);
  assert.equal((await viewer(path)).status, 404);
  const about = { username: "cinema-fan", display_name: "Film Fan", biography: "<script>plain text</script>",
    genres: ["Drama"], actors: ["Actor"], directors: ["Director"] };
  assert.equal((await owner("/api/profile?section=about", about)).status, 200);
  assert.equal((await viewer("/api/profile?section=about", about)).status, 409);
  assert.equal((await viewer("/api/profile/username?username=cinema-fan")).json.available, false);
  const top = [{ movie_id: 73, explanation: "Beautiful photography" }, { movie_id: 74, explanation: "Subtle score" }];
  assert.equal((await owner("/api/profile?section=top", { movies: [top[0], top[0]] })).status, 400);
  assert.equal((await owner("/api/profile?section=top", { movies: top })).status, 200);
  assert.equal((await owner("/api/profile?section=top", { movies: [...top].reverse() })).status, 200);
  const png = (await sharp({ create: { width: 90, height: 60, channels: 3,
    background: "#652fb3" } }).png().toBuffer()).toString("base64");
  assert.equal((await owner("/api/profile/image?kind=photo", { content: png, type: "image/webp" })).status, 400);
  assert.equal((await owner("/api/profile/image?kind=photo", { content: png, type: "image/png", x: 0 })).status, 200);
  assert.equal((await owner("/api/profile/image?kind=cover", { content: png, type: "image/png", y: 1 })).status, 200);
  const photo = await first("SELECT storage_name, content FROM void_profile_media WHERE user_id = ? AND kind = 'photo'", user.id);
  assert.match(photo.storage_name, /^[a-f0-9-]+\.webp$/);
  assert.equal((await sharp(Buffer.from(photo.content, "base64")).metadata()).format, "webp");
  await owner("/movies/collection", { action: "watchlist", movie_id: 73, active: true });
  await owner("/movies/review", { movie_id: 73, rating: 90, summary: "First" });
  await owner("/movies/review", { movie_id: 73, rating: 86, summary: "Second", spoiler: true });
  assert.equal((await owner("/api/profile/diary", { movie_id: 73, watched_on: "2024-02-30", notes: "" })).status, 400);
  assert.equal((await owner("/api/profile/diary", { movie_id: 73, watched_on: "2024-02-29", notes: "Private", rating: 91 })).status, 200);
  const diary = (await owner("/api/profile?tab=diary")).json.items[0];
  assert.equal((await viewer("/api/profile/diary", { ...diary, notes: "not my entry" })).status, 404);
  await owner("/api/profile?section=visibility", { profile: true, photo: true, top: true, reviews: true, watched: true });
  assert.equal((await viewer(path)).status, 404);
  await owner("/api/profile/access", { id: friend.id, action: "allow" });
  await closeDatabase();
  const delivered = (await viewer(path)).json;
  assert.equal(delivered.username, "cinema-fan");
  assert.equal(delivered.top[0].movie.id, 74);
  assert.ok(delivered.photo);
  for (const field of ["email", "password", "visibility", "cover", "biography", "stats"]) assert.equal(delivered[field], undefined);
  assert.equal(delivered.top[0].explanation, undefined);
  assert.equal((await owner("/api/profile?preview=1")).json.top[0].explanation, undefined);
  assert.equal((await owner("/api/profile")).json.stats.duration, 105);
  assert.equal((await viewer(path + "&tab=watchlist")).json.items, undefined);
  assert.equal((await viewer(path + "&tab=diary")).json.items, undefined);
  assert.equal((await viewer(path + "&tab=watched")).json.items[0].notes, undefined);
  assert.equal((await anon("/api/movie?id=73")).json.reviews.length, 0);
  assert.equal((await viewer("/api/movie?id=73")).json.reviews[0].spoiler, true);
  assert.equal((await viewer(path + "&tab=reviews")).json.items[0].summary, "Second");
  assert.equal((await viewer("/api/profile/access", { id: user.id, action: "report", reason: "Fixture report" })).status, 200);
  await viewer("/api/profile/access", { id: user.id, action: "block" });
  assert.equal((await viewer(path)).status, 404);
  assert.equal((await viewer("/api/movie?id=73")).json.reviews.length, 0);
  assert.equal((await owner("/movies/review", { movie_id: 73 }, "DELETE")).status, 200);
  assert.equal((await owner("/api/profile?tab=reviews")).json.items.length, 0);
  assert.equal((await owner("/api/profile/image?kind=cover", { remove: true })).status, 200);
  assert.equal((await owner("/api/profile")).json.cover, undefined);
});

test("password and email changes reauthenticate, rotate sessions and notify through mocked Brevo", async t => {
  const password = "initial test password", replacement = "replacement test password";
  const oldEmail = "old-profile@example.invalid", newEmail = "new-profile@example.invalid";
  const user = await createUser({ email: oldEmail, username: "legacy-handle", name: "Security", password: await hashPassword(password), admin: true });
  const active = client(), stale = client();
  await active("/login", { username: oldEmail, password });
  await stale("/login", { username: oldEmail, password });
  const request = "/api/account/password";
  assert.equal((await active(request, { current_password: "incorrect", password: replacement, confirm_password: replacement })).status, 403);
  assert.equal((await active(request, { current_password: password, password: replacement, confirm_password: replacement })).status, 200);
  assert.equal((await stale("/api/profile")).status, 403);
  const sent = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(url, "https://api.brevo.com/v3/smtp/email");
    const email = JSON.parse(options.body);
    sent.push({ to: email.to[0].email, code: email.textContent.match(/^\d{6}$/m)?.[0] });
    return new Response(null, { status: 201 });
  });
  const change = "/api/account/email/request", verify = "/api/account/email/verify";
  assert.equal((await active(change, { email: newEmail, current_password: replacement })).status, 200);
  assert.equal((await active(change, { email: newEmail, current_password: replacement })).status, 429);
  assert.equal((await first("SELECT email FROM accounts_user WHERE id = ?", user.id)).email, oldEmail);
  const wrong = sent[0].code === "000000" ? "000001" : "000000";
  assert.equal((await active(verify, { code: wrong })).status, 400);
  assert.equal((await active(verify, { code: sent[0].code })).json.user.email, newEmail);
  assert.equal((await first("SELECT username FROM accounts_user WHERE id = ?", user.id)).username, "legacy-handle");
  assert.equal((await active(verify, { code: sent[0].code })).status, 400);
  assert.deepEqual(sent.map(item => item.to), [newEmail, oldEmail]);
  assert.equal(sent[1].code, undefined);
  assert.equal((await stale("/login", { username: oldEmail, password: replacement })).status, 401);
  assert.equal((await stale("/login", { username: newEmail, password: replacement })).status, 200);
});
