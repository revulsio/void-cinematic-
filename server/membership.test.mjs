import assert from "node:assert/strict";
import { after, test } from "node:test";
import { closeDatabase, createUser, first, query } from "./db.mjs";
import { adminChange, adminOverview, createInvoice, invoice, membership, saveAccent } from "./membership.mjs";

process.env.VOID_SQLITE_PATH = ":memory:";
if (process.env.VOID_TEST_POSTGRES !== "1") process.env.POSTGRES_DB = "";
after(closeDatabase);
process.env.MDPAY_API_URL = "https://mdpay-web.vercel.app/api/merchant";
process.env.MDPAY_API_KEY = "mock-only";
process.env.MDPAY_DEMO_MODE = "true";
delete process.env.MDPAY_INVOICE_IMMUTABILITY_CONFIRMED;
process.env.QPAY_ENV = "";
const qr = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aZ1sAAAAASUVORK5CYII=";

test("demo checkout binds server price and ownership; concurrent checks grant exactly once", async t => {
  const owner = await createUser({ email: "member@example.test", name: "Owner", password: "unused" });
  const stranger = await createUser({ email: "other@example.test", name: "Other", password: "unused" });
  const admin = await createUser({ email: "admin@example.test", name: "Admin", password: "unused", admin: true });
  const context = { user: owner, params: new URLSearchParams() };
  let creates = 0;
  let paid = false;
  let patch = {};
  const references = new Map();
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(options.headers.Authorization, "Bearer mock-only");
    assert.equal(url.pathname, "/api/merchant");
    if (options.method === "GET") {
      const id = url.searchParams.get("invoice_id");
      return Response.json({ invoice_id: id, reference: references.get(id),
        status: paid ? "PAID" : "PENDING", paid,
        paid_at: paid ? new Date().toISOString() : null, ...patch });
    }
    creates++;
    const input = JSON.parse(options.body);
    assert.equal(options.headers["Content-Type"], "application/json");
    assert.equal(input.amount, input.description.includes("Infinity") ? 9900 : 4900);
    const id = String(100 + creates);
    references.set(id, input.reference);
    return Response.json({
      invoice_id: id, amount: String(input.amount), currency: "MNT", reference: input.reference,
      status: "PENDING", expires_at: new Date(Date.now() + 60_000).toISOString(),
      payment_url: "https://mdpay-web.vercel.app/pay/" + id, qr_code: qr,
    }, { status: 201 });
  });
  await assert.rejects(saveAccent(context, { accent: "gold" }), { status: 403 });
  const initial = await createInvoice(context, { plan: "plus", amount: 1 });
  const { reference } = initial.invoice;
  assert.equal((await createInvoice(context, { plan: "plus" })).invoice.reference, reference);
  assert.notEqual((await createInvoice(context, { plan: "infinity" })).invoice.reference, reference);
  assert.equal(creates, 2);
  await assert.rejects(invoice({ ...context, user: stranger }, { reference }), { status: 404 });
  assert.equal((await invoice(context, { reference, status: "PAID" })).membership.plan, "free");
  paid = true;
  for (patch of [{ invoice_id: "999" }, { reference: "WRONG" }, { paid: false },
    { paid_at: "invalid" }, { paid_at: "2020-01-01T00:00:00.000Z" },
    { paid_at: "2099-01-01T00:00:00.000Z" }]) {
    await assert.rejects(invoice(context, { reference }), { status: 502 });
  }
  assert.equal((await membership(owner.id)).plan, "free");
  patch = {};
  assert.equal((await invoice(context, { reference })).invoice.status, "PAID_REVIEW");
  assert.equal((await membership(owner.id)).plan, "free");
  process.env.MDPAY_INVOICE_IMMUTABILITY_CONFIRMED = "true";
  t.after(() => { delete process.env.MDPAY_INVOICE_IMMUTABILITY_CONFIRMED; });
  const results = await Promise.all([invoice(context, { reference }), invoice(context, { reference })]);
  assert.deepEqual(results.map(result => result.invoice.status), ["PAID", "PAID"]);
  const grant = await first("SELECT * FROM void_membership_grant WHERE id = ?", reference);
  assert.equal(grant.ends_at - grant.starts_at, 30 * 86_400_000);
  assert.equal(Number((await first("SELECT COUNT(*) AS count FROM void_membership_grant")).count), 1);
  assert.equal((await saveAccent(context, { accent: "gold" })).membership.accent, "gold");
  assert.equal((await membership(owner.id, query, Number(grant.ends_at))).plan, "free");
  await assert.rejects(adminOverview(context), { status: 403 });
  const administrator = { ...context, user: admin };
  await adminChange(administrator, { user_id: String(owner.id), action: "infinity" });
  assert.equal((await membership(owner.id)).plan, "infinity");
  assert.equal((await adminOverview(administrator)).volume, 4900);
  const renewal = (await createInvoice(context, { plan: "plus" })).invoice;
  await invoice(context, { reference: renewal.reference });
  const renewed = await first("SELECT * FROM void_membership_grant WHERE id = ?", renewal.reference);
  assert.equal(Number(renewed.starts_at), Number(grant.ends_at));
  assert.equal(Number(renewed.ends_at) - Number(renewed.starts_at), 30 * 86_400_000);
  await adminChange(administrator, { user_id: String(owner.id), action: "revoke" });
  assert.equal((await invoice(context, { reference })).membership.plan, "free");
  assert.equal(Number((await first("SELECT COUNT(*) AS count FROM void_membership_audit")).count), 2);
  process.env.MDPAY_DEMO_MODE = "false";
  t.after(() => { process.env.MDPAY_DEMO_MODE = "true"; });
  await assert.rejects(createInvoice(context, { plan: "plus" }), { status: 503 });
});

