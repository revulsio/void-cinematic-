import { randomUUID } from "node:crypto";
import { member } from "./auth.mjs";
import { browse, HttpError, itemById } from "./catalog.mjs";
import { first, query, transaction } from "./db.mjs";
import { createQpayInvoice, qpayConfig, qpayPaid } from "./qpay.mjs";

const day = 86_400_000;
const merchant = "https://mdpay-web.vercel.app/api/merchant";
const accents = ["violet", "gold", "rose", "teal"];
const paidPlans = ["plus", "infinity"];
const rank = { free: 0, plus: 1, infinity: 2 };
const creationWindow = 20_000;
const uncertainWindow = 30_000;
const png = /^data:image\/png;base64,([A-Za-z0-9+/]+={0,2})$/;

function providerTime(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(value)) return NaN;
  const time = Date.parse(value);
  const canonical = value.includes(".") ? value : value.slice(0, -1) + ".000Z";
  return Number.isFinite(time) && new Date(time).toISOString() === canonical ? time : NaN;
}

function validPng(value) {
  const encoded = typeof value === "string" && value.length <= 400_000 && png.exec(value)?.[1];
  if (!encoded) return false;
  const bytes = Buffer.from(encoded, "base64");
  return bytes.toString("base64") === encoded && bytes.length >= 45 &&
    bytes.subarray(0, 16).toString("hex") === "89504e470d0a1a0a0000000d49484452" &&
    bytes.readUInt32BE(16) > 0 && bytes.readUInt32BE(16) <= 2048 &&
    bytes.readUInt32BE(20) > 0 && bytes.readUInt32BE(20) <= 2048 &&
    bytes.subarray(-12).toString("hex") === "0000000049454e44ae426082";
}

function config() {
  const key = process.env.MDPAY_API_KEY?.trim();
  const url = process.env.MDPAY_API_URL || merchant;
  return process.env.MDPAY_DEMO_MODE === "true" && key && url === merchant
    ? { key, url, immutable: process.env.MDPAY_INVOICE_IMMUTABILITY_CONFIRMED === "true" } : null;
}

class MDPayError extends Error {
  constructor(operation, reason, upstreamStatus) {
    super("MDPay request could not be confirmed.");
    this.upstreamStatus = upstreamStatus;
    // Never log request headers, URLs with invoice IDs, or arbitrary provider text.
    console.warn("MDPay demo", { operation, reason, upstreamStatus });
  }

  get rejected() {
    return [400, 401, 403, 404, 405, 415, 422, 429].includes(this.upstreamStatus);
  }
}

function paymentError(context, status, en, mn) {
  return new HttpError(status, context.english === false ? mn : en);
}

