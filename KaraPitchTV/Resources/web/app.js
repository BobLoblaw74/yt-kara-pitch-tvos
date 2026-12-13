"use strict";

const POLL_MS = 2500;
const $ = (id) => document.getElementById(id);
let state = null;
let editingId = null;

// ---------- API ----------
async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: body ? { "Content-Type": "application/json" } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  if (!res.ok && res.status !== 304) {
    let msg = `Error ${res.status}`;
    try { msg = (await res.json()).error || msg; } catch {}
    throw new Error(msg);
  }
  return res.status === 200 || res.status === 201 ? res.json() : null;
}

async function refresh() {
  try {
    state = await api("GET", "/api/state?player=1");
    $("offline").hidden = true;
    render();
  } catch {
    $("offline").hidden = false;
  }
}

async function act(fn) {
  try { await fn(); } catch (e) { alert(e.message); }
  refresh();
}

// ---------- helpers ----------
const keyLabel = (k) => (k > 0 ? `+${k}` : k < 0 ? `−${-k}` : "Original");
const time = (ms) => {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};

function setStepper(output, value) {
  const v = Math.max(-6, Math.min(6, value));
  output.dataset.value = v;
  output.textContent = v === 0 ? "Original" : `Key ${keyLabel(v)}`;
}

document.querySelectorAll(".stepper").forEach((s) => {
  const out = $(s.dataset.for);
  s.addEventListener("click", (e) => {
    const step = e.target.closest("button")?.dataset.step;
    if (step) setStepper(out, Number(out.dataset.value) + Number(step));
  });
});

// ---------- add ----------
const singerInput = $("singer");
try { singerInput.value = localStorage.getItem("singer") || ""; } catch {}
// Remembered as soon as it's typed, not only when a song is added.
singerInput.addEventListener("change", () => {
  try { localStorage.setItem("singer", singerInput.value.trim()); } catch {}
});
// The favorites shown are the typed name's; they follow the name as it's typed.
let favTimer = null;
singerInput.addEventListener("input", () => {
  clearTimeout(favTimer);
  favTimer = setTimeout(loadFavorites, 400);
});

if (navigator.clipboard?.readText) {
  $("paste").hidden = false;
  $("paste").addEventListener("click", async () => {
    try { $("url").value = (await navigator.clipboard.readText()).trim(); } catch {}
  });
}

$("add").addEventListener("submit", async (e) => {
  e.preventDefault();
  if (!$("url").value.trim()) { $("url").focus(); return; }
  const btn = $("addBtn");
  const err = $("addError");
  err.hidden = true;
  btn.disabled = true;
  try {
    const singer = singerInput.value.trim();
    try { localStorage.setItem("singer", singer); } catch {}
    await api("POST", "/api/queue", {
      url: $("url").value.trim(),
      singer,
      key: Number($("addKey").dataset.value),
    });
    $("url").value = "";
    setStepper($("addKey"), 0);
    btn.textContent = "Added ✓";
    setTimeout(() => (btn.textContent = "Add"), 1500);
  } catch (ex) {
    err.textContent = ex.message;
    err.hidden = false;
  } finally {
    btn.disabled = false;
    refresh();
  }
});

// ---------- search ----------
// The picked genre tile's name, or null. Like on the TV, it narrows what's typed, or is the whole
// search when nothing is typed; tapping the picked tile again clears it.
let genre = null;
// Only the latest search may show its results.
let searchSeq = 0;
// The shown search, for loading more of it as the list is scrolled to the bottom, like on the TV:
// its parameters, the server's token for the next batch (null when there's no more), and the
// songs already shown, since a batch can repeat some.
let search = null;
let loadingMore = false;

async function runSearch() {
  const q = $("q").value.trim();
  const status = $("searchStatus");
  const seq = ++searchSeq;
  search = null;
  $("results").replaceChildren();
  $("moreResults").hidden = true;
  if (!q && !genre) { status.hidden = true; return; }
  status.hidden = false;
  status.textContent = "Searching…";
  try {
    const params = new URLSearchParams({ q, karaoke: $("karaoke").checked ? 1 : 0 });
    if (genre) params.set("genre", genre);
    const { results, next } = await api("GET", `/api/search?${params}`);
    if (seq !== searchSeq) return;
    status.hidden = results.length > 0;
    status.textContent = "No songs found. Try different words.";
    search = { seq, params, next: next || null, seen: new Set() };
    showResults(results);
  } catch (ex) {
    if (seq === searchSeq) status.textContent = ex.message;
  }
}

