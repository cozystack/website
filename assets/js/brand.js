// Brand guide (/brand/): a click on a colour swatch copies its HEX value.
// The label inside the chip ([data-copy-label]) says "Copied" for a moment and
// a polite live region ([data-copy-status]) announces it to screen readers.
(function () {
  async function copyText(value) {
    try {
      await navigator.clipboard.writeText(value);
      return true;
    } catch (e) {
      // Clipboard API missing or refused (embedded views, older browsers):
      // fall back to a selected off-screen field.
      const field = document.createElement("textarea");
      field.value = value;
      field.setAttribute("readonly", "");
      field.style.cssText = "position:fixed;top:0;left:-9999px;opacity:0";
      document.body.append(field);
      field.select();
      let ok = false;
      try { ok = document.execCommand("copy"); } catch (err) { ok = false; }
      field.remove();
      return ok;
    }
  }

  document.querySelectorAll("[data-copy]").forEach(function (btn) {
    const label = btn.querySelector("[data-copy-label]");
    const idle = label ? label.textContent : "";
    const scope = btn.closest("[data-copied]");
    const done = scope ? scope.dataset.copied : "Copied";
    const status = scope ? scope.querySelector("[data-copy-status]") : null;
    let timer;
    btn.addEventListener("click", async function () {
      const value = btn.dataset.copy;
      if (!(await copyText(value))) return;
      btn.setAttribute("data-copied", "");
      if (label) label.textContent = done;
      if (status) status.textContent = done + ": " + value;
      clearTimeout(timer);
      timer = setTimeout(function () {
        btn.removeAttribute("data-copied");
        if (label) label.textContent = idle;
      }, 1600);
    });
  });
})();
