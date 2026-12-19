(function () {
  "use strict";

  // Мобильное меню
  var toggle = document.querySelector("[data-nav-toggle]");
  var nav = document.getElementById("site-nav");
  if (toggle && nav) {
    var setOpen = function (open) {
      nav.classList.toggle("open", open);
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    };
    toggle.addEventListener("click", function () {
      setOpen(!nav.classList.contains("open"));
    });
    nav.addEventListener("click", function (e) {
      if (e.target && e.target.tagName === "A") setOpen(false);
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") setOpen(false);
    });
  }

  // Кнопка «Скопировать» у блоков кода
  var blocks = document.querySelectorAll("pre");
  Array.prototype.forEach.call(blocks, function (pre) {
    var code = pre.querySelector("code") || pre;
    var text = code.innerText || code.textContent || "";
    if (!text.trim()) return;

    var btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy-btn";
    btn.textContent = "Скопировать";
    btn.setAttribute("aria-label", "Скопировать код");

    var host = pre.parentElement;
    if (host && host.classList.contains("codeblock") && host.querySelector(".code-head")) {
      host.querySelector(".code-head").appendChild(btn);
    } else {
      pre.style.position = "relative";
      btn.style.position = "absolute";
      btn.style.top = "10px";
      btn.style.right = "10px";
      pre.appendChild(btn);
    }

    var resetTimer = null;
    btn.addEventListener("click", function () {
      var done = function () {
        btn.textContent = "Скопировано";
        btn.classList.add("done");
        if (resetTimer) clearTimeout(resetTimer);
        resetTimer = setTimeout(function () {
          btn.textContent = "Скопировать";
          btn.classList.remove("done");
        }, 1800);
      };

      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done, function () {
          fallbackCopy(text, done);
        });
      } else {
        fallbackCopy(text, done);
      }
    });
  });

  function fallbackCopy(text, done) {
    try {
      var ta = document.createElement("textarea");
      ta.value = text;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.left = "-9999px";
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      document.body.removeChild(ta);
      done();
    } catch (err) {
      // Ничего не делаем: пользователь выделит текст сам.
    }
  }
})();
