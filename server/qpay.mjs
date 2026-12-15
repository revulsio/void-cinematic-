import { HttpError } from "./catalog.mjs";

export function qpayConfig() {
  const { QPAY_ENV, QPAY_USERNAME, QPAY_PASSWORD, QPAY_INVOICE_CODE, QPAY_CALLBACK_URL } = process.env;
  if (!["sandbox", "production"].includes(QPAY_ENV) ||
      !QPAY_USERNAME || !QPAY_PASSWORD || !QPAY_INVOICE_CODE) return null;
  const base = QPAY_ENV === "sandbox" ? "https://merchant-sandbox.qpay.mn" : "https://merchant.qpay.mn";
  return { base, sandbox: QPAY_ENV === "sandbox", username: QPAY_USERNAME,
    password: QPAY_PASSWORD, code: QPAY_INVOICE_CODE, callback: QPAY_CALLBACK_URL };
}

async function post(settings, path, auth, body) {
  try {
    const response = await fetch(settings.base + "/v2/" + path, {
      method: "POST",
      headers: { Authorization: auth, "Content-Type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) throw new Error();
    return await response.json();
  } catch {
    throw new HttpError(502, "QPay request could not be confirmed.");
  }
}

async function request(settings, path, body) {
  const basic = Buffer.from(settings.username + ":" + settings.password).toString("base64");
  const { access_token: token } = await post(settings, "auth/token", "Basic " + basic);
  if (typeof token !== "string" || !token) throw new HttpError(502, "QPay authentication failed.");
  return post(settings, path, "Bearer " + token, body);
}

export async function createQpayInvoice(settings, { reference, amount, description }) {
  const result = await request(settings, "invoice", {
    invoice_code: settings.code,
    sender_invoice_no: reference,
    invoice_receiver_code: "terminal",
    invoice_description: description,
    amount,
    ...(settings.callback ? { callback_url: settings.callback } : {}),
  });
  const qr = result?.qr_image;
  if (typeof result?.invoice_id !== "string" || !result.invoice_id ||
      result.invoice_id.length > 256 || typeof qr !== "string" || qr.length > 400_000 ||
      !/^iVBORw0KGgo[A-Za-z0-9+/]*={0,2}$/.test(qr)) {
    throw new HttpError(502, "QPay returned an invalid invoice.");
  }
  return { id: result.invoice_id, qr: "data:image/png;base64," + qr };
}

export async function qpayPaid(settings, invoiceId, amount) {
  const result = await request(settings, "payment/check", {
    object_type: "INVOICE",
    object_id: invoiceId,
    offset: { page_number: 1, page_limit: 100 },
  });
  if (!Array.isArray(result?.rows)) throw new HttpError(502, "QPay returned an invalid payment status.");
  return result.rows.some(row => row.payment_status === "PAID" &&
    row.payment_currency === "MNT" && Number(row.payment_amount) === Number(amount));
}
