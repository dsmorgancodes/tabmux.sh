// Sells tabmux. Every other page is a plain file in site/.
//
// /buy       sends people to the Stripe payment link.
// /thanks    is where Stripe sends them after paying. It asks Stripe whether that checkout
//            was paid for, then shows the license key once and emails it to the buyer.
// /lost-key  emails the key again, only ever to the address on the purchase.
//
// A timer also emails buyers who closed the page before it loaded. The key is worked out from
// the checkout, so no keys are stored. The database holds only what was shown and emailed.
//
// Settings: PAYMENT_LINK_URL and PAYMENT_LINK_ID in wrangler.jsonc.
// Secrets:  STRIPE_KEY (restricted: read Checkout Sessions) and LICENSE_KEY.

const support = '<a href="mailto:support@nerdypros.com?subject=TabMux%20Support">support@nerdypros.com</a>';

export default {
  async fetch(request, env, context) {
    const url = new URL(request.url);
    if (url.pathname === "/buy") return buy(env);
    if (url.pathname === "/thanks") return thanks(request, url, env, context);
    if (url.pathname === "/lost-key") return lostKey(request, env, context);
    return env.ASSETS.fetch(request);
  },
  async scheduled(event, env) {
    // Counts from when the checkout was opened. Bank payments can take many days to clear.
    const since = Math.floor(Date.now() / 1000) - 21 * 24 * 60 * 60;
    for await (const session of purchases(env, { payment_link: env.PAYMENT_LINK_ID, status: "complete", "created[gte]": since })) await emailOnce(session, env);
  },
};

function buy(env) {
  if (!env.PAYMENT_LINK_URL) return page("Not on sale yet", "<p>tabmux isn’t for sale yet. Please check back soon.</p>", 503);
  return Response.redirect(env.PAYMENT_LINK_URL, 302);
}

async function thanks(request, url, env, context) {
  // Only opening the page may use up the one showing.
  if (request.method !== "GET") return new Response(null, { status: 405, headers: { Allow: "GET" } });
  const id = url.searchParams.get("session_id") ?? "";
  if (!/^cs_[A-Za-z0-9_]{10,200}$/.test(id)) {
    return page("Page not found", "<p>Open the link you were sent to after paying.</p>", 404);
  }
  try {
    const session = await stripe(env, `/${id}`);
    if (!session) return page("Payment not found", "<p>We couldn’t find that payment.</p>", 404);
    // Other NerdyPros products may share the Stripe account.
    if (!isOurs(session, env)) return page("Payment not found", "<p>That payment wasn’t for tabmux.</p>", 404);
    if (!isPaid(session)) {
      return page("Payment not finished", "<p>Your payment hasn’t gone through yet. Reload this page once it has.</p>", 402);
    }
    // Finishes even if the buyer closes the page.
    const sending = emailOnce(session, env);
    context.waitUntil(sending.catch(() => {}));
    const emailed = await sending;
    const key = await licenseKey(id, env.LICENSE_KEY);
    if (!await claimShowing(env, id)) {
      return page("Your key is in your email", `
<p>For your security, this page shows a key only once. We also email it to the address you paid with.</p>
<p>Can’t find it? <a href="/lost-key">Send it again</a>.</p>`);
    }
    return page("Thank you", `
<p>tabmux is yours, with every future update included.</p>
<ol>
  <li>If you haven’t installed it yet, paste this into Terminal:<pre>curl -fsSL https://tabmux.sh/install | sh</pre></li>
  <li><a href="tabmux://unlock?key=${key}">Unlock tabmux</a></li>
</ol>
<p>If the link does nothing, paste this key into tabmux:</p>
<pre>${key}</pre>
<p><strong>This page shows your key only once.</strong> ${emailed
    ? "We’ve also emailed it to the address you paid with."
    : "We couldn’t email it to you just now, so save it somewhere safe. We’ll try the email again shortly."}</p>`);
  } catch (error) {
    console.error("Checking a payment failed:", error.message);
    return page("Try again in a moment", "<p>We couldn’t check your payment just now. Your payment is safe. Reload this page in a minute.</p>", 502);
  }
}

