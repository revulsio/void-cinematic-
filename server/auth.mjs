import { createHash, createHmac, pbkdf2, randomBytes, randomInt, scrypt, timingSafeEqual } from "node:crypto";
import { promisify } from "node:util";
import { HttpError } from "./catalog.mjs";
import { createUser, first, query, timestampNow, transaction } from "./db.mjs";
import { codeLifetimeMinutes, emailConfig, sendVerificationEmail } from "./verification-email.mjs";

const deriveScrypt = promisify(scrypt);
const derivePbkdf2 = promisify(pbkdf2);
const random = () => randomBytes(32).toString("hex");
const equal = (a, b) => a.length === b.length && timingSafeEqual(a, b);
const tokenHash = token => createHash("sha256").update(token).digest("hex");
const lifetime = 14 * 24 * 60 * 60;
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const resendCooldownMs = 60_000;

export async function hashPassword(password) {
  const salt = random();
  const digest = await deriveScrypt(password, salt, 64);
  return `void_scrypt$${salt}$${digest.toString("hex")}`;
}

async function matchesPassword(password, encoded) {
  const [algorithm, first, second, third] = encoded.split("$");
  if (algorithm === "void_scrypt" && first && second) {
    return equal(await deriveScrypt(password, first, 64), Buffer.from(second, "hex"));
  }
  if (["pbkdf2_sha256", "pbkdf2_sha1"].includes(algorithm) && second && third && /^\d+$/.test(first)) {
    const hash = algorithm.slice(7);
    const expected = Buffer.from(third, "base64");
    return equal(await derivePbkdf2(password, second, Number(first), expected.length, hash), expected);
  }
  return false;
}

export const publicUser = user => ({
  username: user.username, full_name: user.full_name, email: user.email,
  role: user.is_staff ? "admin" : "user", catalog_read_only: true,
});

export async function loadSession(request) {
  const token = request.cookies.get("void_next_session")?.value;
  if (!/^[a-f0-9]{64}$/.test(token || "")) return {};
  const hash = tokenHash(token);
  const session = await first("SELECT * FROM void_web_session WHERE token_hash = ? AND expires_at > ?", hash, Date.now());
  if (!session) return {};
  const user = session.user_id == null ? null : await first("SELECT * FROM accounts_user WHERE id = ? AND is_active = TRUE AND (email_verified = TRUE OR is_superuser = TRUE)", session.user_id);
  return { session, user };
}

const resetAttempts = 5;

function resetKey(english) {
  const secret = process.env.VOID_SECRET_KEY || process.env.DJANGO_SECRET_KEY || process.env.SECRET_KEY;
  if (!secret) throw new HttpError(503, english ? "Password reset is temporarily unavailable."
    : "Нууц үг сэргээх үйлчилгээ түр боломжгүй байна.");
  return secret;
}

const resetAddress = body => typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
const validResetAddress = email => email.length <= 254 && emailPattern.test(email);
const resetMac = (secret, ...fields) => createHmac("sha256", secret).update(JSON.stringify(fields)).digest("hex");
const resetDigest = (secret, user, sentAt, code) =>
  "otp:" + resetMac(secret, "password-reset", String(user.id), user.password, String(sentAt), code);

export function resetRateIdentity(body, english) {
  const email = resetAddress(body);
  if (!validResetAddress(email)) return null;
  return resetMac(resetKey(english), "password-reset-rate", email);
}

