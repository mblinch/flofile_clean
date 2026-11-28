/**
 * Paddle.js checkout for FloFile Captions.
 *
 * Fill CLIENT_TOKEN + PRICE_* from the Paddle dashboard (sandbox first).
 * App Subscribe buttons open /pricing?uid=FIREBASE_UID&interval=month|year.
 */
(function () {
  var CLIENT_TOKEN = ""; // e.g. test_…
  var PRICE_MONTHLY = ""; // pri_…
  var PRICE_YEARLY = ""; // pri_…
  var SANDBOX = true;

  var params = new URLSearchParams(window.location.search);
  var uid = params.get("uid") || "";
  var email = params.get("email") || "";
  var interval = (params.get("interval") || "month").toLowerCase();
  var priceId = interval === "year" ? PRICE_YEARLY : PRICE_MONTHLY;

  function ready(fn) {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", fn);
    } else {
      fn();
    }
  }

  function openCheckout() {
    if (!CLIENT_TOKEN || !priceId || typeof window.Paddle === "undefined") {
      window.location.href = "/contact.html";
      return;
    }
    if (SANDBOX) {
      window.Paddle.Environment.set("sandbox");
    }
    window.Paddle.Initialize({ token: CLIENT_TOKEN });
    window.Paddle.Checkout.open({
      items: [{ priceId: priceId, quantity: 1 }],
      customer: email ? { email: email } : undefined,
      customData: uid ? { firebase_uid: uid } : undefined,
    });
  }

  ready(function () {
    document.querySelectorAll("[data-paddle-checkout]").forEach(function (el) {
      el.addEventListener("click", function (e) {
        e.preventDefault();
        var forceInterval = el.getAttribute("data-interval");
        if (forceInterval) {
          interval = forceInterval;
          priceId = interval === "year" ? PRICE_YEARLY : PRICE_MONTHLY;
        }
        openCheckout();
      });
    });

    // Deep link from the app: /pricing?uid=…&interval=month
    if (uid && CLIENT_TOKEN && priceId) {
      // Load Paddle then open once.
      var s = document.createElement("script");
      s.src = "https://cdn.paddle.com/paddle/v2/paddle.js";
      s.async = true;
      s.onload = function () {
        openCheckout();
      };
      document.head.appendChild(s);
    }
  });
})();
