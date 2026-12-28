// Sells tabmux. Every other page is a plain file in site/.
//
// /buy     sends people to the Stripe payment link.
// /thanks  is where Stripe sends them after paying. It asks Stripe whether that checkout was
//          paid for, then shows a license key. The key is worked out from the checkout, so
//          the same page always shows the same key and there is no customer database.
//
// Settings: PAYMENT_LINK_URL and PAYMENT_LINK_ID in wrangler.jsonc.
// Secrets:  STRIPE_KEY (restricted: read Checkout Sessions) and LICENSE_KEY.

const support = '<a href="mailto:support@nerdypros.com?subject=TabMux%20Support">support@nerdypros.com</a>';

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/buy") return buy(env);
    if (url.pathname === "/thanks") return thanks(url, env);
    return env.ASSETS.fetch(request);
  },
};

function buy(env) {
  if (!env.PAYMENT_LINK_URL) return page("Not on sale yet", "<p>tabmux isn’t for sale yet. Please check back soon.</p>", 503);
  return Response.redirect(env.PAYMENT_LINK_URL, 302);
}

async function thanks(url, env) {
  const id = url.searchParams.get("session_id") ?? "";
  if (!/^cs_[A-Za-z0-9_]{10,200}$/.test(id)) {
    return page("Page not found", "<p>Open the link you were sent to after paying.</p>", 404);
  }
  let session;
  try {
    const answer = await fetch(`https://api.stripe.com/v1/checkout/sessions/${id}`, {
      headers: { Authorization: `Bearer ${env.STRIPE_KEY}` },
      signal: AbortSignal.timeout(10_000),
    });
    if (answer.status === 404) return page("Payment not found", "<p>We couldn’t find that payment.</p>", 404);
    if (!answer.ok) throw new Error(`Stripe answered ${answer.status}`);
    session = await answer.json();
  } catch (error) {
    console.error("Checking a payment failed:", error.message);
    return page("Try again in a moment", "<p>We couldn’t check your payment just now. Your payment is safe. Reload this page in a minute.</p>", 502);
  }
  // Other NerdyPros products may share the Stripe account.
  if (!env.PAYMENT_LINK_ID || session.payment_link !== env.PAYMENT_LINK_ID) {
    return page("Payment not found", "<p>That payment wasn’t for tabmux.</p>", 404);
  }
  // An order that a coupon brings to $0 is complete, but Stripe may not call it "paid".
  const free = session.status === "complete" && session.payment_status === "no_payment_required";
  if (session.payment_status !== "paid" && !free) {
    return page("Payment not finished", "<p>Your payment hasn’t gone through yet. Reload this page once it has.</p>", 402);
  }
  const key = await licenseKey(id, env.LICENSE_KEY);
  return page("Thank you", `
<p>tabmux is yours, with every future update included.</p>
<ol>
  <li>If you haven’t installed it yet, paste this into Terminal:<pre>curl -fsSL https://tabmux.sh/install | sh</pre></li>
  <li><a href="tabmux://unlock?key=${key}">Unlock tabmux</a></li>
</ol>
<p>If the link does nothing, paste this key into tabmux:</p>
<pre>${key}</pre>
<p>Bookmark this page. It always shows your key.</p>`);
}

export async function licenseKey(sessionId, privateKey) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(sessionId)));
  const id = [...digest.slice(0, 12)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  const payload = new TextEncoder().encode(`tabmux:${id}`);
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
      "Content-Security-Policy": "default-src 'none'; style-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      // The address holds the checkout ID, so other sites must not see it.
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Robots-Tag": "noindex",
    },
  });
}
