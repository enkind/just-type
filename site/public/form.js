(function () {
  "use strict";

  var ENDPOINT = "/api/request";
  var NEW_ISSUE = "https://github.com/enkind/just-type/issues/new";
  var TIMEOUT_MS = 20000;
  var EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;   // same rule as api/request.js
  // GitHub rejects request lines over 8 KB, and signed-out visitors go through a login redirect
  // that encodes the whole URL a second time, so the limit applies to the twice-encoded length.
  var MAX_URL = 7500;

  var form = document.querySelector("[data-request-form]");
  if (!form) return;

  var nojs = document.querySelector("[data-form-nojs]");
  var submit = form.querySelector("[data-submit]");
  var statusBox = form.querySelector("[data-form-status]");
  var errorBox = form.querySelector("[data-form-error]");
  var done = document.querySelector("[data-form-done]");
  var count = form.querySelector("[data-count]");
  var f = {
    language: form.elements.language,
    layout: form.elements.layout,
    other: form.elements.other_layout,
    message: form.elements.message,
    email: form.elements.email,
    botcheck: form.elements.botcheck
  };
  var submitLabel = "Send request";
  var sending = false;
  var lastGithubOpen = 0;

  function escapeHtml(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  // Never includes the email address: everything here may end up in a public GitHub issue.
  function publicValues() {
    return {
      language: f.language.value.trim(),
      layout: f.layout.value.trim(),
      other: f.other.value.trim(),
      message: f.message.value.trim()
    };
  }

  function buildIssueUrl(v, message, cut) {
    var body = ["### Language", v.language, ""];
    if (v.layout) body.push("### Keyboard layout", v.layout, "");
    if (v.other) body.push("### Switches from", v.other, "");
    if (message) body.push("### Anything else", message + (cut ? "…" : ""), "");
    if (cut) body.push("(The message was too long for a link, so its end is missing.)", "");
    body.push("---", "Sent from the request form on the JustType website.");
    return NEW_ISSUE +
      "?title=" + encodeURIComponent("Language request: " + v.language) +
      "&body=" + encodeURIComponent(body.join("\n"));
  }

  // Shortens the message only when the link would be too long for GitHub.
  function issueLink(v) {
    var fits = function (url) { return encodeURIComponent(url).length <= MAX_URL; };
    var url = buildIssueUrl(v, v.message, false);
    if (fits(url)) return { url: url, cut: false };
    var chars = Array.from(v.message);   // whole characters, so emoji are never split
    var lo = 0;
    var hi = chars.length;
    while (lo < hi) {
      var mid = Math.ceil((lo + hi) / 2);
      if (fits(buildIssueUrl(v, chars.slice(0, mid).join(""), true))) lo = mid;
      else hi = mid - 1;
    }
    return { url: buildIssueUrl(v, chars.slice(0, lo).join(""), true), cut: true };
  }

  function setFieldError(input, message) {
    var box = document.getElementById(input.id + "-error");
    if (message) {
      input.setAttribute("aria-invalid", "true");
    } else {
      input.removeAttribute("aria-invalid");
    }
    if (box) box.textContent = message || "";
  }

  function clearMessages() {
    statusBox.innerHTML = "";
    errorBox.innerHTML = "";
  }

  function emailOk() {
    var email = f.email.value.trim();
    return !email || (f.email.checkValidity() && EMAIL.test(email));
  }

  function validate() {
    var firstBad = null;
    setFieldError(f.language, "");
    setFieldError(f.email, "");

    if (!f.language.value.trim()) {
      setFieldError(f.language, "Please enter a language.");
      firstBad = f.language;
    }
    if (!emailOk()) {
      setFieldError(f.email, "That email address doesn't look right. Fix it, or leave it empty.");
      firstBad = firstBad || f.email;
    }
    if (firstBad) firstBad.focus();
    return !firstBad;
  }

  function openGithub(v) {
    var now = Date.now();
    if (now - lastGithubOpen < 2000) return;
    lastGithubOpen = now;

    var link = issueLink(v);
    var url = link.url;
    window.open(url, "_blank", "noopener");
    errorBox.innerHTML = "";
    statusBox.innerHTML =
      "<p>GitHub should now be open in a new tab with your request filled in. Check it and submit it there to finish.</p>" +
      (link.cut ? "<p>Your message was too long for a link, so its end was cut. The full text is still in the form above if you want to copy the rest.</p>" : "") +
      '<p>No new tab? <a href="' + escapeHtml(url) + '" target="_blank" rel="noopener">Open the prefilled issue</a>.</p>';
  }

  function setSending(on) {
    sending = on;
    submit.disabled = on;
    submit.textContent = on ? "Sending…" : submitLabel;
    if (on) {
      form.setAttribute("aria-busy", "true");
    } else {
      form.removeAttribute("aria-busy");
    }
  }

  function succeed(v, gaveEmail) {
    form.hidden = true;
    done.innerHTML =
      '<span class="cap done-cap" aria-hidden="true"><span class="cap-us">X</span><span class="cap-bg">Й</span></span>' +
      '<h4 tabindex="-1">Thanks! Your vote for ' + escapeHtml(v.language) + " is in.</h4>" +
      "<p>A request is a vote, not a promise" +
      (gaveEmail ? ". If it happens, you'll hear about it at the email you left." : ", but it really helps me choose.") +
      "</p>" +
      '<p><button type="button" class="link-button" data-again>Request another language</button></p>';
    done.querySelector("h4").focus();
  }

  function fail() {
    statusBox.innerHTML = "";
    errorBox.innerHTML =
      '<p class="error-title">Sorry, that didn\'t go through.</p>' +
      "<p>Everything you typed is still here. Try again in a moment, or post it as a GitHub issue instead. " +
      "Issues are public and need a GitHub account. Your email won't be included.</p>" +
      '<p><button type="button" class="link-button" data-fallback>Open a GitHub issue instead</button></p>';
  }

  function send(v) {
    var email = f.email.value.trim();
    var payload = {
      language: v.language
    };
    if (f.botcheck.checked) payload.botcheck = true;
    if (v.layout) payload.layout = v.layout;
    if (v.other) payload.switchesFrom = v.other;
    if (v.message) payload.message = v.message;
    if (email) payload.email = email;

    setSending(true);
    statusBox.innerHTML = "<p>Sending your request…</p>";

    var controller = typeof AbortController === "function" ? new AbortController() : null;
    var timer = controller ? window.setTimeout(function () { controller.abort(); }, TIMEOUT_MS) : 0;

    fetch(ENDPOINT, {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify(payload),
      signal: controller ? controller.signal : undefined
    })
      .then(function (res) {
        return res.json().catch(function () { return null; }).then(function (data) {
          return res.ok && data !== null && data.success === true;
        });
      })
      .catch(function () {
        return false;
      })
      .then(function (ok) {
        window.clearTimeout(timer);
        setSending(false);
        if (ok) {
          statusBox.innerHTML = "";
          succeed(v, Boolean(email));
        } else {
          fail();
          submit.focus();
        }
      });
  }

  form.addEventListener("submit", function (event) {
    event.preventDefault();
    if (sending) return;
    if (!validate()) {
      clearMessages();
      return;
    }
    var v = publicValues();
    clearMessages();
    send(v);
  });

  form.addEventListener("click", function (event) {
    if (event.target.closest("[data-fallback]")) {
      if (!f.language.value.trim()) {
        setFieldError(f.language, "Please enter a language.");
        f.language.focus();
        return;
      }
      lastGithubOpen = 0;
      openGithub(publicValues());
      statusBox.focus();   // the button that had focus is gone
    }
  });

  done.addEventListener("click", function (event) {
    if (!event.target.closest("[data-again]")) return;
    form.reset();
    updateCount();
    clearMessages();
    done.innerHTML = "";
    form.hidden = false;
    f.language.focus();
  });

  f.language.addEventListener("input", function () {
    if (f.language.value.trim()) setFieldError(f.language, "");
  });

  f.email.addEventListener("input", function () {
    if (emailOk()) setFieldError(f.email, "");
  });

  function updateCount() {
    var n = f.message.value.length;
    count.textContent = n ? n.toLocaleString("en-US") + " of 1,000 characters" : "Up to 1,000 characters.";
  }
  f.message.addEventListener("input", updateCount);

  submit.textContent = submitLabel;
  nojs.hidden = true;
  form.hidden = false;
})();
