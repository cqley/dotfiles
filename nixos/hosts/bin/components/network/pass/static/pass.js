const $ = (s) => document.querySelector(s);
const $$ = (s) => [...document.querySelectorAll(s)];
const form = $("#entry"), find = $("#find"), msg = $("#msg");
let dirty = false, sel = 0, said;

const say = (t, err) => {
  if (!msg) return;
  msg.textContent = t;
  msg.className = err ? "err" : "dim";
  clearTimeout(said);
  if (!err) said = setTimeout(() => { msg.textContent = ""; }, 4000);
};

const idle = +document.body.dataset.idle;
if (idle) {
  let timer, away, locked = false;
  const out = () => {
    locked = true;
    fetch("/lock", { method: "POST", keepalive: true, redirect: "manual" }).catch(() => {});
  };
  const wait = () => {
    clearTimeout(timer);
    timer = setTimeout(() => { if (!dirty) location = "/"; }, idle * 1000);
  };
  for (const e of ["keydown", "pointerdown", "scroll"]) addEventListener(e, wait, { passive: true });
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) {
      away = setTimeout(out, 60000);
      return;
    }
    clearTimeout(away);
    if (locked && !dirty) location = "/";
  });
  wait();
}

let wiped;
const copy = (text) => {
  const t = document.createElement("textarea");
  t.value = text;
  t.setAttribute("readonly", "");
  t.style.position = "fixed";
  t.style.opacity = "0";
  document.body.append(t);
  t.select();
  const ok = document.execCommand("copy");
  t.remove();
  if (!ok) { say("copy failed", true); return false; }
  clearTimeout(wiped);
  if (navigator.clipboard) wiped = setTimeout(() => navigator.clipboard.writeText("").catch(() => {}), 45000);
  return true;
};

const next = $('.copy[data-of="code"]');
for (const b of $$(".copy")) {
  b.hidden = false;
  b.onclick = () => {
    $$(".copy.next").forEach((x) => x.classList.remove("next"));
    if (!copy($("#" + b.dataset.of).textContent)) return;
    if (b.dataset.of === "password" && next) {
      next.classList.add("next");
      next.focus({ preventScroll: true });
      say("copied, enter for 2fa");
    } else say("copied");
  };
}
next?.addEventListener("blur", () => next.classList.remove("next"));

const link = $("#qrlink"), shown = $("#qrrow");
if (link && shown) link.onclick = (e) => {
  e.preventDefault();
  const img = shown.querySelector("img");
  if (!img.src) img.src = img.dataset.src;
  shown.hidden = !shown.hidden;
};

const one = $("#code");
if (one) {
  const left = $("#left");
  let n = +one.dataset.left;
  const show = () => { left.textContent = n; left.classList.toggle("low", n <= 5); };
  setInterval(async () => {
    if (--n <= 0) {
      const r = await fetch("/otp/" + one.dataset.name, { cache: "no-store" }).catch(() => null);
      if (r && r.status === 401) return location.reload();
      const j = r && r.ok ? await r.json() : null;
      if (j) { one.textContent = j.code; n = j.left; } else n = 1;
    }
    show();
  }, 1000);
  show();
}

const lefts = $$("#codes .left");
if (lefts.length) {
  let busy = false;
  const show = (el) => { el.textContent = el.dataset.left; el.classList.toggle("low", +el.dataset.left <= 5); };
  const reload = async () => {
    busy = true;
    const r = await fetch("/2fa.json", { cache: "no-store" }).catch(() => null);
    busy = false;
    if (r && r.status === 401) return location.reload();
    if (!r || !r.ok) return;
    const fresh = new Map((await r.json()).map((x) => [x.name, x]));
    for (const c of $$("#codes code")) {
      const x = fresh.get(c.dataset.name);
      if (!x) continue;
      c.textContent = x.code;
      c.nextElementSibling.dataset.left = x.left;
      show(c.nextElementSibling);
    }
  };
  lefts.forEach(show);
  setInterval(() => {
    let due = false;
    for (const el of lefts) {
      el.dataset.left = Math.max(+el.dataset.left - 1, 0);
      due ||= +el.dataset.left === 0;
      show(el);
    }
    if (due && !busy) reload();
  }, 1000);
}

const items = () => $$("#all li:not([hidden]) a");
const mark = () => items().forEach((a, i) => a.classList.toggle("sel", i === sel));
const pick = (d) => {
  const n = items().length;
  sel = n ? (sel + d + n) % n : 0;
  mark();
  items()[sel]?.scrollIntoView({ block: "nearest" });
};