export async function requestPasswordReset(body, english, schedule) {
  const email = resetAddress(body);
  if (!validResetAddress(email)) {
    throw new HttpError(400, english ? "Enter a valid email address." : "Зөв имэйл хаяг оруулна уу.");
  }
  const key = resetKey(english);
  const config = emailConfig(english);
  const reply = { resend_after: resendCooldownMs / 1000,
    message: english ? "If this email is eligible, a reset code will be sent."
      : "Энэ хаягаар нууц үг сэргээх боломжтой бол код илгээгдэнэ." };

  const deliver = async () => {
    const challenge = await transaction(async (run, postgres) => {
      const [user] = await run("SELECT id, password FROM accounts_user WHERE email = ? AND is_active = TRUE AND email_verified = TRUE"
        + (postgres ? " FOR UPDATE" : ""), email);
      if (!user) return null;
      const [previous] = await run("SELECT token_hash, sent_at FROM void_password_reset WHERE user_id = ?", user.id);
      const now = Date.now();
      if (previous && Number(previous.sent_at) > now - resendCooldownMs) return null;
      let code;
      do {
        code = String(randomInt(1_000_000)).padStart(6, "0");
      } while (previous && resetDigest(key, user, previous.sent_at, code) === previous.token_hash);
      const digest = resetDigest(key, user, now, code);
      await run(`INSERT INTO void_password_reset (user_id, token_hash, sent_at, expires_at, attempts)
        VALUES (?, ?, ?, ?, 0) ON CONFLICT (user_id) DO UPDATE SET
        token_hash = excluded.token_hash, sent_at = excluded.sent_at, expires_at = excluded.expires_at, attempts = 0`,
      user.id, digest, now, now + codeLifetimeMinutes * 60_000);
      return { userId: user.id, digest, code };
    });
    if (!challenge) return;
    try {
      await sendVerificationEmail(config, email, challenge.code, english, { reset: true });
    } catch {
      await query("UPDATE void_password_reset SET expires_at = 0 WHERE user_id = ? AND token_hash = ?", challenge.userId, challenge.digest);
    }
  };
  // Respond before doing account-specific work or calling the email provider.
  if (schedule) schedule(async () => {
    try {
      await deliver();
    } catch {
      console.error("Password reset delivery could not be completed.");
    }
  });
  else await deliver();
  return reply;
}

export async function finishPasswordReset(body, english) {
  const email = resetAddress(body);
  const code = typeof body.code === "string" ? body.code.trim() : "";
  const { password, confirm_password } = body;
  const invalidCode = () => new HttpError(400, english ? "Incorrect or expired reset code. Request a new code if needed."
    : "Сэргээх код буруу эсвэл хугацаа нь дууссан. Шаардлагатай бол шинэ код хүснэ үү.");
  if (!validResetAddress(email) || !/^\d{6}$/.test(code)) throw invalidCode();
  if (typeof password !== "string" || password.length < 8 || password.length > 128 || password !== confirm_password) {
    throw new HttpError(400, english ? "Use 8–128 characters and confirm the same password."
      : "8–128 тэмдэгттэй нууц үг оруулаад ижил утгаар давтана уу.");
  }
  const key = resetKey(english);
  const updated = await transaction(async (run, postgres) => {
    const [user] = await run("SELECT id, password FROM accounts_user WHERE email = ? AND is_active = TRUE AND email_verified = TRUE"
      + (postgres ? " FOR UPDATE" : ""), email);
    if (!user) return false;
    const [challenge] = await run("SELECT * FROM void_password_reset WHERE user_id = ?", user.id);
    if (!challenge?.token_hash.startsWith("otp:") || Number(challenge.expires_at) <= Date.now()
        || challenge.attempts >= resetAttempts) return false;
    const digest = resetDigest(key, user, challenge.sent_at, code);
    if (!equal(Buffer.from(digest), Buffer.from(challenge.token_hash))) {
      await run("UPDATE void_password_reset SET attempts = attempts + 1 WHERE user_id = ?", user.id);
      return false;
    }
    const newHash = await hashPassword(password);
    if (Number(challenge.expires_at) <= Date.now()) return false;
    await run("UPDATE accounts_user SET password = ? WHERE id = ?", newHash, user.id);
    await run("UPDATE void_password_reset SET expires_at = 0 WHERE user_id = ?", user.id);
    await run("DELETE FROM void_web_session WHERE user_id = ?", user.id);
    return true;
  });
  if (!updated) throw invalidCode();
  return { message: english ? "Password updated. Sign in with your new password."
    : "Нууц үг шинэчлэгдлээ. Шинэ нууц үгээр нэвтэрнэ үү." };
}

