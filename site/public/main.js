(function () {
  "use strict";

  var map = window.JT_KEYMAP;
  if (!map) return;

  var LAYOUTS = { us: map.us, bg: map.bg };
  var NAMES = { us: "U.S.", bg: "Bulgarian" };
  var OTHER = { us: "bg", bg: "us" };
  var LANG = { us: "en", bg: "bg" };

  function isLetter(ch) {
    return ch.toLowerCase() !== ch.toUpperCase();
  }

  function convert(text, from, to) {
    var src = LAYOUTS[from];
    var dst = LAYOUTS[to];
    var out = "";
    for (var i = 0; i < text.length; i++) {
      var ch = text.charAt(i);
      var at = ch === "" ? -1 : src.indexOf(ch);
      out += at < 0 ? ch : dst[at];
    }
    return out;
  }

  function keyIndex(ch, layout) {
    var at = LAYOUTS[layout].indexOf(ch);
    if (at < 0 || at >= map.keys.length * 2) return -1;
    return at >> 1;
  }

  // What a printed keycap shows: the capital if Shift gives it, else the plain character.
  function legend(layout, k) {
    var plain = LAYOUTS[layout][k * 2];
    var shifted = LAYOUTS[layout][k * 2 + 1];
    return isLetter(plain) && shifted === plain.toUpperCase() ? shifted : plain;
  }

  function escapeHtml(s) {
    return s.replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  window.JT = { convert: convert, legend: legend };

  /* Hero demo */

  var EXAMPLES = [
    { typed: "icyf", on: "us" },
    { typed: "геввд", on: "bg" },
    { typed: "xfhd", on: "us" }
  ].map(function (ex) {
    ex.fixed = convert(ex.typed, ex.on, OTHER[ex.on]);
    return ex;
  });
  window.JT.examples = EXAMPLES;

  var stage = document.querySelector("[data-demo]");
  var toggle = document.querySelector("[data-demo-toggle]");
  var reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  if (stage) {
    var word = stage.querySelector("[data-demo-text]");
    var keysEl = stage.querySelector("[data-demo-keys]");
    var layoutEl = stage.querySelector("[data-demo-layout]");
    var badge = stage.querySelector("[data-demo-badge]");
    var caption = document.querySelector("[data-demo-caption]");
    var timers = [];
    var current = 0;
    var playing = false;
    var userPaused = false;

    var later = function (fn, ms) {
      timers.push(window.setTimeout(fn, ms));
    };

    var clearTimers = function () {
      timers.forEach(window.clearTimeout);
      timers = [];
    };

    var buildKeys = function (ex) {
      keysEl.innerHTML = "";
      for (var i = 0; i < ex.typed.length; i++) {
        var k = keyIndex(ex.typed.charAt(i), ex.on);
        var cap = document.createElement("span");
        cap.className = "cap";
        cap.innerHTML =
          '<span class="cap-us">' + escapeHtml(legend("us", k)) + "</span>" +
          '<span class="cap-bg" lang="bg">' + escapeHtml(legend("bg", k)) + "</span>";
        keysEl.appendChild(cap);
      }
    };

    var setWord = function (text, lang, state) {
      word.textContent = text;
      word.setAttribute("lang", lang);
      word.setAttribute("data-typed", "");
      word.setAttribute("data-fixed", "");
      word.className = "screen-word" + (state ? " " + state : "");
    };

    var setCaption = function (ex, done) {
      var html = "With " + NAMES[ex.on] + " on, you type <kbd>" + escapeHtml(ex.typed) + "</kbd>.";
      if (done) {
        html = "You typed <kbd>" + escapeHtml(ex.typed) + "</kbd> with " + NAMES[ex.on] +
          ' on. You meant <span lang="' + LANG[OTHER[ex.on]] + '">' + escapeHtml(ex.fixed) + "</span>.";
      }
      caption.innerHTML = html;
    };

    var showFinal = function (ex) {
      buildKeys(ex);
      keysEl.className = "demo-keys show-" + OTHER[ex.on];
      layoutEl.textContent = NAMES[ex.on];
      setWord(ex.fixed, LANG[OTHER[ex.on]], "");
      word.setAttribute("data-typed", ex.typed);
      word.setAttribute("data-fixed", ex.fixed);
      word.setAttribute("data-on", ex.on);
      badge.classList.add("is-on");
      setCaption(ex, true);
    };

    var play = function (n) {
      var ex = EXAMPLES[n];
      current = n;
      buildKeys(ex);
      var caps = keysEl.children;
      keysEl.className = "demo-keys show-" + ex.on;
      layoutEl.textContent = NAMES[ex.on];
      badge.classList.remove("is-on");
      setWord("", LANG[ex.on], "");
      setCaption(ex, false);

      var t = 500;
      Array.prototype.forEach.call(caps, function (cap, i) {
        later(function () {
          cap.classList.add("is-down");
          setWord(ex.typed.slice(0, i + 1), LANG[ex.on], i >= 1 ? "is-wrong" : "");
        }, t);
        later(function () {
          cap.classList.remove("is-down");
        }, t + 150);
        t += 300;
      });

      later(function () {
        showFinal(ex);
        word.classList.add("is-fixed");
      }, t + 500);

      later(function () {
        play((n + 1) % EXAMPLES.length);
      }, t + 3400);
    };

    var start = function () {
      if (playing) return;
      playing = true;
      stage.classList.remove("is-paused");
      play((current + 1) % EXAMPLES.length);
      toggle.textContent = "Pause animation";
    };

    var stop = function () {
      playing = false;
      stage.classList.add("is-paused");
      clearTimers();
      showFinal(EXAMPLES[current]);
      toggle.textContent = "Play animation";
    };

    var sync = function () {
      if (reduceMotion.matches) {
        toggle.hidden = true;
        stop();
        current = 0;
        showFinal(EXAMPLES[0]);
      } else {
        toggle.hidden = false;
        if (!userPaused) {
          current = EXAMPLES.length - 1;
          start();
        }
      }
    };

    toggle.addEventListener("click", function () {
      if (playing) {
        userPaused = true;
        stop();
      } else {
        userPaused = false;
        start();
      }
    });

    if (reduceMotion.addEventListener) {
      reduceMotion.addEventListener("change", sync);
    }
    sync();
  }

  /* Keyboard and the try-it box */

  var tryBox = document.querySelector("[data-try]");
  if (tryBox) {
    var input = tryBox.querySelector("input");
    var output = tryBox.querySelector("[data-try-output]");
    var label = tryBox.querySelector("[data-try-label]");
    var lastLength = input.value.length;

    var press = function (ch, layout) {
      var k = keyIndex(ch, layout);
      if (k < 0) return;
      var key = document.querySelector('.kb-key[data-key="' + CSS.escape(map.keys[k]) + '"]');
      if (!key) return;
      key.classList.add("is-down");
      window.setTimeout(function () {
        key.classList.remove("is-down");
      }, 180);
    };

    var update = function () {
      var text = input.value;
      var cyrillic = /[\u0400-\u04FF]/.test(text);
      var latin = /[A-Za-z]/.test(text);
      var from = cyrillic && !latin ? "bg" : "us";
      var to = OTHER[from];
      label.textContent = "Same keys on " + (to === "bg" ? "Bulgarian BDS" : "U.S.") + ":";
      output.textContent = convert(text, from, to);
      output.setAttribute("lang", LANG[to]);
      output.classList.toggle("is-latin", to === "us");
      if (text.length > lastLength) press(text.charAt(text.length - 1), from);
      lastLength = text.length;
    };

    input.addEventListener("input", update);
    tryBox.hidden = false;
    update();
  }
})();
