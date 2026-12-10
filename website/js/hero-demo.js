/**
 * Home page demo: a player tile is picked, then an action, and the caption
 * types itself out. Loops through a few examples.
 *
 * Without JavaScript, or when the visitor prefers reduced motion, the
 * finished caption already in the HTML stays as it is.
 */
(function () {
  var root = document.querySelector("[data-hero-demo]");
  if (!root) return;
  if (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;

  var tiles = Array.prototype.slice.call(root.querySelectorAll("[data-home] .tile"));
  var rows = Array.prototype.slice.call(root.querySelectorAll(".preview-row"));
  var caption = root.querySelector(".preview-caption");
  var fixed = root.querySelector(".cap-static");
  var foot = root.querySelector(".preview-foot");
  if (!caption || !fixed || !foot) return;

  var EXAMPLES = [
    { num: "34", name: "Alex Carter", verb: "scores a goal" },
    { num: "88", name: "Sam Reyes", verb: "celebrates" },
    { num: "23", name: "Jordan Lee", verb: "makes a save" },
  ];
  var DATELINE = "CHICAGO, ILLINOIS – MARCH 14: ";
  var TAIL = " of the game against the visiting team at the arena. (Photo by You)";
  var TYPE_MS = 16;

  var live = document.createElement("span");
  live.className = "cap-live";
  live.setAttribute("aria-hidden", "true");
  caption.appendChild(live);
  root.classList.add("is-animated");

  function segments(ex) {
    return {
      player: [["mark", ex.name + " #" + ex.num], ["", " of the home team"]],
      action: [["verb", " " + ex.verb], ["", " during the first period"], ["dim", TAIL]],
    };
  }

  /** The finished caption, kept invisible to hold the box at full height. */
  function setFixed(ex) {
    fixed.textContent = "";
    add(fixed, "dim", DATELINE);
    var s = segments(ex);
    s.player.concat(s.action).forEach(function (seg) { add(fixed, seg[0], seg[1]); });
  }

  function add(parent, cls, text) {
    var el = document.createElement(cls === "mark" ? "mark" : "span");
    if (cls && cls !== "mark") el.className = cls;
    el.textContent = text;
    parent.appendChild(el);
    return el;
  }

  function wait(ms) {
    return new Promise(function (resolve) { setTimeout(resolve, ms); });
  }

  function type(segs) {
    var chain = Promise.resolve();
    segs.forEach(function (seg) {
      chain = chain.then(function () {
        var el = add(live, seg[0], "");
        // Dim boilerplate lands faster than the part the eye should follow.
        var step = seg[0] === "dim" ? 3 : 1;
        return new Promise(function (resolve) {
          var i = 0;
          (function tick() {
            i = Math.min(seg[1].length, i + step);
            el.textContent = seg[1].slice(0, i);
            if (i < seg[1].length) setTimeout(tick, TYPE_MS);
            else resolve();
          })();
        });
      });
    });
    return chain;
  }

  function pick(list, match) {
    list.forEach(function (el) {
      var on = el.textContent.trim() === match;
      el.classList.toggle("is-active", on);
      if (on) {
        el.classList.remove("is-tapped");
        void el.offsetWidth; // restart the tap animation
        el.classList.add("is-tapped");
      }
    });
  }

  function play(index) {
    var ex = EXAMPLES[index % EXAMPLES.length];
    var s = segments(ex);

    setFixed(ex);
    live.textContent = "";
    add(live, "dim", DATELINE);
    pick(tiles, null);
    pick(rows, null);
    foot.classList.remove("is-shown");
    live.classList.add("is-typing");

    wait(700)
      .then(function () { pick(tiles, ex.num); return wait(250); })
      .then(function () { return type(s.player); })
      .then(function () { return wait(550); })
      .then(function () { pick(rows, ex.verb); return wait(250); })
      .then(function () { return type(s.action); })
      .then(function () {
        live.classList.remove("is-typing");
        foot.classList.add("is-shown");
        return wait(3200);
      })
      .then(function () { play(index + 1); });
  }

  play(0);
})();