async function rotate(context, user = null, pending = null, run = query) {
  if (context.session) await run("DELETE FROM void_web_session WHERE token_hash = ?", context.session.token_hash);
  const token = random();
  const expires = Date.now() + lifetime * 1000;
  const [session] = await run(`INSERT INTO void_web_session (token_hash, user_id, pending_email, csrf, expires_at)
    VALUES (?, ?, ?, ?, ?) RETURNING *`, tokenHash(token), user?.id ?? null, pending, random(), expires);
  context.session = session;
  context.user = user;
  context.cookie = { value: token, maxAge: lifetime };
}

function newPassword(body, english) {
  const { password, confirm_password } = body;
  if (typeof password !== "string" || password.trim().length < 12 || password.length > 128 ||
      /^(.)\1+$/su.test(password.trim()) || password !== confirm_password || password === body.current_password) {
    throw new HttpError(400, english ? "Use a different 12–128 character passphrase, not a repeated character, and confirm it."
      : "Өмнөхөөс өөр 12–128 тэмдэгттэй, нэг тэмдэгт давтаагүй нууц үг сонгоод баталгаажуулна уу.");
  }
  return password;
}

async function reauthenticate(context, body) {
  const user = member(context);
  const password = body.current_password;
  if (typeof password !== "string" || password.length > 128 || !await matchesPassword(password, user.password)) {
    throw new HttpError(403, context.english ? "Current password is incorrect." : "Одоогийн нууц үг буруу байна.");
  }
  return user;
}

export async function changePassword(context, body) {
  const user = await reauthenticate(context, body);
  const hash = await hashPassword(newPassword(body, context.english));
  await transaction(async run => {
    const [updated] = await run(`UPDATE accounts_user SET password = ? WHERE id = ? AND password = ?
      AND is_active = TRUE RETURNING *`, hash, user.id, user.password);
    if (!updated) throw new HttpError(409, "Sign in again to change your password.");
    await run("DELETE FROM void_web_session WHERE user_id = ?", user.id);
    await run("DELETE FROM void_email_change WHERE user_id = ?", user.id);
    await rotate(context, updated, null, run);
  });
  return sessionJson(context);
}

const emailChangeDigest = (key, user, email, sentAt, code) =>
  resetMac(key, "email-change", String(user.id), user.password, user.email, email, String(sentAt), code);

export async function requestEmailChange(context, body) {
  const user = await reauthenticate(context, body);
  const email = resetAddress(body);
  const unavailable = () => new HttpError(409, context.english ? "This email address is unavailable."
    : "Энэ имэйл хаягийг ашиглах боломжгүй.");
  if (!validResetAddress(email) || email === user.email) throw unavailable();
  const key = resetKey(context.english);
  const config = emailConfig(context.english);
  const challenge = await transaction(async (run, postgres) => {
    const [current] = await run("SELECT * FROM accounts_user WHERE id = ? AND is_active = TRUE"
      + (postgres ? " FOR UPDATE" : ""), user.id);
    if (!current || current.password !== user.password || current.email !== user.email) throw unavailable();
    if ((await run("SELECT id FROM accounts_user WHERE email = ? OR username = ?", email, email)).length) throw unavailable();
    const [previous] = await run("SELECT * FROM void_email_change WHERE user_id = ?", user.id);
    const now = Date.now();
    if (previous && Number(previous.sent_at) > now - resendCooldownMs) {
      throw new HttpError(429, context.english ? "Wait 60 seconds before requesting another code."
        : "Шинэ код хүсэхээс өмнө 60 секунд хүлээнэ үү.");
    }
    let code;
    do {
      code = String(randomInt(1_000_000)).padStart(6, "0");
    } while (previous && emailChangeDigest(key, user, previous.new_email, previous.sent_at, code) === previous.digest);
    const digest = emailChangeDigest(key, user, email, now, code);
    await run(`INSERT INTO void_email_change (user_id, new_email, digest, sent_at, expires_at, attempts)
      VALUES (?, ?, ?, ?, ?, 0) ON CONFLICT (user_id) DO UPDATE SET new_email = excluded.new_email,
      digest = excluded.digest, sent_at = excluded.sent_at, expires_at = excluded.expires_at, attempts = 0`,
    user.id, email, digest, now, now + codeLifetimeMinutes * 60_000);
    return { digest, code };
  });
  try {
    await sendVerificationEmail(config, email, challenge.code, context.english, { purpose: "email-change" });
  } catch (error) {
    await query("UPDATE void_email_change SET expires_at = 0 WHERE user_id = ? AND digest = ?", user.id, challenge.digest);
    throw error;
  }
  return { resend_after: 60 };
}