async function lostKey(request, env, context) {
  if (request.method === "GET" || request.method === "HEAD") {
    return page("Lost your key?", `
<p>Enter the email address you paid with. We’ll send your key there.</p>
<form method="post" action="/lost-key">
  <label for="email">Email address</label>
  <input id="email" name="email" type="email" autocomplete="email" maxlength="254" required>
  <button>Email my key</button>
</form>`);
  }
  if (request.method !== "POST") return new Response(null, { status: 405, headers: { Allow: "GET, POST" } });
  const { success } = await env.LOOKUPS.limit({ key: request.headers.get("CF-Connecting-IP") ?? "" });
  if (!success) return page("Try again in a minute", "<p>That’s a lot of requests. Wait a minute, then try again.</p>", 429);
  const form = await request.formData().catch(() => new FormData());
  const email = String(form.get("email") ?? "").trim();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return page("Check that address", '<p>That doesn’t look like an email address. <a href="/lost-key">Try again</a>.</p>', 400);
  }
  // Runs after the answer, which is always the same, so nobody can find out who bought tabmux.
  context.waitUntil(emailAgain(email, env).catch((error) => console.error("Sending a lost key failed:", error.message)));
  return page("Check your email", `
<p>If that address was used to buy tabmux, its key is on the way. It can take a few minutes.</p>
<p>Nothing there? Check your spam folder, or try another address you may have paid with.</p>`);
}

// Emails every key bought with an address, at most once every 10 minutes.
async function emailAgain(typed, env) {
  const address = await hash(typed.toLowerCase());
  const now = Date.now();
  const asked = await env.DB.prepare(
    "INSERT INTO lookups (address, at) VALUES (?1, ?2) ON CONFLICT (address) DO UPDATE SET at = ?2 WHERE at < ?3",
  ).bind(address, now, now - 10 * 60 * 1000).run();
  if (asked.meta.changes !== 1) return;
  try {
    await env.DB.prepare("DELETE FROM lookups WHERE at < ?").bind(now - 24 * 60 * 60 * 1000).run();
    const ids = new Set();
    // Stripe refuses an email address together with a payment link, so purchases() checks the link.
    const searches = [...new Set([typed, typed.toLowerCase()])].map((spelling) => ({ "customer_details[email]": spelling }));
    // Stripe may tell capitals apart, so the last resort is to look through every purchase.
    searches.push({ payment_link: env.PAYMENT_LINK_ID, status: "complete" });
    for (const search of searches) {
      if (search.payment_link && ids.size) break;
      for await (const session of purchases(env, search)) {
        const buyer = session.customer_details?.email;
        if (buyer?.toLowerCase() !== typed.toLowerCase() || ids.has(session.id)) continue;
        ids.add(session.id);
        await sendKey(session, env);
      }
    }
  } catch (error) {
    await env.DB.prepare("DELETE FROM lookups WHERE address = ?").bind(address).run();
    throw error;
  }
}

// Emails a new buyer their key. True if it has been sent, now or before.
//
// emailing_at keeps two visits from both sending. It runs out after five minutes, so an email
// that was cut off is sent by the timer instead of being lost.
async function emailOnce(session, env) {
  const id = await orderId(session.id);
  const now = Date.now();
  const [, begin] = await env.DB.batch([
    env.DB.prepare("INSERT OR IGNORE INTO orders (id) VALUES (?)").bind(id),
    env.DB.prepare(
      "UPDATE orders SET emailing_at = ?1 WHERE id = ?2 AND emailed_at IS NULL AND (emailing_at IS NULL OR emailing_at < ?3)",
    ).bind(now, id, now - 5 * 60 * 1000),
  ]);
  if (begin.meta.changes !== 1) {
    return (await env.DB.prepare("SELECT emailed_at FROM orders WHERE id = ?").bind(id).first("emailed_at")) !== null;
  }
  try {
    await sendKey(session, env);
  } catch (error) {
    console.error("Emailing a key failed:", error.code ?? "", error.message);
    await env.DB.prepare("UPDATE orders SET emailing_at = NULL WHERE id = ?").bind(id).run()
      .catch((reset) => console.error("Allowing another try failed:", reset.message));
    return false;
  }
  await env.DB.prepare("UPDATE orders SET emailed_at = ? WHERE id = ?").bind(Date.now(), id).run()
    .catch((error) => console.error("Recording an email failed:", error.message));
  return true;
}

