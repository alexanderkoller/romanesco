// Aisle-order demo: drag a category by its handle (or use the arrow buttons) and
// the list reorders live. Purely illustrative; nothing is stored or sent.
(function () {
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }

  function init() {
  var root = document.querySelector("[data-aisles]");
  if (!root) return;
  var list = root.querySelector(".aisle-list");
  var reduce = window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches;

  function blocks() { return Array.prototype.slice.call(list.children); }

  // FLIP: remember positions, apply the DOM change, then animate from old to new.
  function flip(change) {
    var before = blocks().map(function (b) { return [b, b.getBoundingClientRect().top]; });
    change();
    if (reduce) return;
    before.forEach(function (pair) {
      var b = pair[0];
      var dy = pair[1] - b.getBoundingClientRect().top;
      if (!dy) return;
      b.style.transition = "none";
      b.style.transform = "translateY(" + dy + "px)";
      b.getBoundingClientRect();
      b.style.transition = "transform 220ms ease";
      b.style.transform = "";
    });
  }

  function refreshButtons() {
    var all = blocks();
    all.forEach(function (b, i) {
      var up = b.querySelector('[data-move="-1"]');
      var down = b.querySelector('[data-move="1"]');
      if (up) up.disabled = i === 0;
      if (down) down.disabled = i === all.length - 1;
    });
  }

  function step(block, dir) {
    var sib = dir < 0 ? block.previousElementSibling : block.nextElementSibling;
    if (!sib) return;
    flip(function () {
      if (dir < 0) list.insertBefore(block, sib);
      else list.insertBefore(sib, block);
    });
    refreshButtons();
  }

  root.addEventListener("click", function (e) {
    var btn = e.target.closest("[data-move]");
    if (!btn || btn.disabled) return;
    step(btn.closest(".aisle-block"), parseInt(btn.getAttribute("data-move"), 10));
    var again = btn.closest(".aisle-block").querySelector('[data-move="' + btn.getAttribute("data-move") + '"]');
    if (again && !again.disabled) again.focus();
  });

  var dragging = null;

  root.addEventListener("pointerdown", function (e) {
    var grip = e.target.closest(".grip");
    if (!grip) return;
    dragging = grip.closest(".aisle-block");
    dragging.classList.add("dragging");
    if (grip.setPointerCapture) grip.setPointerCapture(e.pointerId);
    e.preventDefault();
  });

  root.addEventListener("pointermove", function (e) {
    if (!dragging) return;
    var y = e.clientY;
    var others = blocks().filter(function (b) { return b !== dragging; });
    var target = null;
    for (var i = 0; i < others.length; i++) {
      var r = others[i].getBoundingClientRect();
      if (y < r.top + r.height / 2) { target = others[i]; break; }
    }
    var current = dragging.nextElementSibling;
    if (target === current) return;
    flip(function () { list.insertBefore(dragging, target); });
    refreshButtons();
  });

  function end() {
    if (!dragging) return;
    dragging.classList.remove("dragging");
    dragging = null;
  }
  root.addEventListener("pointerup", end);
  root.addEventListener("pointercancel", end);

  refreshButtons();
  }
})();