export async function verifyEmailChange(context, body) {
  const user = member(context);
  const code = typeof body.code === "string" ? body.code.trim() : "";
  const invalid = () => new HttpError(400, context.english ? "Incorrect or expired code."
    : "Код буруу эсвэл хугацаа нь дууссан.");
  if (!/^\d{6}$/.test(code)) throw invalid();
  const key = resetKey(context.english);
  const config = emailConfig(context.english);
  let previousEmail;
  try {
    previousEmail = await transaction(async (run, postgres) => {
      const [current] = await run("SELECT * FROM accounts_user WHERE id = ? AND is_active = TRUE"
        + (postgres ? " FOR UPDATE" : ""), user.id);
      const [pending] = await run("SELECT * FROM void_email_change WHERE user_id = ?", user.id);
      if (!current || !pending || Number(pending.expires_at) <= Date.now() || pending.attempts >= 5) return null;
      const digest = emailChangeDigest(key, current, pending.new_email, pending.sent_at, code);
      if (!equal(Buffer.from(digest), Buffer.from(pending.digest))) {
        await run("UPDATE void_email_change SET attempts = attempts + 1 WHERE user_id = ?", user.id);
        return null;
      }
      const [updated] = await run(`UPDATE accounts_user SET email = ?,
        username = CASE WHEN username = email THEN ? ELSE username END WHERE id = ? RETURNING *`,
      pending.new_email, pending.new_email, user.id);
      await run("DELETE FROM void_email_change WHERE user_id = ?", user.id);
      await run("DELETE FROM void_password_reset WHERE user_id = ?", user.id);
      await run("DELETE FROM void_web_session WHERE user_id = ?", user.id);
      await rotate(context, updated, null, run);
      return current.email;
    });
  } catch (error) {
    if (error.code === "23505" || /UNIQUE constraint failed: accounts_user/.test(error.message)) {
      throw new HttpError(409, context.english ? "This email address is unavailable."
        : "Энэ имэйл хаягийг ашиглах боломжгүй.");
    }
    throw error;
  }
  if (!previousEmail) throw invalid();
  const notify = () => sendVerificationEmail(config, previousEmail, "", context.english, { purpose: "email-changed" })
    .catch(() => {});
  if (context.after) context.after(notify);
  else await notify();
  return sessionJson(context);
}

export async function sessionJson(context) {
  if (!context.session) await rotate(context);
  const user = context.user ? publicUser(context.user) : null;
  if (user) {
    const profile = await first("SELECT username, display_name FROM void_profile WHERE user_id = ?", context.user.id);
    if (profile) {
      user.full_name = profile.display_name;
      user.profile_username = profile.username;
    }
  }
  const pendingEmail = context.session.pending_email;
  const pending = pendingEmail && await first(
    "SELECT code_sent_at FROM accounts_user WHERE email = ? AND is_active = TRUE AND email_verified = FALSE",
    pendingEmail,
  );
  const sentAt = pending?.code_sent_at;
  const sentMs = sentAt instanceof Date ? sentAt.getTime()
    : typeof sentAt === "string" ? Date.parse(sentAt.replace(" ", "T") + "Z") : NaN;
  const resendAfter = Number.isFinite(sentMs)
    ? Math.max(0, Math.ceil((sentMs + resendCooldownMs - Date.now()) / 1000)) : 0;
  return { user, pending_email: pendingEmail, csrf_token: context.session.csrf,
    ...(pendingEmail ? { resend_after: resendAfter } : {}) };
}

export async function signOut(context) {
  if (context.session) await query("DELETE FROM void_web_session WHERE token_hash = ?", context.session.token_hash);
  context.cookie = { value: "", maxAge: 0 };
  return { ok: true };
}

export function member(context, admin = false) {
  if (!context.user) throw new HttpError(403, "Sign in with a verified account.");
  if (admin && !context.user.is_staff) throw new HttpError(403, "Administrator access required.");
  return context.user;
}