/// Appends the songs not shown yet, and returns how many that was.
function showResults(results) {
  const fresh = results.filter((r) => !search.seen.has(r.url));
  fresh.forEach((r) => search.seen.add(r.url));
  $("results").append(...fresh.map(resultRow));
  watchForMore();
  return fresh.length;
}

async function loadMore() {
  if (!search?.next || loadingMore) return;
  const s = search;
  const more = $("moreResults");
  loadingMore = true;
  more.hidden = false;
  more.textContent = "Loading more…";
  try {
    const params = new URLSearchParams(s.params);
    params.set("page", s.next);
    const { results, next } = await api("GET", `/api/search?${params}`);
    if (s !== search) return;
    s.next = next || null;
    // A batch with nothing new means YouTube is going in circles: stop there.
    if (showResults(results) === 0) s.next = null;
    more.hidden = true;
  } catch {
    // What's shown stays; scrolling back to the bottom retries.
    if (s === search) more.textContent = "Couldn't load more. Scroll to try again.";
  } finally {
    loadingMore = false;
    if (s === search) watchForMore();
  }
}

// Loads more once the bottom of the results comes within a screen of view.
const moreObserver = new IntersectionObserver((entries) => {
  if (entries.some((e) => e.isIntersecting)) loadMore();
}, { rootMargin: "0px 0px 100% 0px" });

/// (Re)starts watching the bottom of the results. Observing again reports at once, so a batch
/// too short to push the bottom out of view still leads to the next.
function watchForMore() {
  moreObserver.disconnect();
  if (search?.next && !loadingMore) moreObserver.observe($("resultsEnd"));
}

$("searchForm").addEventListener("submit", (e) => {
  e.preventDefault();
  if (!$("q").value.trim() && !genre) { $("q").focus(); return; }
  $("q").blur();
  runSearch();
});

function genreTile(g) {
  const b = document.createElement("button");
  b.type = "button";
  b.className = "genre";
  b.dataset.name = g.name;
  b.setAttribute("aria-pressed", "false");
  const h = Math.round(g.hue * 360);
  b.style.background = `linear-gradient(135deg, hsl(${h} 62% 48%), hsl(${h} 70% 28%))`;
  const emoji = document.createElement("span");
  emoji.setAttribute("aria-hidden", "true");
  emoji.textContent = g.emoji;
  b.append(emoji, g.name);
  b.addEventListener("click", () => {
    genre = genre === g.name ? null : g.name;
    document.querySelectorAll(".genre").forEach((t) => t.setAttribute("aria-pressed", String(t.dataset.name === genre)));
    $("q").blur();
    runSearch();
  });
  return b;
}

(async () => {
  try {
    const { genres } = await api("GET", "/api/genres");
    $("genres").replaceChildren(...genres.map(genreTile));
    $("genres").hidden = genres.length === 0;
  } catch {} // No tiles; typed search still works.
})();

function resultRow(r) {
  const li = $("result").content.firstElementChild.cloneNode(true);
  const img = li.querySelector(".thumb");
  if (r.thumb) img.src = r.thumb; else img.removeAttribute("src");
  li.querySelector(".title").textContent = r.title;
  li.querySelector(".channel").textContent = r.channel || "";
  li.querySelector(".len").textContent = r.durationSec ? time(r.durationSec * 1000) : "";
  const fav = li.querySelector(".fav");
  fav.dataset.url = r.url;
  fav.onclick = () => toggleFavorite(r, fav);
  syncHeart(fav);
  const btn = li.querySelector(".add-result");
  btn.onclick = () => addSong(r, btn);
  return li;
}