if (find) {
  const make = $("#new");
  const names = $$("#all li:not(#new)").map((li) => [li, li.textContent]);
  find.oninput = () => {
    const q = find.value.trim(), lq = q.toLowerCase();
    let exact = false;
    for (const [li, t] of names) {
      li.hidden = !t.toLowerCase().includes(lq);
      exact ||= t === q;
    }
    make.hidden = !q || exact;
    make.firstChild.textContent = "new: " + q;
    make.firstChild.href = "/e/" + q.split("/").map(encodeURIComponent).join("/");
    sel = 0;
    mark();
  };
  find.onkeydown = (e) => {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); pick(e.key === "ArrowDown" ? 1 : -1); }
    if (e.key === "Enter") { e.preventDefault(); items()[sel]?.click(); }
    if (e.key === "Escape") { find.value = ""; find.oninput(); }
  };
  if (find.value) find.oninput();
  mark();
}

if (form) {
  const pw = $("#password"), code = $("#otp"), qr = $(".qr"), file = qr.querySelector("input");
  const gen = $("#gen"), opts = $("#opts"), kind = $("#kind"), len = $("#len"), sym = $("#sym");
  form.oninput = (e) => { if (!opts.contains(e.target)) dirty = true; };
  form.onsubmit = () => { dirty = false; };
  let saved = {};
  try { saved = JSON.parse(localStorage.getItem("gen") || "{}"); } catch {}
  kind.value = saved.kind === "words" ? "words" : "chars";
  sym.checked = !!saved.sym;
  len.value = saved.n || (kind.value === "words" ? 5 : 24);
  const fit = () => { $("#symbox").hidden = kind.value === "words"; };
  fit();
  const roll = async () => {
    const r = await fetch("/gen?" + new URLSearchParams({ kind: kind.value, n: len.value, sym: sym.checked ? "1" : "" }), { cache: "no-store" }).catch(() => null);
    if (!r) return say("no connection", true);
    if (r.status === 401) return say("locked, unlock in another tab", true);
    pw.value = await r.text();
    dirty = true;
    try { localStorage.setItem("gen", JSON.stringify({ kind: kind.value, n: +len.value, sym: sym.checked })); } catch {}
  };
  gen.hidden = false;
  gen.onclick = () => { opts.hidden = false; roll(); };
  kind.onchange = () => { len.value = kind.value === "words" ? 5 : 24; fit(); roll(); };
  len.onchange = sym.onchange = roll;
  const scan = async (blob) => {
    qr.classList.add("busy");
    say("reading qr");
    const r = await fetch("/qr", { method: "POST", body: blob }).catch(() => null);
    qr.classList.remove("busy");
    if (!r) return say("qr: no connection", true);
    if (r.status === 401) return say("locked, unlock in another tab", true);
    const t = (await r.text()).trim();
    if (!r.ok) return say(t, true);
    code.value = t;
    dirty = true;
    say("");
  };
  file.onchange = () => {
    if (file.files[0]) scan(file.files[0]);
    file.value = "";
  };
  qr.onkeydown = (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); file.click(); } };
  addEventListener("paste", (e) => {
    const f = [...e.clipboardData.files].find((f) => f.type.startsWith("image/"));
    if (f) { e.preventDefault(); scan(f); }
  });
  addEventListener("dragover", (e) => e.preventDefault());
  addEventListener("drop", (e) => {
    const f = [...e.dataTransfer.files].find((f) => f.type.startsWith("image/"));
    if (f) { e.preventDefault(); scan(f); }
  });
  addEventListener("beforeunload", (e) => { if (dirty) e.preventDefault(); });
}

addEventListener("keydown", (e) => {
  const mod = e.ctrlKey || e.metaKey;
  if (mod && form && (e.key === "s" || e.key === "Enter")) { e.preventDefault(); dirty = false; form.requestSubmit(); return; }
  if (mod && e.key === "k") { e.preventDefault(); find ? find.focus() : location = "/"; return; }
  if (e.target.closest("input, textarea, select")) {
    if (e.key === "Escape" && form) e.target.blur();
    return;
  }
  if (mod || e.altKey) return;
  const by = (k) => $(`.copy[data-key="${k}"]`);
  const run = {
    "/": () => (find ? find.focus() : location = "/", true),
    e: () => $("#edit") && ($("#edit").click(), true),
    h: () => $("#edit") && (location = $(".links a").href, true),
    p: () => by("p") && (by("p").click(), true),
    l: () => by("l") && (by("l").click(), true),
    o: () => by("o") && (by("o").click(), true),
    s: () => { const d = $("details"); if (d) { d.open = !d.open; return true; } },
    j: () => find && (pick(1), true),
    k: () => find && (pick(-1), true),
    Escape: () => location.pathname !== "/" && (location = form ? $(".bar a").href : "/", true),
  }[e.key];
  if (run?.()) e.preventDefault();
});