test("MDPay rejects failures without granting access and retries expired or failed invoices safely", async t => {
  const user = await createUser({ email: "retry@example.test", name: "Retry", password: "unused" });
  const context = { user, params: new URLSearchParams() };
  let reply = "reject";
  let created = 0;
  const references = new Map();
  let release;
  const hold = new Promise(resolve => { release = resolve; });
  t.mock.method(globalThis, "fetch", async (url, options) => {
    if (options.method === "GET") {
      const id = url.searchParams.get("invoice_id");
      return Response.json({ invoice_id: id, reference: references.get(id), status: "EXPIRED", paid: false });
    }
    created++;
    if (reply === "reject") return Response.json({ error: "Invalid API key" }, { status: 401 });
    if (reply === "malformed") return Response.json({ invoice_id: 777 }, { status: 201 });
    if (reply === "hold") await hold;
    const id = String(1000 + created);
    const reference = JSON.parse(options.body).reference;
    references.set(id, reference);
    return Response.json({
      invoice_id: id, amount: reply === "wrong-amount" ? "1" : "4900.00", currency: "MNT",
      reference, status: "PENDING", expires_at: new Date(Date.now() + 60_000).toISOString(),
      payment_url: "https://mdpay-web.vercel.app/pay/demo",
      qr_code: qr,
    }, { status: 201 });
  });
  const plan = { plan: "plus" };
  await assert.rejects(createInvoice(context, plan), { status: 502 });
  assert.equal((await first("SELECT status FROM void_membership_payment WHERE user_id = ?", user.id)).status, "FAILED");
  reply = "malformed";
  await assert.rejects(createInvoice(context, plan), { status: 502 });
  await assert.rejects(createInvoice(context, plan), { status: 409 });
  await query("UPDATE void_membership_payment SET expires_at = ? WHERE user_id = ? AND status = 'UNCONFIRMED'", Date.now() - 1, user.id);
  reply = "hold";
  const creating = createInvoice(context, plan);
  try {
    while (created < 3) await new Promise(resolve => setImmediate(resolve));
    await assert.rejects(createInvoice(context, plan), { status: 409 });
  } finally {
    release();
  }
  const { invoice: firstInvoice } = await creating;
  assert.equal(firstInvoice.qr_code, qr);
  const expired = await invoice(context, { reference: firstInvoice.reference, status: "PAID" });
  assert.equal(expired.invoice.status, "EXPIRED");
  assert.equal(expired.membership.plan, "free");
  reply = "success";
  const { invoice: nextInvoice } = await createInvoice(context, plan);
  assert.notEqual(nextInvoice.reference, firstInvoice.reference);
  assert.equal(nextInvoice.qr_code, qr);
  assert.equal(nextInvoice.payment_url, "https://mdpay-web.vercel.app/pay/demo");
  await query("UPDATE void_membership_payment SET expires_at = ? WHERE reference = ?", Date.now() - 1, nextInvoice.reference);
  reply = "wrong-amount";
  await assert.rejects(createInvoice(context, plan), { status: 502 });
  await query("UPDATE void_membership_payment SET expires_at = ? WHERE user_id = ? AND status = 'UNCONFIRMED'", Date.now() - 1, user.id);
  reply = "success";
  assert.notEqual((await createInvoice(context, plan)).invoice.reference, nextInvoice.reference);
});

test("QPay opens a QR invoice and grants only after the correct payment clears", async t => {
  for (const [name, value] of Object.entries({
    QPAY_ENV: "sandbox", QPAY_USERNAME: "test", QPAY_PASSWORD: "test", QPAY_INVOICE_CODE: "TEST",
  })) {
    process.env[name] = value;
    t.after(() => { delete process.env[name]; });
  }
  const user = await createUser({ email: "qpay@example.test", name: "QPay user", password: "unused" });
  const context = { user, params: new URLSearchParams() };
  let amount = 1;
  let creations = 0;
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.equal(new URL(url).host, "merchant-sandbox.qpay.mn");
    const path = new URL(url).pathname;
    if (path === "/v2/auth/token") {
      assert.equal(options.headers.Authorization, "Basic dGVzdDp0ZXN0");
      return Response.json({ access_token: "token" });
    }
    assert.equal(options.headers.Authorization, "Bearer token");
    const input = JSON.parse(options.body);
    if (path === "/v2/invoice") {
      creations++;
      assert.equal(input.amount, 9900);
      return Response.json({ invoice_id: "qpay-1", qr_image: "iVBORw0KGgo=" });
    }
    assert.equal(path, "/v2/payment/check");
    assert.equal(input.object_id, "qpay-1");
    return Response.json({ rows: [{ payment_status: "PAID", payment_currency: "MNT", payment_amount: amount }] });
  });
  const checkout = { plan: "infinity", provider: "qpay", amount: 1 };
  const { invoice: created } = await createInvoice(context, checkout);
  assert.equal(created.provider, "qpay");
  assert.match(created.qr_code, /^data:image\/png;base64,/);
  assert.equal((await createInvoice(context, checkout)).invoice.reference, created.reference);
  assert.equal(creations, 1);
  const request = { reference: created.reference };
  assert.equal((await invoice(context, request)).membership.plan, "free");
  amount = 9900;
  assert.equal((await invoice(context, request)).membership.plan, "infinity");
  assert.equal((await invoice(context, request)).invoice.status, "PAID");
});