/// Queues a search result or favorite with the name and key above.
async function addSong(r, btn) {
  btn.disabled = true;
  try {
    const singer = singerInput.value.trim();
    try { localStorage.setItem("singer", singer); } catch {}
    await api("POST", "/api/queue", {
      url: r.url, title: r.title, channel: r.channel, thumb: r.thumb, durationSec: r.durationSec,
      singer, key: Number($("addKey").dataset.value),
    });
    btn.textContent = "Added ✓";
  } catch (ex) {
    btn.disabled = false;
    alert(ex.message);
  }
  refresh();
}

// ---------- favorites ----------
// Kept on the TV under the singer's name, so they last between parties and across phones.
// The list opens in a dialog from the search card's heading, leaving the page to search.
let favs = [];
let favUrls = new Set();
// The name `favs` belongs to (trimmed).
let favsFor = "";
let favSeq = 0;

async function loadFavorites() {
  const singer = singerInput.value.trim();
  const seq = ++favSeq;
  if (!singer) { setFavorites("", []); return; }
  try {
    const { favorites } = await api("GET", `/api/favorites?singer=${encodeURIComponent(singer)}`);
    if (seq === favSeq) setFavorites(singer, favorites);
  } catch {} // Keeps what's shown; the next load tries again.
}

function setFavorites(singer, list) {
  favsFor = singer;
  favs = list;
  favUrls = new Set(list.map((f) => f.url));
  renderFavorites();
  document.querySelectorAll(".fav[data-url]").forEach(syncHeart);
}

function renderFavorites() {
  $("favCount").textContent = favs.length ? ` · ${favs.length}` : "";
  $("favTitle").textContent = favsFor ? `${favsFor}'s favorites` : "My favorites";
  const hint = $("favHint");
  hint.hidden = favs.length > 0;
  hint.textContent = favsFor
    ? "None yet. Tap ♡ on a search result or on Now singing to save a song here."
    : "Type your name in “Who's singing?” first. Favorites are saved under it.";
  $("favList").replaceChildren(...favs.map(favRow));
}

/// A favorite in the dialog: just the words, no thumbnail.
function favRow(f) {
  const li = $("favRow").content.firstElementChild.cloneNode(true);
  li.querySelector(".title").textContent = f.title;
  li.querySelector(".channel").textContent = f.channel || "";
  const len = li.querySelector(".len");
  if (f.durationSec) len.textContent = time(f.durationSec * 1000); else len.remove();
  const fav = li.querySelector(".fav");
  fav.dataset.url = f.url;
  fav.onclick = () => toggleFavorite(f, fav);
  syncHeart(fav);
  const btn = li.querySelector(".add-result");
  btn.onclick = () => addSong(f, btn);
  return li;
}

$("favOpen").addEventListener("click", () => {
  loadFavorites(); // Another phone may have changed them.
  $("favDialog").showModal();
});
$("favClose").addEventListener("click", () => $("favDialog").close());
// A tap on the dimmed page around the dialog closes it.
$("favDialog").addEventListener("click", (e) => { if (e.target === $("favDialog")) $("favDialog").close(); });

function syncHeart(button) {
  const on = favUrls.has(button.dataset.url);
  button.textContent = on ? "\u2665\uFE0E" : "\u2661"; // ♥ as text, not the red emoji
  button.setAttribute("aria-pressed", String(on));
  button.setAttribute("aria-label", on ? "Remove from my favorites" : "Save to my favorites");
}

async function toggleFavorite(song, button) {
  const singer = singerInput.value.trim();
  if (!singer) {
    alert("Type your name in “Who's singing?” first, so your favorites are saved under it.");
    singerInput.focus();
    return;
  }
  button.disabled = true;
  try {
    const { favorites } = favUrls.has(song.url)
      ? await api("DELETE", `/api/favorites?singer=${encodeURIComponent(singer)}&url=${encodeURIComponent(song.url)}`)
      : await api("POST", "/api/favorites", {
        singer, url: song.url, title: song.title, channel: song.channel, thumb: song.thumb, durationSec: song.durationSec,
      });
    ++favSeq; // Anything still loading is older than this.
    setFavorites(singer, favorites);
  } catch (ex) {
    alert(ex.message);
  } finally {
    button.disabled = false;
  }
}