async function mdpay(settings, body, invoiceId) {
  const url = new URL(settings.url);
  const operation = body ? "create" : "status";
  if (invoiceId) url.searchParams.set("invoice_id", invoiceId);
  let response;
  try {
    response = await fetch(url, {
      method: body ? "POST" : "GET",
      headers: { Authorization: "Bearer " + settings.key, Accept: "application/json",
        ...(body ? { "Content-Type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(8000),
      redirect: "error",
      cache: "no-store",
    });
  } catch (error) {
    throw new MDPayError(operation, error.name === "TimeoutError" ? "timeout" : "transport");
  }
  if (response.status !== (body ? 201 : 200)) {
    const payload = await response.json().catch(() => null);
    const error = payload?.error ?? payload?.message;
    const reason = typeof error === "string" && /unauthoriz|api.?key|forbidden/i.test(error)
      ? "authentication" : typeof error === "string" && /not found/i.test(error)
        ? "not_found" : "http_error";
    throw new MDPayError(operation, reason, response.status);
  }
  return response.json().catch(() => { throw new MDPayError(operation, "invalid_json", response.status); });
}

const activeSql = `SELECT plan, ends_at FROM void_membership_grant
  WHERE user_id = ? AND starts_at <= ? AND ends_at > ? AND revoked_at IS NULL
  ORDER BY CASE WHEN plan = 'infinity' THEN 0 ELSE 1 END, ends_at DESC LIMIT 1`;

export async function membership(userId, run = query, now = Date.now()) {
  const [grant] = await run(activeSql, userId, now, now);
  const [period] = grant ? await run(`SELECT MAX(ends_at) AS latest FROM void_membership_grant
    WHERE user_id = ? AND plan = ? AND revoked_at IS NULL`, userId, grant.plan) : [];
  const [style] = grant ? await run("SELECT accent FROM void_membership_style WHERE user_id = ?", userId) : [];
  const [design] = grant?.plan === "infinity"
    ? await run("SELECT design FROM void_membership_design WHERE user_id = ?", userId) : [];
  return { plan: grant?.plan ?? "free", expires_at: period ? Number(period.latest) : null,
    accent: style?.accent ?? null, design: design?.design ?? null };
}

function payment(row, checkout = false) {
  const provider = row.reference.startsWith("VOID-QPAY-") ? "qpay" : "mdpay";
  return {
    reference: row.reference, plan: row.plan, amount: row.amount, provider,
    status: ["CREATING", "UNCONFIRMED"].includes(row.status) &&
      Math.min(Number(row.expires_at), Number(row.created_at) + 2 * uncertainWindow) <= Date.now() ? "FAILED"
      : provider === "mdpay" && row.status === "PENDING" && Number(row.expires_at) <= Date.now() ? "EXPIRED" : row.status,
    expires_at: Number(row.expires_at), created_at: Number(row.created_at),
    paid_at: row.paid_at == null ? null : Number(row.paid_at),
    ...(checkout ? { payment_url: row.payment_url, qr_code: row.qr_code } : {}),
  };
}

export async function overview(context) {
  const userId = member(context).id;
  const [current, plans, history] = await Promise.all([
    membership(userId),
    query("SELECT id, amount, days FROM void_membership_plan ORDER BY amount"),
    query("SELECT * FROM void_membership_payment WHERE user_id = ? ORDER BY created_at DESC LIMIT 50", userId),
  ]);
  const qpay = qpayConfig();
  return { membership: current, plans, demo_checkout_enabled: !!config(),
    default_payment_provider: "mdpay",
    qpay_checkout_enabled: !!qpay, qpay_sandbox: qpay?.sandbox ?? false,
    history: history.map(row => payment(row)) };
}

function lockUser(run, postgres, id) {
  return run("SELECT id FROM accounts_user WHERE id = ?" + (postgres ? " FOR UPDATE" : ""), id);
}

export async function createInvoice(context, body) {
  const userId = member(context).id;
  if (body.provider != null && !["qpay", "mdpay"].includes(body.provider)) {
    throw new HttpError(400, "Choose a supported payment provider.");
  }
  const qpay = body.provider === "qpay";
  const settings = qpay ? qpayConfig() : config();
  if (!settings) throw paymentError(context, 503, qpay ? "QPay is not configured." : "MDPay demo is not configured.",
    qpay ? "QPay тохируулаагүй байна." : "MDPay демо төлбөр тохируулаагүй байна.");
  if (!paidPlans.includes(body.plan)) throw new HttpError(400, "Choose a paid membership plan.");
  const plan = await first("SELECT amount, days FROM void_membership_plan WHERE id = ?", body.plan);
  const prefix = qpay ? (settings.sandbox ? "VOID-QPAY-TEST-" : "VOID-QPAY-LIVE-") : "VOID-SUB-";
  const reference = prefix + randomUUID();
  const existing = await transaction(async (run, postgres) => {
    await lockUser(run, postgres, userId);
    const now = Date.now();
    const [open] = await run(`SELECT * FROM void_membership_payment WHERE user_id = ?
      AND reference LIKE ? AND (
        (status = 'PENDING' AND (expires_at > ? OR ? = 1))
        OR (status = 'CREATING' AND expires_at > ? AND created_at > ?)
        OR (status = 'UNCONFIRMED' AND expires_at > ? AND created_at > ?))
      AND plan = ?
      ORDER BY CASE WHEN status = 'PENDING' THEN 0 ELSE 1 END, created_at DESC LIMIT 1`,
    userId, prefix + "%", now, Number(qpay), now, now - creationWindow,
    now, now - 2 * uncertainWindow, body.plan);
    if (open) {
      if (open.status === "PENDING") return open;
      throw paymentError(context, 409, "Invoice creation is still being confirmed. Try again in up to 30 seconds.",
        "Нэхэмжлэл үүссэн эсэхийг баталгаажуулж байна. 30 секундийн дараа дахин оролдоно уу.");
    }
    await run(`INSERT INTO void_membership_payment
      (reference, user_id, plan, amount, status, created_at, expires_at)
      VALUES (?, ?, ?, ?, 'CREATING', ?, ?)`, reference, userId, body.plan, plan.amount, now, now + creationWindow);
    return null;
  });
  if (existing) return { invoice: payment(existing, true), resumed: true };
  const title = body.plan === "plus" ? "Plus" : "Infinity";
  try {
    if (qpay) {
      const result = await createQpayInvoice(settings, {
        amount: Number(plan.amount), description: `Void Cinema ${title} - ${plan.days} days`, reference,
      });
      const row = await first(`UPDATE void_membership_payment SET status = 'PENDING',
        invoice_id = ?, qr_code = ? WHERE reference = ? RETURNING *`,
      result.id, result.qr, reference);
      return { invoice: payment(row, true) };
    }
    const result = await mdpay(settings, {
      amount: Number(plan.amount), description: `Void Cinema ${title} - ${plan.days} days`, reference,
    });
    const invoiceId = result?.invoice_id;
    const validId = typeof invoiceId === "string" && /^[1-9]\d{0,29}$/.test(invoiceId);
    const expires = providerTime(result?.expires_at);
    let checkout;
    try { checkout = new URL(result?.payment_url); } catch { /* Reject below. */ }
    const invalid = [
      [validId, "invoice_id"],
      [typeof result?.amount === "string" && /^\d+(?:\.0+)?$/.test(result.amount) &&
        Number(result.amount) === Number(plan.amount), "amount"],
      [result?.currency === "MNT", "currency"],
      [result?.reference === reference, "reference"],
      [result?.status === "PENDING", "status"],
      [Number.isSafeInteger(expires) && expires > Date.now() && expires <= 8.64e15, "expires_at"],
      [checkout?.origin === new URL(merchant).origin && !checkout.username && !checkout.password, "payment_url"],
      [validPng(result?.qr_code), "qr_code"],
    ].filter(([valid]) => !valid).map(([, field]) => field);
    if (invalid.length) throw new MDPayError("create", "invalid_fields:" + invalid.join(","));
    const row = await first(`UPDATE void_membership_payment SET status = 'PENDING',
      invoice_id = ?, expires_at = ?, payment_url = ?, qr_code = ? WHERE reference = ? RETURNING *`,
    invoiceId, expires, checkout.href, result.qr_code, reference);
    return { invoice: payment(row, true) };
  } catch (error) {
    const rejected = error instanceof MDPayError && error.rejected;
    await query("UPDATE void_membership_payment SET status = ?, expires_at = ? WHERE reference = ? AND status = 'CREATING'",
      rejected ? "FAILED" : "UNCONFIRMED", Date.now() + (rejected ? 0 : uncertainWindow), reference);
    if (qpay) throw paymentError(context, 502, "QPay could not confirm the invoice.",
      "QPay нэхэмжлэлийг баталгаажуулж чадсангүй.");
    throw paymentError(context, 502,
      rejected ? "MDPay rejected the demo invoice. No payment was made." : "Demo invoice could not be confirmed. Try again in up to 30 seconds.",
      rejected ? "MDPay демо нэхэмжлэлийг хүлээн авсангүй. Төлбөр хийгдээгүй." : "Демо нэхэмжлэл баталгаажаагүй. 30 секундийн дараа дахин оролдоно уу.");
  }
}

async function providerStatus(context, row) {
  if (row.reference.startsWith("VOID-QPAY-")) {
    const settings = qpayConfig();
    if (!settings || settings.sandbox !== row.reference.startsWith("VOID-QPAY-TEST-")) {
      throw new HttpError(503, "This QPay invoice's environment is not configured.");
    }
    return await qpayPaid(settings, row.invoice_id, row.amount) ? { status: "PAID", paidAt: Date.now() } : { status: "PENDING" };
  }
  const settings = config();
  if (!settings) throw paymentError(context, 503, "MDPay demo verification is not configured.",
    "MDPay демо төлбөр шалгах тохиргоо байхгүй байна.");
  try {
    const result = await mdpay(settings, null, row.invoice_id);
    if (result?.invoice_id !== row.invoice_id || result.reference !== row.reference ||
        !["PENDING", "PAID", "EXPIRED", "FAILED", "CANCELLED"].includes(result.status) ||
        result.paid !== (result.status === "PAID")) {
      throw new MDPayError("status", "invoice_mismatch");
    }
    if (result.status !== "PAID") return { status: result.status === "CANCELLED" ? "FAILED" : result.status };
    const paidAt = providerTime(result.paid_at);
    if (!(paidAt >= Number(row.created_at) && paidAt <= Number(row.expires_at) && paidAt <= Date.now())) {
      throw new MDPayError("status", "invalid_paid_at");
    }
    return { status: settings.immutable ? "PAID" : "PAID_REVIEW", paidAt };
  } catch {
    throw paymentError(context, 502, "MDPay could not verify this demo payment. Try again.",
      "MDPay демо төлбөрийг баталгаажуулж чадсангүй. Дахин шалгана уу.");
  }
}

async function grant(run, id, userId, plan, now) {
  const [existing] = await run(`SELECT MAX(ends_at) AS latest FROM void_membership_grant
    WHERE user_id = ? AND plan = ? AND revoked_at IS NULL`, userId, plan);
  const [{ days }] = await run("SELECT days FROM void_membership_plan WHERE id = ?", plan);
  const starts = Math.max(now, Number(existing.latest));
  await run(`INSERT INTO void_membership_grant (id, user_id, plan, starts_at, ends_at)
    VALUES (?, ?, ?, ?, ?)`, id, userId, plan, starts, starts + days * day);
}

export async function invoice(context, body) {
  const userId = member(context).id;
  const reference = body.reference ?? context.params.get("reference");
  if (typeof reference !== "string" || !reference || reference.length > 64) {
    throw paymentError(context, 400, "Invalid invoice reference.", "Нэхэмжлэлийн дугаар буруу байна.");
  }
  let row = await first("SELECT * FROM void_membership_payment WHERE reference = ? AND user_id = ?", reference, userId);
  if (!row) throw paymentError(context, 404, "Invoice not found.", "Нэхэмжлэл олдсонгүй.");
  const canVerify = row.status === "PENDING" || (row.status === "PAID_REVIEW" && config()?.immutable);
  const verified = body.reference && canVerify ? await providerStatus(context, row) : null;
  if (verified && verified.status !== "PENDING") {
    const { status, paidAt } = verified;
    row = await transaction(async (run, postgres) => {
      await lockUser(run, postgres, userId);
      const now = Date.now();
      const [updated] = await run(`UPDATE void_membership_payment SET status = ?, paid_at = ?,
        qr_code = NULL, payment_url = NULL WHERE reference = ? AND user_id = ?
        AND (status = 'PENDING' OR (status = 'PAID_REVIEW' AND ? = 'PAID')) RETURNING *`,
      status, paidAt ?? null, reference, userId, status);
      if (updated && status === "PAID") await grant(run, reference, userId, updated.plan, now);
      return updated ?? (await run("SELECT * FROM void_membership_payment WHERE reference = ? AND user_id = ?", reference, userId))[0];
    });
  }
  return { invoice: payment(row, true), membership: await membership(userId) };
}

export async function saveAccent(context, body) {
  const userId = member(context).id;
  if (!accents.includes(body.accent)) throw new HttpError(400, "Choose a supported accent.");
  return transaction(async (run, postgres) => {
    await lockUser(run, postgres, userId);
    if (rank[(await membership(userId, run)).plan] < rank.plus) throw new HttpError(403, "Void Plus membership required.");
    await run(`INSERT INTO void_membership_style (user_id, accent) VALUES (?, ?)
      ON CONFLICT (user_id) DO UPDATE SET accent = excluded.accent`, userId, body.accent);
    return { membership: await membership(userId, run) };
  });
}

export async function saveDesign(context, body) {
  const id = member(context).id;
  if (!["classic", "marquee", "panorama"].includes(body.design)) throw new HttpError(400, "Choose a profile design.");
  return transaction(async (run, postgres) => {
    await lockUser(run, postgres, id);
    if ((await membership(id, run)).plan !== "infinity") throw new HttpError(403, "Void Infinity membership required.");
    await run(`INSERT INTO void_membership_design (user_id, design) VALUES (?, ?)
      ON CONFLICT (user_id) DO UPDATE SET design = excluded.design`, id, body.design);
    return { membership: await membership(id, run) };
  });
}

async function plus(context) {
  const id = member(context).id;
  if ((await membership(id)).plan === "free") throw new HttpError(403, "Void Plus membership required.");
  return id;
}

export async function insights(context) {
  const id = await plus(context);
  const year = new Date().getUTCFullYear();
  const rows = await query(`SELECT SUBSTR(watched_on, 6, 2) AS month, COUNT(*) AS views,
    COUNT(DISTINCT movie_id) AS unique_films, AVG(rating) AS rating
    FROM void_film_diary WHERE user_id = ? AND watched_on LIKE ?
    GROUP BY SUBSTR(watched_on, 6, 2) ORDER BY month`, id, year + "-%");
  const dna = await first(`SELECT COUNT(*) AS views, COUNT(DISTINCT movie_id) AS unique_films,
    AVG(rating) AS rating, SUM(CASE WHEN rewatched THEN 1 ELSE 0 END) AS rewatches
    FROM void_film_diary WHERE user_id = ?`, id);
  const numbers = row => Object.fromEntries(Object.entries(row).map(([key, value]) => [key, value == null ? null : Number(value)]));
  const result = { year, dna: numbers(dna), months: rows.map(numbers) };
  const now = Date.now();
  if ((await membership(id)).plan === "infinity") {
    const watched = await query(`SELECT DISTINCT watched_on FROM void_film_diary WHERE user_id = ?
      AND watched_on BETWEEN ? AND ? ORDER BY watched_on`, id,
    new Date(now - 29 * day).toISOString().slice(0, 10), new Date(now).toISOString().slice(0, 10));
    const dates = new Set(watched.map(row => row.watched_on));
    result.experimental_activity = Array.from({ length: 30 }, (_, index) => {
      const date = new Date(now - (29 - index) * day).toISOString().slice(0, 10);
      return { date, watched: dates.has(date) };
    });
  }
  return result;
}

export async function collections(context, body) {
  const id = await plus(context);
  if (body.action) {
    await transaction(async (run, postgres) => {
      await lockUser(run, postgres, id);
      if ((await membership(id, run)).plan === "free") throw new HttpError(403, "Void Plus membership required.");
      if (body.action === "delete" && typeof body.id === "string") {
        await run("DELETE FROM void_custom_collection WHERE id = ? AND user_id = ?", body.id, id);
        return;
      }
      const title = typeof body.title === "string" ? body.title.trim() : "";
      const ids = body.movie_ids;
      if (body.action !== "create" || !title || title.length > 80 ||
          !Array.isArray(ids) || ids.length > 30 || !ids.every(value => Number.isSafeInteger(value) && value > 0)) {
        throw new HttpError(400, "Invalid collection.");
      }
      const [count] = await run("SELECT COUNT(*) AS total FROM void_custom_collection WHERE user_id = ?", id);
      if (Number(count.total) >= 20) throw new HttpError(409, "Collection limit reached.");
      await run("INSERT INTO void_custom_collection (id, user_id, title, movie_ids, created_at) VALUES (?, ?, ?, ?, ?)",
        randomUUID(), id, title, JSON.stringify([...new Set(ids)]), Date.now());
    });
  }
  const lists = await query("SELECT id, title, movie_ids FROM void_custom_collection WHERE user_id = ? ORDER BY created_at DESC", id);
  return { collections: lists.map(list => ({ ...list, movie_ids: JSON.parse(list.movie_ids) })) };
}

export async function diaryPicks(context) {
  const id = await plus(context);
  const seen = await query("SELECT DISTINCT movie_id FROM void_film_diary WHERE user_id = ?", id);
  const watched = new Set(seen.map(row => Number(row.movie_id)));
  const favorites = await query("SELECT movie_id FROM void_profile_top WHERE user_id = ? ORDER BY rank LIMIT 1", id);
  const favorite = favorites[0] ? await itemById(Number(favorites[0].movie_id), context.language) : null;
  const genre = favorite?.genres?.[0];
  const { items } = await browse({ genre, language: context.language });
  return { items: items.filter(movie => !watched.has(Number(movie.id))).slice(0, 6) };
}

export async function adminOverview(context) {
  member(context, true);
  const term = (context.params.get("q") || "").trim().toLowerCase().slice(0, 100);
  const filter = context.params.get("status") || "";
  const planFilter = context.params.get("plan") || "";
  const now = Date.now();
  const [users, invoices, volume, counts, audit] = await Promise.all([
    query(`WITH members AS (SELECT u.id, u.username,
      (SELECT plan FROM void_membership_grant g WHERE g.user_id = u.id AND revoked_at IS NULL
        AND starts_at <= ? AND ends_at > ? ORDER BY CASE WHEN plan = 'infinity' THEN 0 ELSE 1 END LIMIT 1) AS plan,
      EXISTS (SELECT 1 FROM void_membership_grant g WHERE g.user_id = u.id
        AND ends_at <= ? AND revoked_at IS NULL) AS had_membership
      FROM accounts_user u WHERE LOWER(u.username) LIKE ?)
      SELECT * FROM members WHERE ? = '' OR COALESCE(plan, 'free') = ?
        OR (? = 'expired' AND plan IS NULL AND had_membership)
      ORDER BY id DESC LIMIT 100`, now, now, now, "%" + term + "%", planFilter, planFilter, planFilter),
    query(`SELECT p.*, u.username FROM void_membership_payment p JOIN accounts_user u ON u.id = p.user_id
      WHERE LOWER(u.username) LIKE ? AND (? = '' OR
        CASE WHEN p.status = 'PENDING' AND p.reference NOT LIKE 'VOID-QPAY-%'
          AND p.expires_at <= ? THEN 'EXPIRED' ELSE p.status END = ?)
      ORDER BY p.created_at DESC LIMIT 100`, "%" + term + "%", filter, now, filter),
    first(`SELECT COALESCE(SUM(amount), 0) AS amount FROM void_membership_payment
      WHERE status = 'PAID' AND reference NOT LIKE 'VOID-QPAY-LIVE-%'`),
    first(`WITH per_user AS (
      SELECT user_id,
        MAX(CASE WHEN starts_at <= ? AND ends_at > ? AND revoked_at IS NULL
          THEN CASE WHEN plan = 'infinity' THEN 2 ELSE 1 END ELSE 0 END) AS tier,
        MAX(CASE WHEN ends_at <= ? AND revoked_at IS NULL THEN 1 ELSE 0 END) AS expired
      FROM void_membership_grant GROUP BY user_id
    ) SELECT COUNT(CASE WHEN tier > 0 THEN 1 END) AS active,
      COUNT(CASE WHEN tier = 1 THEN 1 END) AS plus,
      COUNT(CASE WHEN tier = 2 THEN 1 END) AS infinity,
      COUNT(CASE WHEN tier = 0 AND expired = 1 THEN 1 END) AS expired FROM per_user`, now, now, now),
    query(`SELECT a.action, a.created_at, a.actor_id, a.user_id, u.username
      FROM void_membership_audit a LEFT JOIN accounts_user u ON u.id = a.user_id
      WHERE LOWER(COALESCE(u.username, '')) LIKE ? ORDER BY a.created_at DESC LIMIT 50`, "%" + term + "%"),
  ]);
  return { users: users.map(user => ({ ...user, id: String(user.id), plan: user.plan ?? "free" })),
    invoices: invoices.map(row => ({ ...payment(row), username: row.username })),
    audit: audit.map(row => ({ ...row, created_at: Number(row.created_at) })),
    volume: Number(volume.amount), active: Number(counts.active), expired: Number(counts.expired),
    plus: Number(counts.plus), infinity: Number(counts.infinity) };
}

export async function adminChange(context, body) {
  const actor = member(context, true);
  const { user_id: id, action } = body;
  if (typeof id !== "string" || !/^\d{1,16}$/.test(id) || ![...paidPlans, "revoke"].includes(action)) {
    throw new HttpError(400, "Invalid membership action.");
  }
  return transaction(async (run, postgres) => {
    if (!(await lockUser(run, postgres, id)).length) throw new HttpError(404, "Member not found.");
    const now = Date.now();
    const auditId = randomUUID();
    if (action === "revoke") {
      await run("UPDATE void_membership_grant SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL AND ends_at > ?", now, id, now);
    } else {
      await grant(run, auditId, id, action, now);
    }
    await run("INSERT INTO void_membership_audit (id, actor_id, user_id, action, created_at) VALUES (?, ?, ?, ?, ?)",
      auditId, actor.id, id, action, now);
    return { membership: await membership(id, run) };
  });
}