function configuredOrigin(value) {
  if (!/^https?:\/\/[\w.[\]:-]+\/?$/i.test(value)) return null;
  const url = URL.parse(value);
  if (!url) return null;
  return url.origin;
}

function publicOrigin() {
  const explicit = process.env.VOID_PUBLIC_ORIGIN?.trim();
  if (explicit) return configuredOrigin(explicit);
  const domain = process.env.VERCEL_PROJECT_PRODUCTION_URL;
  return process.env.VERCEL_ENV === "production" && domain
    ? configuredOrigin(`https://${domain}`) : null;
}
const loopback = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?$/;
const localOrigins = ["http://localhost:5001", "http://127.0.0.1:5001"];
const vercelProjectOrigin = "https://void-cinematic-ssvz.vercel.app";

function requestOrigins(request) {
  const primary = publicOrigin();
  const entries = (process.env.VOID_TRUSTED_ORIGINS || "").split(",")
    .map(value => value.trim()).filter(Boolean).map(configuredOrigin);
  const valid = !entries.includes(null) && (!process.env.VOID_PUBLIC_ORIGIN?.trim() || !!primary);
  // The stable project alias may differ from Vercel's selected production URL.
  // Match it against Host; unlike the primary origin, it is not a proxy fallback.
  const allowed = [...localOrigins, vercelProjectOrigin, ...entries.filter(Boolean)];
  if (primary) allowed.push(primary);

  const headers = request.headers;
  const trustProxy = process.env.VOID_TRUST_PROXY === "1";
  const forwardedHost = trustProxy ? headers.get("x-forwarded-host") : null;
  const forwardedProto = trustProxy ? headers.get("x-forwarded-proto") : null;
  const host = (forwardedHost ?? headers.get("host") ?? "").toLowerCase();
  const matching = allowed.filter(origin => new URL(origin).host === host);
  // Next's URL can contain the listening address and a scheme derived from
  // X-Forwarded-Proto. Do not use it as proof of the external scheme.
  const target = forwardedProto === null ? matching[0]
    : matching.find(origin => origin.startsWith(forwardedProto + "://"));
  const origin = headers.get("origin");
  const referer = headers.get("referer");
  const source = origin ?? (referer === null ? null
    : /^https?:\/\//i.test(referer) ? URL.parse(referer)?.origin : undefined);
  const fetchSite = headers.get("sec-fetch-site");
  const sameSiteRequest = fetchSite === null || fetchSite === "same-origin";

  // A tunnel may replace Host with the loopback listener. In that case accept
  // only an explicitly configured HTTPS browser origin, not a forwarded host.
  const direct = forwardedHost === null && forwardedProto === null;
  const tunnelSource = direct && loopback.test(`http://${host}`) && sameSiteRequest
    && source?.startsWith("https://") && entries.includes(source) ? source : null;
  return { valid, source, sameSiteRequest, target: tunnelSource || target
    || (matching.length === 0 && direct ? primary : null) };
}

export function secureSessionCookie(request) {
  const { target } = requestOrigins(request);
  if (target?.startsWith("http://") && loopback.test(target)) return false;
  return process.env.VOID_SECURE_COOKIES === "1" || target?.startsWith("https://") === true;
}

export function checkCsrf(context, request) {
  const { valid, source, sameSiteRequest, target } = requestOrigins(request);
  const supplied = request.headers.get("x-csrftoken") || request.headers.get("x-csrf-token") || "";
  const json = request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() === "application/json";
  // Native clients and older webviews may omit browser origin headers.
  // Require a non-simple request in that case (no cross-origin CORS support).
  if (!valid || !sameSiteRequest || (source === null
    ? !json && !supplied && !(target && request.headers.get("sec-fetch-site") === "same-origin")
    : !target || source !== target)) {
    throw new HttpError(403, context.english ? "Invalid request origin." : "Хүсэлтийн эх хаяг зөвшөөрөгдөөгүй.");
  }
  if (context.user || context.session?.pending_email) {
    if (!equal(Buffer.from(supplied), Buffer.from(context.session.csrf))) {
      throw new HttpError(403, context.english ? "Refresh the page and try again." : "Хуудсаа шинэчлээд дахин оролдоно уу.");
    }
  }
}

export async function rateLimit(request, scope, limit, windowMs, user, english = true, resetIdentity) {
  const forwarded = process.env.VOID_TRUST_PROXY === "1" ? request.headers.get("x-forwarded-for") : null;
  const client = resetIdentity ?? (user ? `user:${user.id}` : forwarded?.split(",")[0]?.trim() || "unknown");
  const bucket = Math.floor(Date.now() / windowMs);
  await query("DELETE FROM void_web_rate WHERE scope = ? AND bucket < ?", scope, bucket - 1);
  const row = await first(`INSERT INTO void_web_rate (scope, client, bucket, hits) VALUES (?, ?, ?, 1)
    ON CONFLICT (scope, client, bucket) DO UPDATE SET hits = void_web_rate.hits + 1 RETURNING hits`, scope, client, bucket);
  if (row.hits > limit) throw new HttpError(429, english ? "Too many requests. Try again later."
    : "Хэт олон хүсэлт илгээлээ. Дараа дахин оролдоно уу.");
}

function codeDigest(email, code, english) {
  const secret = process.env.DJANGO_SECRET_KEY || process.env.SECRET_KEY || process.env.VOID_SECRET_KEY;
  if (!secret && (process.env.VOID_SECURE_COOKIES === "1" || publicOrigin()?.startsWith("https://")
    || process.env.VOID_TRUSTED_ORIGINS?.split(",").some(value => configuredOrigin(value.trim())?.startsWith("https://")))) {
    throw new HttpError(503, english ? "Email verification is unavailable. Try again later."
      : "Имэйл баталгаажуулалт түр боломжгүй байна.");
  }
  return createHmac("sha256", secret || "django-insecure-local-development-only")
    .update(`moviedb-email:${email}:${code}`).digest("hex");
}

async function issueCode(user, config, english) {
  let code, digest;
  do {
    code = String(randomInt(1_000_000)).padStart(6, "0");
    digest = codeDigest(user.email, code, english);
  } while (digest === user.code_hash);
  const now = Date.now();
  const sentAt = timestampNow(now);
  const updated = await first(`UPDATE accounts_user SET code_hash = ?, code_sent_at = ?, code_expires_at = ?, code_attempts = 0
    WHERE id = ? AND is_active = TRUE AND email_verified = FALSE AND (code_sent_at IS NULL OR code_sent_at <= ?) RETURNING id`,
  digest, sentAt, timestampNow(now + codeLifetimeMinutes * 60_000), user.id, timestampNow(now - resendCooldownMs));
  if (!updated) throw new HttpError(429, english ? "Wait 60 seconds before requesting another code." : "60 секундийн дараа дахин хүсээрэй.");
  try {
    await sendVerificationEmail(config, user.email, code, english);
  } catch (error) {
    // Invalidate only this send's code. Keep the cooldown, even on provider failure.
    await query(`UPDATE accounts_user SET code_expires_at = NULL
      WHERE id = ? AND email_verified = FALSE AND code_hash = ? AND code_sent_at = ?`, user.id, digest, sentAt);
    throw error;
  }
  return english ? "Check your email for the code." : "Имэйлээр код илгээлээ.";
}

export async function register(context, body, english) {
  const { password, confirm_password, accept_terms } = body;
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  const name = typeof body.full_name === "string" ? body.full_name.trim() : "";
  if (name.length < 2 || name.length > 100 || email.length > 254 || !emailPattern.test(email)
    || typeof password !== "string" || password.length < 8 || password.length > 128
    || password !== confirm_password || accept_terms !== true) {
    throw new HttpError(400, english ? "Check your name, email, password and terms." : "Нэр, имэйл, нууц үг болон нөхцөлөө шалгана уу.");
  }
  const config = emailConfig(english);
  // Validate signing configuration before creating a pending account.
  codeDigest(email, "", english);
  const user = await createUser({ email, name, password: await hashPassword(password) });
  if (!user) throw new HttpError(409, english ? "This email already has an account. Sign in to resume verification."
    : "Энэ имэйл бүртгэлтэй байна. Баталгаажуулалтаа үргэлжлүүлэхийн тулд нэвтэрнэ үү.");
  await rotate(context, null, email);
  let message;
  try {
    message = await issueCode(user, config, english);
  } catch (error) {
    if (!(error instanceof HttpError) || ![429, 502].includes(error.status)) throw error;
    message = error.message;
  }
  return { ...await sessionJson(context), email, verification_required: true, message };
}

export async function signIn(context, body, english) {
  const { username, password } = body;
  if (typeof username !== "string" || typeof password !== "string" || username.length > 254 || password.length > 128) {
    throw new HttpError(400, "Invalid email or password.");
  }
  const identity = username.trim();
  const email = identity.toLowerCase();
  const user = identity.includes("@")
    ? await first(`SELECT * FROM accounts_user WHERE (username = ? OR email = ?) AND is_active = TRUE
        ORDER BY CASE WHEN username = ? THEN 0 ELSE 1 END LIMIT 1`, email, email, email)
    : await first("SELECT * FROM accounts_user WHERE username = ? AND is_active = TRUE", identity);
  if (!user) await hashPassword(password);
  if (!user || !await matchesPassword(password, user.password)) {
    throw new HttpError(401, english ? "Invalid email or password." : "Имэйл эсвэл нууц үг буруу байна.");
  }
  if (!user.email_verified && !user.is_superuser) {
    await rotate(context, null, user.email);
    return { ...await sessionJson(context), email: user.email, verification_required: true };
  }
  await transaction(async run => {
    // Serialize session issuance with password reset, even if password
    // verification began before the reset committed.
    const [current] = await run(`UPDATE accounts_user SET last_login = ? WHERE id = ? AND password = ?
      AND is_active = TRUE RETURNING *`, timestampNow(), user.id, user.password);
    if (!current) throw new HttpError(401, english ? "Invalid email or password." : "Имэйл эсвэл нууц үг буруу байна.");
    await rotate(context, current, null, run);
  });
  return sessionJson(context);
}

export async function resend(context, english) {
  const email = context.session?.pending_email;
  const user = email && await first("SELECT * FROM accounts_user WHERE email = ? AND email_verified = FALSE AND is_active = TRUE", email);
  if (!user) throw new HttpError(403, english ? "Sign in to verify your email." : "Имэйлээ баталгаажуулахын тулд нэвтэрнэ үү.");
  const message = await issueCode(user, emailConfig(english), english);
  return { ...await sessionJson(context), message };
}

export async function verify(context, code, english) {
  const email = context.session?.pending_email;
  if (!email) throw new HttpError(403, english ? "Sign in to verify your email." : "Имэйлээ баталгаажуулахын тулд нэвтэрнэ үү.");
  if (typeof code !== "string" || !/^\d{6}$/.test(code)) throw new HttpError(400, english ? "Enter the six-digit code."
    : "Зургаан оронтой код оруулна уу.");
  const digest = codeDigest(email, code, english);
  const now = timestampNow();
  const user = await first(`UPDATE accounts_user SET code_attempts = code_attempts + 1,
    email_verified = CASE WHEN code_hash = ? THEN TRUE ELSE FALSE END,
    code_expires_at = CASE WHEN code_hash = ? OR code_attempts >= 4 THEN NULL ELSE code_expires_at END,
    code_hash = CASE WHEN code_hash = ? THEN '' ELSE code_hash END
    WHERE email = ? AND is_active = TRUE AND email_verified = FALSE AND code_expires_at > ? AND code_attempts < 5
    RETURNING *`, digest, digest, digest, email, now);
  if (!user?.email_verified) {
    if (user?.code_attempts >= 5) throw new HttpError(429, english ? "Too many incorrect attempts. Request a new code."
      : "Хэт олон удаа буруу код орууллаа. Шинэ код хүснэ үү.");
    throw new HttpError(400, english ? "Incorrect or expired code." : "Код буруу эсвэл хугацаа дууссан.");
  }
  await query("UPDATE accounts_user SET last_login = ? WHERE id = ?", now, user.id);
  await rotate(context, user);
  return sessionJson(context);
}