// The song playing, as a favorite.
const nowSong = (e) => ({ url: e.url, title: e.title, channel: e.uploader, thumb: e.thumb, durationSec: e.durationSec });
$("nowFav").addEventListener("click", () => {
  if (state?.nowPlaying) toggleFavorite(nowSong(state.nowPlaying), $("nowFav"));
});

loadFavorites();

// ---------- blocked words ----------
// Kept on the TV, which leaves matching videos out of every search, the TV's included.
let blockChanged = false;

function showBlocked(terms) {
  $("blockEmpty").hidden = terms.length > 0;
  $("blockList").replaceChildren(...terms.map((term) => {
    const li = document.createElement("li");
    const word = document.createElement("span");
    word.textContent = term;
    const remove = document.createElement("button");
    remove.type = "button";
    remove.className = "icon remove";
    remove.textContent = "✕";
    remove.setAttribute("aria-label", `Stop blocking “${term}”`);
    remove.onclick = () => editBlocked(() => api("DELETE", `/api/blocklist?term=${encodeURIComponent(term)}`));
    li.append(word, remove);
    return li;
  }));
}

async function editBlocked(request) {
  const err = $("blockError");
  err.hidden = true;
  try {
    showBlocked((await request()).terms);
    blockChanged = true;
    return true;
  } catch (ex) {
    err.textContent = ex.message;
    err.hidden = false;
    return false;
  }
}

$("blockOpen").addEventListener("click", () => {
  blockChanged = false;
  $("blockError").hidden = true;
  $("blockDialog").showModal();
  editBlocked(() => api("GET", "/api/blocklist")).then(() => (blockChanged = false));
});

$("blockForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const term = $("blockTerm").value.trim();
  if (!term) { $("blockTerm").focus(); return; }
  if (await editBlocked(() => api("POST", "/api/blocklist", { term }))) $("blockTerm").value = "";
});

$("blockClose").addEventListener("click", () => $("blockDialog").close());
$("blockDialog").addEventListener("click", (e) => { if (e.target === $("blockDialog")) $("blockDialog").close(); });
// Shown results may now include blocked videos, or leave out ones no longer blocked.
$("blockDialog").addEventListener("close", () => { if (blockChanged && search) runSearch(); });

// ---------- render ----------
function render() {
  const { nowPlaying, player, queue, phase, upNext } = state;

  $("now").hidden = !nowPlaying;
  // The song asked about ended while the skip dialog was open: nothing to skip anymore.
  if (skipping && nowPlaying?.id !== skipping) $("skipDialog").close();
  if (nowPlaying) {
    $("nowThumb").src = nowPlaying.thumb || "";
    $("nowSinger").textContent = nowPlaying.singer || "Someone";
    $("nowTitle").textContent = nowPlaying.title;
    $("nowFav").dataset.url = nowPlaying.url;
    syncHeart($("nowFav"));
    const pos = player?.positionMs || 0, dur = player?.durationMs || 0;
    $("nowBar").style.width = dur ? `${(100 * pos) / dur}%` : "0";
    const key = player?.key ?? nowPlaying.presetKey;
    $("nowTime").textContent = dur
      ? `${time(pos)} / ${time(dur)} · ${key ? `Key ${keyLabel(key)}` : "Original key"}${player?.paused ? " · Paused" : ""}`
      : "Loading…";
  }

  const next = phase === "upnext" && queue.find((e) => e.id === upNext?.entryId);
  $("upnext").hidden = !next;
  if (next) $("upnext").textContent = `Starting in ${upNext.secondsLeft}: ${next.singer || "next singer"}`;

  $("count").textContent = queue.length ? `· ${queue.length}` : "";
  $("empty").hidden = queue.length > 0;

  const list = $("queue");
  list.replaceChildren(...queue.map((e, i) => row(e, i, queue.length)));
}

