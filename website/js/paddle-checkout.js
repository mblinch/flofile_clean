/**
 * Paddle.js checkout + local-currency prices for FloFile Captions.
 *
 * Fill CLIENT_TOKEN + PRICE_* from the Paddle dashboard (sandbox first).
 * App Subscribe buttons open /pricing?uid=FIREBASE_UID&interval=month|year.
 *
 * Prices on the page: until Paddle is configured the page shows the US dollar
 * prices written in the HTML. Once it is, Paddle tells us the price for the
 * visitor's country (the same amount checkout will charge) and we show that.
 * Round local prices are set in Paddle as per-currency price overrides.
 */
(function () {
  var CLIENT_TOKEN = ""; // e.g. test_… (sandbox) or live_…
  var PRICE_MONTHLY = ""; // pri_…
  var PRICE_YEARLY = ""; // pri_…
  var SANDBOX = true;

  var params = new URLSearchParams(window.location.search);
  var uid = params.get("uid") || "";
  var email = params.get("email") || "";
  var interval = (params.get("interval") || "month").toLowerCase();
  var initialized = false;

  function configured() {
    return !!(CLIENT_TOKEN && PRICE_MONTHLY && PRICE_YEARLY);
  }

  function ready(fn) {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", fn);
    } else {
      fn();
    }
  }

  function init() {
    if (initialized) return true;
    if (!configured() || typeof window.Paddle === "undefined") return false;
    if (SANDBOX) window.Paddle.Environment.set("sandbox");
    window.Paddle.Initialize({ token: CLIENT_TOKEN });
    initialized = true;
    return true;
  }

  function openCheckout() {
    if (!init()) {
      window.location.href = "/contact.html";
      return;
    }
    var priceId = interval === "year" ? PRICE_YEARLY : PRICE_MONTHLY;
    window.Paddle.Checkout.open({
      items: [{ priceId: priceId, quantity: 1 }],
      customer: email ? { email: email } : undefined,
      customData: uid ? { firebase_uid: uid } : undefined,
    });
  }

  /** Replace the US$ prices with the visitor's local price from Paddle. */
  function showLocalPrices() {
    if (!init()) return;
    window.Paddle.PricePreview({
      items: [
        { priceId: PRICE_MONTHLY, quantity: 1 },
        { priceId: PRICE_YEARLY, quantity: 1 },
      ],
    })
      .then(function (result) {
        var lines = (result && result.data && result.data.details.lineItems) || [];
        lines.forEach(function (line) {
          var key = line.price.id === PRICE_YEARLY ? "year" : "month";
          var text = line.formattedTotals && line.formattedTotals.subtotal;
          if (!text) return;
          document.querySelectorAll('[data-price="' + key + '"]').forEach(function (el) {
            el.textContent = text;
          });
        });
        var note = document.querySelector("[data-price-note]");
        if (note && result.data.currencyCode) {
          note.textContent =
            "Prices in " + result.data.currencyCode + ". Tax may be added at checkout.";
        }
      })
      .catch(function () {
        /* Keep the US$ prices already on the page. */
      });
  }

  ready(function () {
    document.querySelectorAll("[data-paddle-checkout]").forEach(function (el) {
      el.addEventListener("click", function (e) {
        e.preventDefault();
        interval = el.getAttribute("data-interval") || interval;
        openCheckout();
      });
    });

    showLocalPrices();

    // Deep link from the app: /pricing?uid=…&interval=month opens checkout.
    if (uid && configured()) openCheckout();
  });
})();
