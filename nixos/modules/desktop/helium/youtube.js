const tidy = () => {
  const m = location.pathname.match(/^\/shorts\/([^/?#]+)/);
  if (m) return location.replace("/watch?v=" + m[1]);
  for (const c of document.querySelectorAll("chip-shape, yt-chip-cloud-chip-renderer")) {
    if (c.textContent.trim() === "Shorts") c.style.setProperty("display", "none", "important");
  }
};

let queued = false;
new MutationObserver(() => {
  if (queued) return;
  queued = true;
  requestAnimationFrame(() => {
    queued = false;
    tidy();
  });
}).observe(document, { childList: true, subtree: true });
