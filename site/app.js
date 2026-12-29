// The logo works like tabmux: windows keep a fixed order, and splitting again shows the next group.
const logo = document.querySelector(".live");
const panes = [...logo.querySelectorAll("i")];
let current = 0, shown = 1, start = 0; // one shown means the plain logo

function draw() {
  logo.dataset.n = shown;
  panes.forEach((pane, i) => {
    pane.classList.toggle("s", i >= start && i < start + shown);
    pane.classList.toggle("on", i === current);
  });
}
function go(i) {
  if (shown === 1) shown = 2;
  current = i;
  if (i < start || i >= start + shown) start = Math.min(Math.floor(i / shown) * shown, panes.length - shown);
  draw();
}
function split(n) {
  if (n === shown && n > 1) {
    start = start + n >= panes.length ? 0 : Math.min(start + n, panes.length - n);
    if (current < start || current >= start + n) current = start;
  } else {
    shown = n;
    start = Math.min(Math.floor(current / n) * n, panes.length - n);
  }
  draw();
}
logo.addEventListener("click", () => split(shown === 3 ? 1 : shown + 1));
addEventListener("keydown", (e) => {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const key = /^Digit([1-4])$/.exec(e.code);
  if (!key) return;
  const n = Number(key[1]);
  if (!e.shiftKey) go(n - 1);
  else if (n < 4) split(n);
});
draw();

// A GIF cannot be paused, so Pause shows a still picture in its place.
for (const film of document.querySelectorAll(".film")) {
  const button = film.querySelector("button");
  const moving = [...film.querySelectorAll('[srcset$=".gif"], [src$=".gif"]')];
  button.hidden = matchMedia("(prefers-reduced-motion: reduce)").matches;
  button.addEventListener("click", () => {
    const pause = button.textContent === "Pause";
    for (const image of moving) {
      const name = image.localName === "img" ? "src" : "srcset";
      image[name] = pause ? image[name].replace(".gif", ".jpg") : image[name].replace(".jpg", ".gif");
    }
    button.textContent = pause ? "Play" : "Pause";
  });
}

const copy = document.querySelector(".copy button");
copy.hidden = !navigator.clipboard;
copy.addEventListener("click", async () => {
  await navigator.clipboard.writeText(document.querySelector(".copy pre").textContent);
  copy.textContent = "Copied";
  setTimeout(() => { copy.textContent = "Copy"; }, 2000);
});
