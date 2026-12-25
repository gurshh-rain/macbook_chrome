const $ = (id) => document.getElementById(id);

// ---- tabs ----------------------------------------------------------------

for (const list of document.querySelectorAll('[role="tablist"]')) {
  const tabs = [...list.querySelectorAll('[role="tab"]')];
  const select = (tab) => {
    for (const t of tabs) {
      const on = t === tab;
      t.setAttribute("aria-selected", on);
      t.tabIndex = on ? 0 : -1;
      $(t.getAttribute("aria-controls")).hidden = !on;
    }
  };
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => select(tab));
    tab.addEventListener("keydown", (e) => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
      if (!step) return;
      const next = tabs[(i + step + tabs.length) % tabs.length];
      select(next);
      next.focus();
    });
  });
}

// ---- install checklist ---------------------------------------------------

const boxes = [...document.querySelectorAll(".todo input")];
const count = () => ($("done").textContent = boxes.filter((b) => b.checked).length);
boxes.forEach((b) => b.addEventListener("change", count));
count(); // browsers may restore ticks on reload

// ---- demo video ----------------------------------------------------------

// It autoplays on a loop. With reduced motion on, it waits behind normal controls.
if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
  const video = document.querySelector(".video");
  video.autoplay = false;
  video.pause();
  video.controls = true;
}