function row(e, i, n) {
  const li = $("row").content.firstElementChild.cloneNode(true);
  const img = li.querySelector(".thumb");
  if (e.thumb) img.src = e.thumb; else img.removeAttribute("src");
  li.querySelector(".title").textContent = e.title;
  li.querySelector(".singer").textContent = e.singer || "No name";
  const chip = li.querySelector(".key");
  if (e.presetKey) chip.textContent = `Key ${keyLabel(e.presetKey)}`; else chip.remove();
  const st = li.querySelector(".status");
  if (e.status === "RESOLVING") { st.className = "status resolving"; st.textContent = "Loading"; }
  else if (e.status === "ERROR") { st.className = "status error"; st.textContent = "Can't play"; st.title = e.error || ""; }
  else st.remove();

  const up = li.querySelector(".up"), down = li.querySelector(".down");
  up.disabled = i === 0;
  down.disabled = i === n - 1;
  up.onclick = () => act(() => api("POST", `/api/queue/${e.id}/move`, { index: i - 1 }));
  down.onclick = () => act(() => api("POST", `/api/queue/${e.id}/move`, { index: i + 1 }));
  li.querySelector(".remove").onclick = () => {
    if (confirm(`Remove “${e.title}”?`)) act(() => api("DELETE", `/api/queue/${e.id}`));
  };
  li.querySelector(".edit").onclick = () => openEdit(e);
  return li;
}

// ---------- skip ----------
// The song the open skip dialog is about; the TV only skips it if it's still the one playing.
let skipping = null;

$("skip").addEventListener("click", () => {
  const e = state?.nowPlaying;
  if (!e) return;
  skipping = e.id;
  $("skipDialog").returnValue = "";
  $("skipWhat").textContent = `${e.singer || "Someone"} · “${e.title}”`;
  $("skipDialog").showModal();
});

$("skipDialog").addEventListener("close", () => {
  if ($("skipDialog").returnValue === "skip" && skipping) {
    const id = skipping;
    act(() => api("POST", "/api/skip", { id }));
  }
  skipping = null;
});

// ---------- edit ----------
function openEdit(e) {
  editingId = e.id;
  $("editTitle").textContent = e.title;
  $("editSinger").value = e.singer;
  setStepper($("editKey"), e.presetKey);
  $("editDialog").showModal();
}

$("editDialog").addEventListener("close", () => {
  if ($("editDialog").returnValue === "save" && editingId) {
    const id = editingId;
    act(() => api("PATCH", `/api/queue/${id}`, {
      singer: $("editSinger").value.trim(),
      key: Number($("editKey").dataset.value),
    }));
  }
  editingId = null;
});

refresh();
setInterval(() => { if (!document.hidden) refresh(); }, POLL_MS);
document.addEventListener("visibilitychange", () => {
  if (document.hidden) return;
  refresh();
  loadFavorites(); // Another phone may have changed them.
});

// ---------- reactions ----------
// The four buttons sit behind a Reactions button so they aren't pressed by accident, and fold
// away again after a few seconds without a press.
const REACTIONS_OPEN_MS = 5000;
// A short cooldown per button keeps one phone from flooding the TV with the same sound.
const REACTION_COOLDOWN_MS = 800;
const reactionsToggle = $("reactionsToggle");
const reactionButtons = $("reactionButtons");
let reactionsTimer = null;

function showReactions(open) {
  reactionButtons.hidden = !open;
  reactionsToggle.hidden = open;
  reactionsToggle.setAttribute("aria-expanded", String(open));
  clearTimeout(reactionsTimer);
  if (open) reactionsTimer = setTimeout(() => showReactions(false), REACTIONS_OPEN_MS);
}

reactionsToggle.addEventListener("click", () => showReactions(true));

document.querySelectorAll("[data-reaction]").forEach((button) => {
  let lastSent = 0;
  button.addEventListener("click", async () => {
    showReactions(true); // restarts the countdown
    const now = Date.now();
    if (now - lastSent < REACTION_COOLDOWN_MS) return;
    lastSent = now;
    button.classList.remove("sent", "failed");
    void button.offsetWidth; // restart the animation on repeat presses
    try {
      await api("POST", `/api/react/${button.dataset.reaction}`);
      button.classList.add("sent");
    } catch {
      button.classList.add("failed");
    }
    setTimeout(() => button.classList.remove("sent", "failed"), 600);
  });
});