async function sendKey(session, env) {
  const to = session.customer_details?.email;
  if (!to) throw new Error("The purchase has no email address");
  const key = await licenseKey(session.id, env.LICENSE_KEY);
  const install = "curl -fsSL https://tabmux.sh/install | sh";
  const code = 'style="padding:12px 16px;border:1px solid #ccc;border-radius:8px;font:14px/1.5 Menlo,monospace;white-space:pre-wrap;overflow-wrap:anywhere"';
  await env.EMAIL.send({
    from: { email: "keys@tabmux.sh", name: "tabmux" },
    replyTo: "support@nerdypros.com",
    to,
    subject: "Your tabmux license key",
    text: `Thank you for buying tabmux. Every future update is included.

Your license key:

${key}

1. If you haven't installed tabmux yet, paste this into Terminal:
   ${install}
2. Click tabmux in the menu bar, choose "Buy or Unlock tabmux…" and paste your key.

Keep this email. The key works on all your Macs. Please don't share it.

Need help? Reply to this email.
tabmux, by NerdyPros
https://tabmux.sh`,
    html: `<div style="max-width:560px;margin:auto;padding:24px;font:16px/1.5 -apple-system,Helvetica,Arial,sans-serif">
<h1 style="font-size:24px">Your tabmux license key</h1>
<p>Thank you for buying tabmux. Every future update is included.</p>
<pre ${code}>${key}</pre>
<ol style="padding-left:20px">
<li>If you haven’t installed tabmux yet, paste this into Terminal:<pre ${code}>${install}</pre></li>
<li>Click tabmux in the menu bar, choose <strong>Buy or Unlock tabmux…</strong> and paste your key.</li>
</ol>
<p>Keep this email. The key works on all your Macs. Please don’t share it.</p>
<p>Need help? Reply to this email.</p>
<p><a href="https://tabmux.sh" style="color:#b8431f">tabmux</a>, by NerdyPros</p>
</div>`,
  });
}

// Marks a purchase as shown. True only for the first to ask.
async function claimShowing(env, sessionId) {
  const id = await orderId(sessionId);
  const [, update] = await env.DB.batch([
    env.DB.prepare("INSERT OR IGNORE INTO orders (id) VALUES (?)").bind(id),
    env.DB.prepare("UPDATE orders SET shown_at = ? WHERE id = ? AND shown_at IS NULL").bind(Date.now(), id),
  ]);
  return update.meta.changes === 1;
}

// Every paid tabmux checkout that matches a search.
async function* purchases(env, search) {
  if (!env.PAYMENT_LINK_ID) return;
  const query = new URLSearchParams({ ...search, limit: 100 });
  for (;;) {
    const list = await stripe(env, `?${query}`);
    yield* list.data.filter((session) => isOurs(session, env) && isPaid(session));
    if (!list.has_more) return;
    query.set("starting_after", list.data.at(-1).id);
  }
}

// Reads checkouts from Stripe. Null if there is no such checkout.
async function stripe(env, path) {
  const answer = await fetch(`https://api.stripe.com/v1/checkout/sessions${path}`, {
    headers: { Authorization: `Bearer ${env.STRIPE_KEY}` },
    signal: AbortSignal.timeout(10_000),
  });
  if (answer.status === 404) return null;
  if (!answer.ok) {
    const { error } = await answer.json().catch(() => ({}));
    // Stripe's reason, without any address it repeats.
    const reason = answer.status === 400 ? ` ${error?.message ?? ""}`.replace(/\S+@\S+/g, "[address]") : "";
    throw new Error(`Stripe answered ${answer.status}${reason}`);
  }
  return answer.json();
}

const isOurs = (session, env) => Boolean(env.PAYMENT_LINK_ID) && session.payment_link === env.PAYMENT_LINK_ID;

// An order that a coupon brings to $0 is complete, but Stripe may not call it "paid".
const isPaid = (session) => session.payment_status === "paid"
  || (session.status === "complete" && session.payment_status === "no_payment_required");

async function hash(text) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
  return [...digest].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

const orderId = async (sessionId) => (await hash(sessionId)).slice(0, 24);

export async function licenseKey(sessionId, privateKey) {
  const payload = new TextEncoder().encode(`tabmux:${await orderId(sessionId)}`);
  // Wraps the raw 32-byte key in the only private format WebCrypto imports.
  const header = [0x30, 0x2e, 2, 1, 0, 0x30, 5, 6, 3, 0x2b, 0x65, 0x70, 4, 0x22, 4, 0x20];
  const raw = Uint8Array.from(atob(privateKey.trim()), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", new Uint8Array([...header, ...raw]), "Ed25519", false, ["sign"]);
  const signature = new Uint8Array(await crypto.subtle.sign("Ed25519", key, payload));
  return `${urlSafe(payload)}.${urlSafe(signature)}`;
}

function urlSafe(bytes) {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function page(title, body, status = 200) {
  return new Response(`<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}: tabmux</title>
<link rel="icon" href="/favicon.svg">
<link rel="stylesheet" href="/style.css">
</head>
<body class="message">
<main><h1>${title}</h1>${body}<p>Need help? Email ${support}.</p><p><a href="/">tabmux home page</a></p></main>
</body>
</html>`, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "private, no-store",
      "Content-Security-Policy": "default-src 'none'; style-src 'self'; img-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
      // The address holds the checkout ID, so other sites must not see it.
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Robots-Tag": "noindex",
    },
  });
}
