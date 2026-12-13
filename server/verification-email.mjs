import { HttpError } from "./catalog.mjs";

export const codeLifetimeMinutes = 10;

export function emailConfig(english) {
  const { BREVO_API_KEY, BREVO_SENDER_EMAIL, BREVO_SENDER_NAME } = process.env;
  const key = BREVO_API_KEY?.trim();
  const email = BREVO_SENDER_EMAIL?.trim();
  const name = BREVO_SENDER_NAME?.trim() || "Void Cinema";
  if (!key || !email) {
    throw new HttpError(503, english ? "Verification email is unavailable. Try again later."
      : "Баталгаажуулах имэйл түр боломжгүй байна. Дараа дахин оролдоно уу.");
  }
  return { key, sender: { email, name } };
}

function emailContent(code, english, reset, purpose) {
  const changed = purpose === "email-changed";
  const title = changed ? (english ? "Your account email changed" : "Бүртгэлийн имэйл солигдлоо")
    : purpose === "email-change" ? (english ? "Confirm your new email" : "Шинэ имэйлээ баталгаажуулна уу")
    : reset ? (english ? "Reset your password" : "Нууц үг сэргээх")
    : (english ? "Verify your email" : "Имэйл хаягаа баталгаажуулна уу");
  const prompt = changed ? (english ? "The email address for your Void Cinema account was changed. If this was not you, contact support."
    : "Void Cinema бүртгэлийн имэйл солигдлоо. Та солиогүй бол тусламжийн багтай холбогдоно уу.")
    : purpose === "email-change" ? (english ? "Enter this code in Void Cinema to confirm your new email."
      : "Шинэ имэйлээ баталгаажуулахын тулд энэ кодыг Void Cinema-д оруулна уу.")
    : reset ? (english ? "Paste this code into the password reset form in Void Cinema."
    : "Энэ кодыг Void Cinema-ийн нууц үг сэргээх хэсэгт оруулна уу.")
    : (english ? "Enter this code in Void Cinema to verify your email."
      : "Имэйл хаягаа баталгаажуулахын тулд энэ кодыг Void Cinema-д оруулна уу.");
  const expiry = english ? `This code expires ${codeLifetimeMinutes} minutes after it is requested.`
    : `Код хүссэнээс хойш ${codeLifetimeMinutes} минут хүчинтэй.`;
  const security = english ? "Do not share this code. If you did not request it, ignore this email."
    : "Кодоо бусдад бүү дамжуулаарай. Хэрэв та код хүсээгүй бол энэ имэйлийг үл тооно уу.";
  const origin = process.env.VOID_PUBLIC_ORIGIN;
  const logoUrl = origin && URL.parse(origin);
  const logo = logoUrl?.protocol === "https:" && !logoUrl.username && !logoUrl.password
    ? `<img src="${logoUrl.origin.replaceAll("&", "&amp;").replaceAll('"', "&quot;")}/flutter/icons/Icon-192.png" width="44" height="44" alt="" style="display:block;border-radius:10px;margin:0 auto 12px;">`
    : "";
  return {
    subject: purpose ? `Void Cinema — ${title}` : reset ? "Void Cinema — Reset your password" : "Void Cinema — Verify your email",
    textContent: changed ? `Void Cinema\n\n${title}\n${prompt}`
      : `Void Cinema\n\n${title}\n${prompt}\n\n${code}\n\n${expiry}\n${security}`,
    htmlContent: `<!doctype html>
<html lang="${english ? "en" : "mn"}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title></head>
<body style="margin:0;background:#09090F;color:#FFFFFF;font:16px Arial,sans-serif;">
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" bgcolor="#09090F">
<tr><td align="center" style="padding:32px 16px;">
<table role="presentation" width="100%" cellspacing="0" cellpadding="0" bgcolor="#15151F"
 style="max-width:520px;border-top:4px solid #8B5CF6;border-radius:12px;">
<tr><td align="center" style="padding:28px 18px;color:#FFFFFF;">
${logo}<strong style="font-size:19px;">Void <span style="color:#C4B5FD;">Cinema</span></strong>
<h1 style="font-size:24px;margin:24px 0 10px;">${title}</h1>
<p style="line-height:1.55;margin:0;">${prompt}</p>
${changed ? "" : `<p style="margin:22px 0 14px;padding:16px 8px;background:#09090F;border:1px solid #8B5CF6;
 border-radius:8px;font:bold 32px Consolas,monospace;letter-spacing:0.15em;color:#FFFFFF;">${code}</p>
<p style="line-height:1.5;margin:0;">${expiry}</p>
<p style="border-top:1px solid #40344F;padding-top:16px;margin:22px 0 0;
 color:#D0C9DF;font-size:14px;line-height:1.5;">${security}</p>`}
</td></tr></table></td></tr></table></body></html>`,
  };
}

export async function sendVerificationEmail({ key, sender }, recipient, code, english, { reset = false, purpose } = {}) {
  let response;
  try {
    response = await fetch("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: { "api-key": key, "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({ sender, to: [{ email: recipient }], ...emailContent(code, english, reset, purpose) }),
      signal: AbortSignal.timeout(8_000),
      redirect: "error",
      cache: "no-store",
    });
  } catch (error) {
    console.warn("Brevo verification request failed:", error?.name === "TimeoutError" ? "timeout" : "network");
  }
  if (response?.ok) {
    await response.body?.cancel().catch(() => {});
    return;
  }
  if (response) {
    // Never log provider bodies: they can include email addresses or account details.
    console.warn("Brevo rejected verification email:", response.status);
    await response.body?.cancel().catch(() => {});
    if (response.status === 429) {
      throw new HttpError(429, english ? "Email service is busy. Wait before requesting another code."
        : "Имэйл үйлчилгээ ачаалалтай байна. Түр хүлээгээд дахин код хүсээрэй.");
    }
    if ([401, 403].includes(response.status)) {
      throw new HttpError(502, english ? "Verification email is unavailable right now. Try again later."
        : "Имэйл баталгаажуулалт түр боломжгүй байна. Дараа дахин оролдоно уу.");
    }
    if ([400, 422].includes(response.status)) {
      throw new HttpError(502, english ? "We couldn't send your code. Check your email address or contact support if it keeps failing."
        : "Код илгээгдсэнгүй. Имэйл хаягаа шалгаад, алдаа үргэлжилбэл тусламжийн багтай холбогдоно уу.");
    }
  }
  throw new HttpError(502, english ? "We couldn't send your code. Try again shortly."
    : "Код илгээгдсэнгүй. Түр хүлээгээд дахин оролдоно уу.");
}
