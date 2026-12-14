import { getDocument, TextLayer } from "pdfjs-dist";
import "pdfjs-dist/build/pdf.worker.mjs";
import { PDFDocument, StandardFonts, rgb, degrees, BlendMode } from "pdf-lib";
import {
  createIcons,
  Hand,
  Check,
  RectangleHorizontal,
  PenTool,
  Pen,
  Circle,
  Square,
  Eraser,
  BookOpen,
  ScanText,
  Columns2,
  CircleEllipsis,
  ArrowLeft,
  ArrowRight,
  ShieldCheck,
  Files,
  FolderOpen,
  FilePlus2,
  Download,
  Ellipsis,
  PanelLeft,
  Search,
  MousePointer2,
  Type,
  Highlighter,
  Undo2,
  Redo2,
  Bookmark,
  Maximize,
  ChevronLeft,
  ChevronRight,
  Minus,
  Plus,
} from "lucide";
createIcons({
  icons: {
    Hand,
    Check,
    RectangleHorizontal,
    PenTool,
    Pen,
    Circle,
    Square,
    Eraser,
    BookOpen,
    ScanText,
    Columns2,
    CircleEllipsis,
    ArrowLeft,
    ArrowRight,
    ShieldCheck,
    Files,
    FolderOpen,
    FilePlus2,
    Download,
    Ellipsis,
    PanelLeft,
    Search,
    MousePointer2,
    Type,
    Highlighter,
    Undo2,
    Redo2,
    Bookmark,
    Maximize,
    ChevronLeft,
    ChevronRight,
    Minus,
    Plus,
  },
});
const $ = (id) => document.getElementById(id) || document.querySelector(id),
  el = (t) => document.createElement(t),
  show = (id, v) => ($(id).hidden = !v),
  on = (id, f) =>
    ($(id).onclick = async (e) => {
      try {
        await f(e);
      } catch (err) {
        fail(err);
      }
    }),
  clamp = (x, a, b) => Math.max(a, Math.min(b, x));
import { unzipSync, strFromU8 } from "fflate";
import { createWorker } from "tesseract.js";
let richMode = false;
const rich = $("rich");
let observer,
  previous = [],
  following = [],
  editing = false,
  referencePage = 0,
  refZoom = 100,
  refSide,
  refToken = 0;
const draft = $("content");

let doc,
  bytes,
  name = "",
  page = 1,
  mode = "home",
  tab = "pages",
  dirty = false,
  marks = [],
  pins = [],
  undo = [],
  redo = [],
  view,
  scale,
  renderId = 0,
  listId = 0,
  timer,
  placing = false,
  editIndex,
  point,
  busy = false,
  selected;
const stage = $("stage"),
  paper = $("paper"),
  list = $("list"),
  text = $("docText"),
  zoom = $("zoom");
function msg(s) {
  clearTimeout(timer);
  $("toast").textContent = s;
  show("toast", true);
  timer = setTimeout(() => show("toast", false), 3800);
}
function fail(e) {
  console.error(e);
  msg(
    e.name === "PasswordException"
      ? "Password-protected PDFs are unsupported."
      : "Could not complete this action. " + e.message.slice(0, 110),
  );
}
function ask(s, value = "") {
  return new Promise((resolve) => {
    $("question").textContent = s;
    show("answer", !!value);
    $("answer").value = value;
    $("ask").showModal();
    $("ask").onclose = () =>
      resolve(
        $("ask").returnValue === "ok"
          ? value
            ? $("answer").value
            : true
          : false,
      );
    $("ask").returnValue = "";
    if (value) $("answer").select();
  });
}
on("yes", () => $("ask").close("ok"));
on("no", () => $("ask").close("cancel"));
$("answer").onkeydown = (e) => {
  if (e.key === "Enter") $("yes").click();
};
function sync() {
  let pdf = mode === "pdf";
  for (let id of [
    "nav",
    "autoBadge",
    "progress",
    "side",
    "undo",
    "redo",
    "pageActions",
    "footer",
    "paper",
    "project",
    "md",
    "extract",
  ])
    show(id, pdf);
  for (let id of ["save", "open", "more", "stage"]) show(id, mode !== "home");
  show("home", mode === "home");
  show("header", mode !== "home");
  show("docText", mode === "text" && !richMode);
  show("rich", richMode);
  show("textAuto", mode === "text");
  show("richTools", richMode);
  document.title =
    (dirty ? "• " : "") + (name ? name + " — " : "") + "Paperdesk";
  $("stats").textContent =
    mode === "text"
      ? documentText().split(/\s+/).filter(Boolean).length +
        " words · " +
        documentText().length +
        " characters"
      : "";
  $("progress").max = doc?.numPages || 1;
  $("progress").value = page;
  $("back").disabled = !previous.length;
  $("forward").disabled = !following.length;
  $("undo").disabled = !undo.length;
  $("redo").disabled = !redo.length;
  $("prev").disabled = page <= 1;
  $("next").disabled = page >= doc?.numPages;
  $("num").value = page;
  $("total").textContent = "of " + (doc?.numPages || 0);
  $("bookmark").classList.toggle("active", pins.includes(page));
  $("status").textContent =
    marks.length + " annotations · " + pins.length + " bookmarks";
}
function remember() {
  if (doc)
    try {
      localStorage.setItem(
        "paperdesk:" + doc.fingerprints[0],
        JSON.stringify({ page, pins, zoom: zoom.value }),
      );
    } catch {}
}
async function load(file, recovered = null) {
  if (editing) {
    $("apply").click();
    if (editing) return;
  }
  if (busy || drawing.busy) return;
  if (dirty) {
    await autosave.flush();
    if (!autosave.safe && !(await ask("Discard unsaved changes?"))) return;
  }
  await autosave.flush();
  busy = true;
  try {
    let next,
      raw,
      n = file?.name || "",
      notes = [],
      prefs = {},
      value = "",
      kind = file ? "pdf" : "home",
      project = false;
    let formatted = null;
    if (file) {
      if (/\.rtf$/i.test(n)) {
        kind = "text";
        formatted = readRTF(
          new TextDecoder("windows-1252").decode(await file.arrayBuffer()),
        );
      } else if (/\.docx$/i.test(n)) {
        const xml = unzipSync(new Uint8Array(await file.arrayBuffer()), {
          filter: (f) =>
            f.name === "word/document.xml" && f.originalSize < 25000000,
        })["word/document.xml"];
        if (!xml) throw Error("Missing Word document or document too large");
        const tree = new DOMParser().parseFromString(
          strFromU8(xml),
          "application/xml",
        );
        if (tree.querySelector("parsererror"))
          throw Error("Invalid Word document");
        value = [...tree.getElementsByTagNameNS("*", "p")]
          .map((p) =>
            [...p.getElementsByTagNameNS("*", "t")]
              .map((t) => t.textContent)
              .join(""),
          )
          .join("\n");
        kind = "text";
        formatted = document.createDocumentFragment();
        formatted.append(value);
        n = n.replace(/\.docx$/i, ".rtf");
        msg("Word text imported · Check formatting before saving as RTF");
      } else if (/\.(txt|md)$/i.test(n)) {
        kind = "text";
        value = await file.text();
      } else {
        raw = new Uint8Array(await file.arrayBuffer());
        if (/\.paperdesk$/i.test(n)) {
          const j = JSON.parse(new TextDecoder().decode(raw));
          if (
            j.version !== 1 ||
            !Array.isArray(j.notes) ||
            !j.notes.every(
              (m) =>
                Number.isInteger(m.p) &&
                [m.x, m.y, m.w, m.h, m.size].every(
                  (v) => Number.isFinite(v) && Math.abs(v) < 1e6,
                ) &&
                typeof m.text === "string" &&
                /^#[0-9a-f]{6}$/i.test(m.color) &&
                (["note", "highlight"].includes(m.type) || validDrawing(m)),
            )
          )
            throw Error("Invalid project");
          raw = Uint8Array.from(atob(j.pdf), (c) => c.charCodeAt(0));
          notes = j.notes;
          prefs = j;
          project = true;
          n = n.replace(/\.paperdesk$/i, ".pdf");
        }
        if (/\.(png|jpe?g)$/i.test(n)) {
          let out = await PDFDocument.create(),
            im = await (/png$/i.test(n)
              ? out.embedPng(raw)
              : out.embedJpg(raw));
          let k = Math.min(1, 1000 / Math.max(im.width, im.height)),
            { width, height } = im.scale(k);
          out.addPage([width, height]).drawImage(im, { width, height });
          raw = await out.save();
          n = n.replace(/\.[^.]+$/, ".pdf");
        }
        next = await getDocument({
          data: raw.slice(),
          useSystemFonts: true,
          useWorkerFetch: false,
          isEvalSupported: false,
          useWasm: false,
        }).promise;
        if (recovered) {
          notes = recovered.marks;
          prefs = recovered;
        } else if (!project)
          try {
            prefs =
              JSON.parse(
                localStorage.getItem("paperdesk:" + next.fingerprints[0]),
              ) || {};
          } catch {}
      }
    }
    drawing.set("");
    autosave.reset(recovered?.id);
    refToken++;
    clearTimeout(wait);
    closeRef();
    previous = [];
    following = [];
    window.speechSynthesis?.cancel();
    observer?.disconnect();
    remember();
    renderId++;
    listId++;
    await doc?.loadingTask.destroy();
    doc = next;
    bytes = raw;
    mode = kind;
    name = n;
    richMode = !!formatted;
    rich.replaceChildren();
    if (formatted) rich.append(formatted);
    text.value = value;
    marks = notes;
    const revive = (stack) =>
      (stack || []).map((s) => ({ ...s, bytes: s.bytes ?? raw }));
    undo = revive(recovered?.edits?.undo);
    redo = revive(recovered?.edits?.redo);
    paper.removeAttribute("data-page");
    dirty = false;
    page = clamp(
      Number.isInteger(prefs.page) ? prefs.page : 1,
      1,
      doc?.numPages || 1,
    );
    pins = Array.isArray(prefs.pins)
      ? prefs.pins.filter(
          (p) => Number.isInteger(p) && p >= 1 && p <= doc?.numPages,
        )
      : [];
    $("query").value = "";
    if (recovered && /^\d+(\.\d+)?%$/.test(prefs.zoom))
      setZoom(parseFloat(prefs.zoom));
    else zoom.value = prefs.zoom || "fit";
    if (!zoom.value) zoom.value = "fit";
    delete paper.dataset.page;
    paper.replaceChildren();
    list.replaceChildren();
    tab = "pages";
    document.body.classList.remove("focus");
    show("exit", false);
    show("aside", !!doc && innerWidth > 850);
    arm(false);
    sync();
    if (doc) {
      if (notes.some((m) => m.p < 1 || m.p > doc.numPages))
        marks = notes.filter((m) => m.p >= 1 && m.p <= doc.numPages);
      await render();
      if (recovered?.position) {
        const r = stage.getBoundingClientRect();
        drawing.panTo({
          ...recovered.position,
          x: r.left + stage.clientWidth / 2,
          y: r.top + stage.clientHeight / 2,
        });
      }
      sidebar();
      if (recovered?.pending) {
        const d = recovered.pending;
        point = d.point;
        edit(d.index);
        draft.value = d.text;
        $("color").value = d.color;
        $("size").value = d.size;
        $("bold").checked = d.bold;
        layoutBox();
      }
    } else if (file) (richMode ? rich : text).focus();
    else await autosave.recent();
  } finally {
    busy = false;
  }
}
function arm(v) {
  if (v) drawing.set("");
  placing = v;
  paper.classList.toggle("place", v);
  $("add").classList.toggle("active", v);

  if (v) msg("Click the page to place a text box");
}
function resumeRender(id, target) {
  setTimeout(() => {
    if (id !== renderId || !doc) return;
    if (drawing.busy) resumeRender(id, target);
    else render(target).catch(fail);
  }, 70);
}
async function render(target = null) {
  if (!doc) return;
  if (drawing.busy) {
    resumeRender(++renderId, target);
    return;
  }

  const oldPage = paper.dataset.page;
  const id = ++renderId,
    p = await doc.getPage(page);
  if (id !== renderId) return;
  if (drawing.busy) {
    resumeRender(id, target);
    return;
  }
  const v = p.getViewport({ scale: 1 }),
    w = stage.clientWidth - (innerWidth > 850 ? 46 : 22),
    h = stage.clientHeight - 46;
  const s =
    zoom.value === "fit"
      ? Math.min(w / v.width, h / v.height)
      : zoom.value === "width"
        ? w / v.width
        : parseFloat(zoom.value) / 100;
  const vp = p.getViewport({ scale: Math.max(0.01, s) }),
    d = Math.min(
      Math.max(devicePixelRatio, 1.5),
      Math.sqrt(16000000 / (vp.width * vp.height)),
      10000 / Math.max(vp.width, vp.height),
    );
  const c = el("canvas"),
    layer = el("div"),
    overlay = el("div");
  c.width = Math.ceil(vp.width * d);
  c.height = Math.ceil(vp.height * d);
  c.style.width = "100%";
  c.style.height = "100%";
  overlay.id = "marks";
  layer.className = "textLayer";
  layer.style.setProperty("--total-scale-factor", vp.scale);
  await p.render({
    canvasContext: c.getContext("2d"),
    viewport: vp,
    transform: [d, 0, 0, d, 0, 0],
  }).promise;
  if (id !== renderId) return;
  if (drawing.busy) {
    resumeRender(id, target);
    return;
  }
  const anchor =
    +oldPage === page && paper.offsetHeight
      ? target || drawing.position()
      : null;
  view = v;
  scale = vp.scale;
  selected = null;
  paper.style.width = vp.width + "px";
  paper.style.height = vp.height + "px";
  paper.replaceChildren(c, layer, overlay);
  paint();
  if (editing) {
    paper.append(draft);
    layoutBox();
    draft.focus({ preventScroll: true });
  }
  paper.dataset.page = page;
  drawing.layout();
  if (anchor) drawing.panTo(anchor);
  else if (drawing.tool) {
    const r = stage.getBoundingClientRect();
    drawing.panTo({
      u: 0.5,
      v: 0,
      x: r.left + stage.clientWidth / 2,
      y: r.top + 18,
    });
  } else {
    stage.scrollTop = 0;
    stage.scrollLeft = 0;
  }
  sync();
  await new TextLayer({
    textContentSource: p.streamTextContent(),
    container: layer,
    viewport: vp,
  }).render();
  if (id === renderId) match();
}
function match() {
  const q = $("query").value.trim().toLowerCase();
  let first;
  for (const span of paper.querySelectorAll(".textLayer span")) {
    let hit =
      tab === "search" && q && span.textContent.toLowerCase().includes(q);
    span.style.background = hit ? "#ffdb4870" : "";
    if (hit) first ??= span;
  }
  first?.scrollIntoView({ block: "center" });
}
function change() {
  undo.push(snapshot());
  if (undo.length > 60) undo.shift();
  redo = [];
  marks = marks.slice();
  dirty = true;
  autosave.schedule();
}
function update() {
  paint();
  sync();
  if (tab === "notes") sidebar();
}
function paint() {
  let host = $("marks");
  if (!host) return;
  host.replaceChildren();
  drawing.paint();
  marks.forEach((m, i) => {
    if (
      drawingTypes.includes(m.type) ||
      m.p !== page ||
      (editing && editIndex === i)
    )
      return;
    const a = el("div");
    host.append(a);
    a.className = m.type;
    Object.assign(a.style, {
      left: m.x * scale + "px",
      top: m.y * scale + "px",
    });
    if (m.type === "highlight")
      Object.assign(a.style, {
        width: m.w * scale + "px",
        height: m.h * scale + "px",
        background: m.color,
        opacity: m.line ? 1 : 0.42,
        mixBlendMode: "multiply",
      });
    else {
      a.textContent = m.text;
      a.style.fontWeight = m.bold ? "bold" : "normal";
      a.style.color = m.color;
      a.style.fontSize = m.size * scale + "px";
      a.title = "Click to edit · Drag to move";
      a.onpointerdown = (e) => {
        e.preventDefault();
        a.setPointerCapture(e.pointerId);
        let move = false,
          x,
          y;
        a.onpointermove = (t) => {
          if (
            Math.hypot(t.clientX - e.clientX, t.clientY - e.clientY) < 3 &&
            !move
          )
            return;
          move = true;
          x = clamp(m.x + (t.clientX - e.clientX) / scale, 0, view.width - m.w);
          y = clamp(
            m.y + (t.clientY - e.clientY) / scale,
            0,
            view.height - m.h,
          );
          a.style.left = x * scale + "px";
          a.style.top = y * scale + "px";
        };
        a.onpointercancel = paint;
        a.onpointerup = () => {
          a.onpointermove = null;
          if (move) {
            change();
            marks[i] = { ...m, x, y };
            update();
          } else edit(i);
        };
      };
    }
  });
}
function edit(i = -1) {
  if (document.body.classList.contains("focus")) focus();
  let m = marks[i];
  editIndex = i;
  $("content").value = m?.text || "";
  if (m) {
    point = m;
    $("size").value = m.size;
    $("color").value = m.color;
  }
  show("delete", !!m);
  editing = true;
  document.body.classList.add("editing");
  show("edit", true);
  show("content", true);
  paper.append(draft);
  $("bold").checked = !!m?.bold;
  $("ink").value = $("color").value;
  paint();
  layoutBox();

  $("content").focus();
}
function remove(i) {
  change();
  marks.splice(i, 1);
  update();
}
on("delete", () => {
  remove(editIndex);
  endEdit();
});
on("cancel", () => endEdit());
on("apply", () => {
  let value = $("content").value.trim();
  if (!value) return endEdit();
  let size = clamp(+$("size").value, 6, 96),
    ctx = el("canvas").getContext("2d");
  ctx.font = ($("bold").checked ? "bold " : "") + size + "px Arial";
  let lines = value.split("\n"),
    w = Math.max(...lines.map((l) => ctx.measureText(l).width)),
    h = lines.length * size * 1.2;
  if (w > view.width || h > view.height) {
    $("content").setCustomValidity(
      "Add line breaks or reduce the font size to fit this page.",
    );
    $("content").reportValidity();
    return;
  }
  let m = {
    type: "note",
    bold: $("bold").checked,
    p: page,
    x: clamp(point.x, 0, view.width - w),
    y: clamp(point.y, 0, view.height - h),
    text: value,
    color: $("color").value,
    size,
    w,
    h,
  };
  if (
    editIndex >= 0 &&
    Object.keys(m).every((k) =>
      k === "bold"
        ? !!marks[editIndex].bold === m.bold
        : marks[editIndex][k] === m[k],
    )
  )
    return endEdit();
  change();
  marks[editIndex < 0 ? marks.length : editIndex] = m;
  endEdit();
  update();
});
paper.onclick = (e) => {
  if (!placing || !$("marks") || editing || +paper.dataset.page !== page)
    return;
  let b = paper.getBoundingClientRect();
  point = { x: (e.clientX - b.x) / scale, y: (e.clientY - b.y) / scale };
  arm(false);
  edit();
};
on("add", () => arm(!placing));

document.onselectionchange = () => {
  const s = getSelection();
  if (
    s.rangeCount &&
    !s.isCollapsed &&
    paper.contains(s.anchorNode) &&
    paper.contains(s.focusNode)
  )
    selected = s.getRangeAt(0).cloneRange();
  else if (document.activeElement !== $("shade")) selected = null;
};
$("highlight").onmousedown = (e) => e.preventDefault();
on("highlight", () => {
  if (!selected || !selected.toString().trim())
    return msg("Select PDF text first, then click Highlight");
  const b = paper.getBoundingClientRect(),
    r = [...selected.getClientRects()].filter(
      (r) => r.width > 0 && r.height > 0,
    );
  if (!r.length) return;
  change();
  const kind = $("kind").selectedIndex;
  for (let [i, a] of r.entries())
    marks.push({
      type: "highlight",
      p: page,
      x: (a.left - b.left) / scale,
      y:
        (a.top -
          b.top +
          (kind === 1 ? 0.93 : kind === 2 ? 0.53 : 0) * a.height) /
        scale,
      line: !!kind,
      w: a.width / scale,
      h: kind ? Math.max(0.75, (a.height / scale) * 0.055) : a.height / scale,
      color: $("shade").value,
      size: 0,
      text: i ? "" : selected.toString(),
    });
  getSelection().removeAllRanges();
  selected = null;
  update();
});
function travel(from, to) {
  if (!from.length || busy || drawing.busy) return;
  const target = from.at(-1);
  if (bytes !== target.bytes) {
    busy = true;
    return switchSource(target, () => {
      to.push(snapshot());
      from.pop();
    }).finally(() => (busy = false));
  }
  to.push(snapshot());
  from.pop();
  marks = target.marks;

  dirty = true;
  autosave.schedule();
  update();
}
on("undo", () => travel(undo, redo));
on("redo", () => travel(redo, undo));
async function go(p, record = true) {
  if (!doc || editing || drawing.busy) return;
  if (!Number.isInteger(p) || p < 1 || p > doc.numPages) {
    sync();
    return;
  }
  if (record && p !== page) {
    previous.push(page);
    following = [];
  }
  page = p;
  remember();
  if (innerWidth <= 850) show("aside", false);
  sync();
  await render();
  if (tab === "pages" && !$("aside").hidden) {
    const current = list.querySelector('[data-n="' + page + '"]');
    if (current) {
      list.querySelector(".active")?.classList.remove("active");
      current.classList.add("active");
      current.scrollIntoView({ block: "nearest" });
    } else sidebar();
  }
}
on("next", () => go(page + 1));
on("prev", () => go(page - 1));
$("num").onchange = () => go(+$("num").value);
on("bookmark", () => {
  pins = pins.includes(page) ? pins.filter((p) => p !== page) : [...pins, page];
  remember();
  sync();
  if (tab === "notes") sidebar();
});
async function sidebar() {
  observer?.disconnect();
  const id = ++listId;
  if (!doc || $("aside").hidden) return;
  for (let t of ["pages", "outline", "notes", "search"])
    $(t).classList.toggle("active", tab === t);
  $("caption").textContent = {
    pages: doc.numPages + " PAGES",
    outline: "TABLE OF CONTENTS",
    notes: "BOOKMARKS & NOTES",
    search: "SEARCH RESULTS",
  }[tab];
  list.replaceChildren();
  function row(label, p, fn) {
    const a = el("button");
    a.textContent = label;
    a.onclick = fn || (() => go(p).catch(fail));
    list.append(a);
    return a;
  }
  if (tab === "pages") {
    observer = new IntersectionObserver(
      (entries) => {
        for (let entry of entries)
          if (entry.isIntersecting) {
            const a = entry.target;
            if (id !== listId) continue;
            observer.unobserve(a);
            if (id !== listId || !doc) continue;
            doc
              .getPage(+a.dataset.n)
              .then((p) => {
                if (id !== listId) return;
                let c = a.firstChild,
                  v = p.getViewport({ scale: 1 });
                v = p.getViewport({ scale: 230 / v.width });
                c.width = 230;
                c.height = Math.min(1500, v.height);
                return p.render({
                  canvasContext: c.getContext("2d"),
                  viewport: v,
                }).promise;
              })
              .catch(() => {});
          }
      },
      { root: list, rootMargin: "150px" },
    );
    for (let i = 1; i <= doc.numPages; i++) {
      let a = row("Page " + i, i);
      a.dataset.n = i;
      a.className = "thumb" + (i === page ? " active" : "");
      a.prepend(el("canvas"));
      observer.observe(a);
    }
    list.querySelector(".active")?.scrollIntoView({ block: "nearest" });
  } else if (tab === "outline") {
    const outline = await doc.getOutline();
    async function visit(nodes, level) {
      for (const node of nodes || []) {
        if (id !== listId || level > 15) return;
        let dest =
          typeof node.dest === "string"
            ? await doc.getDestination(node.dest)
            : node.dest;
        if (dest?.length) {
          let i = Number.isInteger(dest[0])
            ? dest[0]
            : await doc.getPageIndex(dest[0]);
          if (id !== listId) return;
          let item = row(node.title || "Page " + (i + 1), i + 1);
          item.style.paddingLeft = 10 + level * 10 + "px";
        }
        await visit(node.items, level + 1);
      }
    }
    await visit(outline, 0);
    if (id === listId && !list.children.length)
      list.textContent =
        "No outline in this PDF. Bookmark pages to find them in Notes.";
  } else if (tab === "notes") {
    for (let p of [...pins].sort((a, b) => a - b))
      row("Bookmark · Page " + p, p);
    marks.forEach((m, i) => {
      let a = row(
        "Page " +
          m.p +
          " · " +
          (m.text ||
            {
              pen: "Handwriting",
              rect: "Rectangle",
              line: "Line",
              circle: "Circle",
            }[m.type] ||
            "Highlight"),
        m.p,
      );
      let b = el("small");
      b.textContent = "Remove";
      b.onclick = (e) => {
        e.stopPropagation();
        remove(i);
      };
      a.append(b);
    });
    if (!list.children.length)
      list.textContent = "Bookmark a page, add text or highlight a passage.";
  } else {
    let q = $("query").value.trim().toLowerCase();
    if (!q) {
      list.textContent = "Type in Search document to find text and notes.";
      return;
    }
    list.textContent = "Searching…";
    for (let i = 1; i <= doc.numPages; i++) {
      if (id !== listId) return;
      let p = await doc.getPage(i),
        t = (await p.getTextContent()).items.map((a) => a.str).join(" ");
      if (id !== listId) return;
      t +=
        " " +
        marks
          .filter((m) => m.p === i && m.type === "note")
          .map((m) => m.text)
          .join(" ");
      let j = t.toLowerCase().indexOf(q);
      if (j >= 0) {
        if (!list.children.length) list.replaceChildren();
        row("Page " + i + " · " + t.slice(Math.max(0, j - 25), j + 65), i);
      }
    }
    if (!list.children.length) list.textContent = "No matching pages.";
  }
}
function panel(t) {
  if (document.body.classList.contains("focus")) focus();
  show("aside", true);
  tab = t;
  sidebar().catch(fail);
  match();
  if (t === "search") $("query").focus();
}
for (let t of ["pages", "outline", "search", "notes"]) on(t, () => panel(t));

let wait;
$("query").oninput = () => {
  listId++;
  clearTimeout(wait);
  wait = setTimeout(() => panel("search"), 250);
};
on("side", () => {
  show("aside", $("aside").hidden);
  sidebar();
});
function focus() {
  drawing.set("");
  closeRef();
  let v = document.body.classList.toggle("focus");
  show("exit", v);
}
on("focus", focus);
on("exit", focus);
let resize;
new ResizeObserver(() => {
  clearTimeout(resize);
  const resized = () => {
    if (!doc) return;
    if (busy || drawing.busy) {
      resize = setTimeout(resized, 120);
      return;
    }
    render().catch(fail);
  };
  if (doc) resize = setTimeout(resized, 120);
}).observe(stage);
zoom.onchange = () => {
  remember();
  render().catch(fail);
};
for (let dir of [-1, 1])
  on(dir === 1 ? "plus" : "minus", () => {
    const opts = [75, 100, 125, 150, 200, 300];
    zoom.value =
      ((dir > 0 ? opts : opts.reverse()).find(
        (n) => (n - scale * 100) * dir > 0.01,
      ) ?? (dir > 0 ? 300 : 75)) + "%";
    remember();
    return render();
  });
function download(data, filename, type) {
  let a = el("a");
  a.href = URL.createObjectURL(new Blob([data], { type }));
  a.download = filename;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 60000);
}
const base = () => name.replace(/\.[^.]+$/, "");
async function exportPDF(range, source = bytes, items = marks, reader = doc) {
  const out = await PDFDocument.load(source),
    font = await out.embedFont(StandardFonts.Helvetica),
    boldFont = await out.embedFont(StandardFonts.HelveticaBold);
  for (let n of new Set(items.map((m) => m.p))) {
    const p = out.getPage(n - 1),
      v = (await reader.getPage(n)).getViewport({ scale: 1 }),
      rot = degrees(v.rotation);
    let sliceStart = performance.now();
    for (let m of items.filter((m) => m.p === n)) {
      if (performance.now() - sliceStart > 8) {
        await new Promise((resolve) => setTimeout(resolve, 0));
        sliceStart = performance.now();
      }
      let [r, g, b] = m.color
          .slice(1)
          .match(/../g)
          .map((x) => parseInt(x, 16) / 255),
        color = rgb(r, g, b);
      if (drawingTypes.includes(m.type)) {
        const [x, y] = v.convertToPdfPoint(0, 0);
        p.drawSvgPath(drawing.path(m), {
          x,
          y,
          rotate: rot,
          scale: 1 / v.userUnit,
          ...(m.type === "pen"
            ? { color }
            : { borderColor: color, borderWidth: m.size, borderLineCap: 1 }),
        });
        continue;
      }
      const [x, y] = v.convertToPdfPoint(m.x, m.y + m.h);
      if (m.type === "highlight") {
        p.drawRectangle({
          x,
          y,
          width: m.w / v.userUnit,
          height: m.h / v.userUnit,
          rotate: rot,
          color,
          opacity: m.line ? 1 : 0.42,
          blendMode: BlendMode.Multiply,
        });
        continue;
      }
      const lines = m.text.split("\n");
      if (/^[\x20-\x7e\n]*$/.test(m.text)) {
        lines.forEach((line, i) => {
          let [x, y] = v.convertToPdfPoint(
            m.x,
            m.y + m.size * (0.95 + i * 1.2),
          );
          p.drawText(line, {
            x,
            y,
            size: m.size / v.userUnit,
            font: m.bold ? boldFont : font,
            color,
            rotate: rot,
          });
        });
      } else {
        let c = el("canvas"),
          d = Math.min(4, 8000 / Math.max(m.w, m.h));
        c.width = Math.ceil(m.w * d) + 2;
        c.height = Math.ceil(m.h * d) + 2;
        let ctx = c.getContext("2d");
        ctx.scale(d, d);
        ctx.font = (m.bold ? "bold " : "") + m.size + "px Arial";
        ctx.fillStyle = m.color;
        lines.forEach((line, i) =>
          ctx.fillText(line, 0, m.size * (0.95 + i * 1.2)),
        );
        let im = await out.embedPng(c.toDataURL());
        p.drawImage(im, {
          x,
          y,
          width: m.w / v.userUnit,
          height: m.h / v.userUnit,
          rotate: rot,
        });
      }
    }
  }
  if (range) {
    let subset = await PDFDocument.create();
    for (let p of await subset.copyPages(out, range)) subset.addPage(p);
    return subset.save();
  }
  return out.save();
}
async function save(range) {
  if (busy) return;
  busy = true;
  let snapshot = marks;
  try {
    if (mode === "text") {
      if (richMode) download(writeRTF(), name, "application/rtf");
      else download(text.value, name, "text/plain");
      dirty = false;
    } else {
      const result = await exportPDF(range);
      download(
        result,
        base() + (range ? " - pages" : " - annotated") + ".pdf",
        "application/pdf",
      );
      if (!range && snapshot === marks) dirty = false;
    }
    sync();
    msg("Download started · Your original is unchanged");
  } finally {
    busy = false;
  }
}
on("save", () => save());
on("project", () => {
  let s = "";
  for (let i = 0; i < bytes.length; i += 32768)
    s += String.fromCharCode(...bytes.subarray(i, i + 32768));
  download(
    JSON.stringify({ version: 1, page, pins, notes: marks, pdf: btoa(s) }),
    base() + ".paperdesk",
    "application/octet-stream",
  );
  dirty = false;
  sync();
});
on("md", () =>
  download(
    "# " +
      name +
      "\n\n" +
      [
        ...pins.map((p) => "Bookmark · Page " + p),
        ...marks
          .filter((m) => m.text)
          .map((m) => "## Page " + m.p + " · " + m.type + "\n\n" + m.text),
      ].join("\n\n"),
    base() + " notes.md",
    "text/markdown",
  ),
);
on("extract", async () => {
  let a = await ask("Pages to extract (e.g. 1, 3–5)", String(page));
  if (!a) return;
  let pages = new Set();
  for (let r of a.split(",")) {
    let m = r.match(/^\s*(\d+)\s*(?:[-–]\s*(\d+))?\s*$/),
      l = +m?.[1],
      h = +(m?.[2] ?? l);
    if (!l || h < l || h > doc.numPages) return msg("Check your page range");
    for (let i = l; i <= h; i++) pages.add(i - 1);
  }
  await save([...pages]);
});
on("more", () => show("menu", $("menu").hidden));
document.addEventListener("click", (e) => {
  if (!e.target.closest("#more")) show("menu", false);
});
on("close", () => load());
for (let id of ["blank", "new"])
  on(id, () => load(new File(["{\\rtf1 }"], "Untitled.rtf")));
for (let id of ["open", "choose"]) on(id, () => $("file").click());
$("file").onchange = (e) => {
  let f = e.target.files[0];
  if (f) load(f).catch(fail);
  e.target.value = "";
};
document.ondragover = (e) => {
  e.preventDefault();
  document.body.classList.add("drag");
};
document.ondragleave = () => document.body.classList.remove("drag");
document.ondrop = (e) => {
  e.preventDefault();
  document.body.classList.remove("drag");
  if (e.dataTransfer.files[0]) load(e.dataTransfer.files[0]).catch(fail);
};
rich.oninput = text.oninput = () => {
  dirty = true;
  autosave.schedule();
  sync();
};
window.onbeforeunload = (e) => {
  if ((dirty || editing) && !autosave.safe) {
    e.preventDefault();
    e.returnValue = true;
  }
};
document.onkeydown = (e) => {
  let key = e.key.toLowerCase(),
    cmd = e.ctrlKey || e.metaKey;
  if (editing) {
    if (cmd && key === "enter") {
      e.preventDefault();
      $("apply").click();
    } else if (key === "escape") endEdit();
    return;
  }
  if (document.querySelector("dialog[open]")) {
    return;
  }
  if (key === "escape" && document.activeElement === $("query")) return;
  if (key === "escape") {
    drawing.set("");
    arm(false);
    show("menu", false);
    if (document.body.classList.contains("focus")) focus();
  }
  if (cmd) {
    if (doc && ["0", "1", "+", "=", "-"].includes(key)) {
      e.preventDefault();
      if (key === "0" || key === "1") {
        zoom.value = key === "0" ? "fit" : "width";
        zoom.onchange();
      } else $(key === "-" ? "minus" : "plus").click();
      return;
    }
    if (doc && key === "l" && !e.shiftKey) {
      e.preventDefault();
      $("num").select();
      return;
    }
    if (doc && key === "g") {
      e.preventDefault();
      stepResult(e.shiftKey ? -1 : 1);
      return;
    }
    let id = {
      o: "choose",
      s: mode !== "home" ? "save" : null,
      f: doc ? (e.shiftKey ? "focus" : "search") : null,
      d: doc ? "bookmark" : null,
      "[": doc ? "back" : null,
      "]": doc ? "forward" : null,
      l: doc && e.shiftKey ? "side" : null,
      p: doc && e.shiftKey ? "reference" : mode !== "home" ? "print" : null,
      r: e.shiftKey ? "read" : null,
      e: doc && e.shiftKey ? "extract" : null,
      z:
        doc && !e.target.matches("input")
          ? e.shiftKey
            ? "redo"
            : "undo"
          : null,
      y: doc ? "redo" : null,
    }[key];
    if (id) {
      e.preventDefault();
      $(id).click();
    }
  } else if (doc && !e.target.matches("input,select,textarea")) {
    if (key === "d") $("draw").click();
    if (key === "arrowright" || key === "pagedown") $("next").click();
    if (key === "arrowleft" || key === "pageup") $("prev").click();
  }
};
async function demo() {
  let out = await PDFDocument.create(),
    bold = await out.embedFont(StandardFonts.HelveticaBold),
    font = await out.embedFont(StandardFonts.Helvetica);
  for (let [i, [title, sub, lines]] of [
    [
      "Tidal rhythms",
      "The pull of the Moon",
      [
        "Twice a day, the sea returns to the shore.",
        "The timing shifts by about 50 minutes each day.",
        "A tide table helps us plan a walk across the flats.",
      ],
    ],
    [
      "Between the tides",
      "Life on the rocks",
      [
        "Barnacles close their shells as the water falls.",
        "Sea anemones fold in their tentacles.",
        "Small pools hold the last cool water of the tide.",
      ],
    ],
    [
      "Field notebook",
      "What to record",
      [
        "Time of day and height of the tide",
        "Wind direction and cloud cover",
        "Species spotted in the rock pools",
      ],
    ],
  ].entries()) {
    let p = out.addPage([560, 710]),
      teal = rgb(0.025, 0.42, 0.39),
      ink = rgb(0.09, 0.2, 0.27);
    const line = (t, y, size, f = font, color = ink) =>
      p.drawText(t, { x: 48, y, size, font: f, color });
    line(
      "COASTAL STUDIES     /     FIELD GUIDE                                    0" +
        (i + 1),
      655,
      11,
      bold,
      teal,
    );
    line(title, 574, 44, bold);
    line(sub, 531, 20, font, teal);
    p.drawRectangle({
      x: 48,
      y: 318,
      width: 464,
      height: 174,
      color: rgb(0.86, 0.94, 0.93),
    });
    p.drawCircle({ x: 393, y: 433, size: 30, color: rgb(0.99, 0.72, 0.28) });
    for (let j = 0; j < 3; j++)
      for (let x = 0; x < 464; x += 2)
        p.drawRectangle({
          x: 48 + x,
          y: 318,
          width: 2.1,
          height: 86 - 23 * j + 17 * Math.sin(x / 71 + j * 2 + i),
          color: [rgb(0.33, 0.7, 0.69), rgb(0.05, 0.48, 0.5), ink][j],
        });
    lines.forEach((t, k) => line(t, 260 - 32 * k, 15));
    line("OBSERVATIONS", 128, 11, bold, teal);
    p.drawLine({
      start: { x: 48, y: 60 },
      end: { x: 512, y: 60 },
      color: teal,
      thickness: 0.6,
    });
  }
  return new File([await out.save()], "Coastal field guide.pdf");
}
on("sample", async () => load(await demo()));
// TEST_ENTRY

// In-page text editing
for (const [label, hex] of Object.entries({
  Black: "000000",
  Graphite: "45464d",
  Gray: "888888",
  White: "ffffff",
  Red: "eb3530",
  Orange: "f5820c",
  Yellow: "ffc600",
  Green: "2fa44e",
  Mint: "00b5aa",
  Teal: "006f65",
  Cyan: "1693bc",
  Blue: "096bdf",
  Indigo: "514ab1",
  Purple: "a238b0",
  Pink: "f42767",
  Brown: "926743",
}))
  $("ink").add(new Option(label, "#" + hex));
$("ink").add(new Option("Custom", ""));
$("ink").onchange = () => {
  if (!$("ink").value) return $("color").click();
  $("color").value = $("ink").value;
  layoutBox();
};
$("color").oninput = () => {
  $("ink").value = $("color").value;
  if ($("ink").selectedIndex < 0) $("ink").value = "";
  layoutBox();
};
function layoutBox() {
  if (!editing || !view) return;
  draft.setCustomValidity("");
  let size = clamp(+$("size").value, 6, 96) * scale;
  Object.assign(draft.style, {
    fontSize: size + "px",
    fontWeight: $("bold").checked ? "bold" : "normal",
    color: $("color").value,
    background: $("color").value === "#ffffff" ? "#333" : "white",
    width: "2px",
    height: "2px",
  });
  let w = Math.min(view.width * scale, Math.max(90, draft.scrollWidth + 10)),
    h = Math.min(view.height * scale, Math.max(20, draft.scrollHeight + 2));
  Object.assign(draft.style, {
    width: w + "px",
    height: h + "px",
    left: clamp(point.x * scale, 0, view.width * scale - w) + "px",
    top: clamp(point.y * scale, 0, view.height * scale - h) + "px",
  });
}
draft.oninput = $("size").oninput = $("bold").onchange = layoutBox;
function endEdit() {
  if (autosave.session.rev) autosave.schedule();
  editing = false;
  document.body.classList.remove("editing");
  show("edit", false);
  show("content", false);
  document.body.append(draft);
  paint();
}
on("duplicate", () => {
  if (!draft.value.trim()) return;
  const old = editIndex;
  $("apply").click();
  if (editing) return;
  const m = marks[old < 0 ? marks.length - 1 : old];
  point = { x: m.x + 10, y: m.y + m.h + 6 };
  edit();
  draft.value = m.text;
  $("bold").checked = m.bold;
  layoutBox();
  draft.select();
});
document.addEventListener(
  "pointerdown",
  (e) => {
    if (!editing || e.target.closest("#edit,#content,dialog")) return;
    $("apply").click();
    if (editing) {
      e.preventDefault();
      e.stopPropagation();
    }
  },
  true,
);
$("kind").onchange = () => {
  $("highlight").querySelector("span").textContent = $("kind").value;
  $("shade").value = ["#ffdc41", "#166fde", "#e52e41"][$("kind").selectedIndex];
  if (selected) $("highlight").click();
};
on("back", () => {
  if (previous.length) {
    following.push(page);
    return go(previous.pop(), false);
  }
});
on("forward", () => {
  if (following.length) {
    previous.push(page);
    return go(following.pop(), false);
  }
});
function stepResult(direction) {
  if (tab !== "search") return panel("search");
  const rows = Array.from(list.children);
  if (!rows.length) return;
  const old = rows.findIndex((x) => x.classList.contains("active"));
  rows.forEach((a) => a.classList.remove("active"));
  const hit =
    rows[
      old < 0
        ? direction < 0
          ? rows.length - 1
          : 0
        : (old + direction + rows.length) % rows.length
    ];
  hit.classList.add("active");
  hit.scrollIntoView({ block: "nearest" });
  hit.click();
}
$("query").onkeydown = (e) => {
  if (e.key === "Enter") {
    clearTimeout(wait);
    if (tab !== "search") panel("search");
    else stepResult(e.shiftKey ? -1 : 1);
  } else if (e.key === "Escape") {
    $("query").value = "";
    panel("pages");
    $("query").blur();
  }
};
function closeRef() {
  if (!referencePage) return;
  refToken++;
  referencePage = 0;
  show("ref", false);
  $("reference").classList.remove("active");
  show("aside", refSide);
  $("refCanvas").width = 0;
}
async function imageOf(p, width = 1700) {
  let v = p.getViewport({ scale: 1 }),
    s = Math.min(width / v.width, 2600 / v.height),
    c = el("canvas");
  c.width = v.width * s;
  c.height = v.height * s;
  await p.render({
    canvasContext: c.getContext("2d"),
    viewport: p.getViewport({ scale: s }),
  }).promise;
  return c;
}
async function pin() {
  const id = ++refToken,
    n = page;
  let pdf = await getDocument({ data: await exportPDF([n - 1]) }).promise;
  try {
    const c = await imageOf(await pdf.getPage(1));
    if (id !== refToken) return;
    if (!referencePage) refSide = !$("aside").hidden;
    referencePage = n;
    refZoom = 100;
    show("aside", false);
    show("ref", true);
    $("refTitle").textContent = "Reference · Page " + n;
    $("reference").classList.add("active");
    c.id = "refCanvas";
    $("refCanvas").replaceWith(c);
  } finally {
    await pdf.loadingTask.destroy();
  }
}
on("reference", () => (referencePage ? closeRef() : pin()));
on("refresh", pin);
on("unpin", closeRef);
for (const [id, d] of [
  ["smaller", -25],
  ["bigger", 25],
])
  on(id, () => {
    refZoom = clamp(refZoom + d, 50, 400);
    $("refCanvas").style.width = refZoom + "%";
  });

// Text Lens runs the bundled English model entirely inside a local worker.
async function recognize(canvas) {
  const url = URL.createObjectURL(
    new Blob(
      [
        "self.fetch=async()=>new Response(Uint8Array.from(atob('OCR_LANGUAGE'),c=>c.charCodeAt(0)));\n",
        atob("OCR_ENGINE"),
      ],
      { type: "application/javascript" },
    ),
  );
  let worker;
  try {
    worker = await createWorker("eng", 1, {
      workerPath: url,
      workerBlobURL: false,
      cacheMethod: "none",
      errorHandler: (e) => console.error(e),
    });
    return (await worker.recognize(canvas)).data.text;
  } finally {
    await worker?.terminate();
    URL.revokeObjectURL(url);
  }
}
async function pageText() {
  if (richMode) return getSelection().toString() || documentText();
  if (!doc)
    return (
      text.value.substring(text.selectionStart, text.selectionEnd) || text.value
    );
  if (selected?.toString().trim()) return selected.toString();
  const t = await (await doc.getPage(page)).getTextContent();
  return t.items
    .map((i) => (i.str || "") + (i.hasEOL ? "\n" : " "))
    .join("")
    .trim();
}
let lensToken = 0,
  lensSize = 18;
on("lens", async () => {
  const id = ++lensToken,
    field = $("recognized");
  $("reader").showModal();
  field.value = "Reading page…";
  $("copy").disabled = true;
  $("lensHint").textContent = "Select a passage or copy all";
  try {
    let result = await pageText();
    if (!result) {
      $("lensHint").textContent = "Recognizing English text on this device…";
      result = await recognize(await imageOf(await doc.getPage(page), 2000));
      if (id !== lensToken) return;
      $("lensHint").textContent = "Check recognized text before copying.";
    }
    if (id === lensToken) {
      field.value = result || "No readable text found.";
      $("copy").disabled = !result;
    }
  } catch (e) {
    field.value = "Could not read this page.";
    console.error(e);
  }
});
$("reader").onclose = () => lensToken++;
on("done", () => $("reader").close());
on("copy", async () => {
  let a = $("recognized");
  if (a.selectionStart === a.selectionEnd) a.select();
  try {
    await navigator.clipboard.writeText(
      a.value.slice(a.selectionStart, a.selectionEnd),
    );
    $("lensHint").textContent = "Copied";
  } catch {
    $("lensHint").textContent = "Press Ctrl+C to copy the selected text.";
  }
});
for (let [id, d] of [
  ["less", -2],
  ["larger", 2],
])
  on(id, () => {
    lensSize = clamp(lensSize + d, 12, 44);
    $("recognized").style.fontSize = lensSize + "px";
  });
on("read", async () => {
  const speech = window.speechSynthesis;
  if (!speech) return msg("Speech is unavailable on this device.");
  if (speech.speaking || speech.pending) return speech.cancel();
  const t = await pageText();
  if (!t) return msg("Try Text Lens for a scan.");
  const voice =
    speech
      .getVoices()
      .find(
        (v) =>
          v.localService && v.lang.startsWith(navigator.language.slice(0, 2)),
      ) || speech.getVoices().find((v) => v.localService);
  if (!voice) return msg("No local speech voice is available.");
  const sentence = new SpeechSynthesisUtterance(t);
  sentence.voice = voice;
  speech.speak(sentence);
});
window.speechSynthesis?.getVoices();

// Structural edits keep the original file untouched and remap notes and bookmarks.
function snapshot() {
  return { marks, bytes, pins, page };
}
async function switchSource(target, recordHistory) {
  await autosave.flush();
  const next = await getDocument({
    data: target.bytes.slice(),
    useSystemFonts: true,
    useWasm: false,
  }).promise;
  refToken++;
  closeRef();
  renderId++;
  listId++;
  observer?.disconnect();
  const old = doc;
  recordHistory();
  doc = next;
  bytes = target.bytes;
  pins = target.pins;
  marks = target.marks;
  page = target.page;
  previous = [];
  following = [];
  dirty = true;
  autosave.schedule();
  await old.loadingTask.destroy();
  sync();
  await render();
  await sidebar();
}
async function arrange(action, arg) {
  if (!doc || busy || drawing.busy) return;
  busy = true;
  try {
    const out = await PDFDocument.load(bytes),
      order = out.getPages().map((_, i) => i + 1);
    let dest = page,
      boxes = marks;
    if (action === "rotate") {
      const p = out.getPage(page - 1);
      p.setRotation(degrees((p.getRotation().angle + 90) % 360));
      boxes = marks.map((m) =>
        m.p !== page
          ? m
          : drawingTypes.includes(m.type)
            ? rotateDrawing(m, view.height)
            : {
                ...m,
                x: Math.max(0, view.height - m.y - m.h),
                y: m.x,
                ...(m.type === "highlight" ? { w: m.h, h: m.w } : {}),
              },
      );
    } else if (action === "delete") {
      if (order.length === 1) return msg("Keep at least one page.");
      order.splice(page - 1, 1);
      out.removePage(page - 1);
      dest = Math.min(page, order.length);
    } else if (action === "move") {
      if (!Number.isInteger(arg) || arg < 1 || arg > order.length)
        return msg("Choose a valid page number.");
      if (arg === page) return;
      order.splice(page - 1, 1);
      order.splice(arg - 1, 0, page);
      let p = out.getPage(page - 1);
      out.removePage(page - 1);
      out.insertPage(arg - 1, p);
      dest = arg;
    } else {
      const data = await arg.arrayBuffer();
      let count = 0;
      if (/\.pdf$/i.test(arg.name)) {
        const src = await PDFDocument.load(data);
        for (let p of await out.copyPages(src, src.getPageIndices()))
          out.insertPage(page + count++, p);
      } else {
        let im = await (/png$/i.test(arg.name)
            ? out.embedPng(data)
            : out.embedJpg(data)),
          { width, height } = im.scale(
            Math.min(1, 1000 / Math.max(im.width, im.height)),
          );
        out.insertPage(page, [width, height]).drawImage(im, { width, height });
        count = 1;
      }
      order.splice(page, 0, ...Array(count).fill(0));
      dest = page + 1;
    }
    const map = (n) => order.indexOf(n) + 1;
    const target = {
      bytes: await out.save(),
      page: dest,
      pins: pins.map(map).filter(Boolean),
      marks: boxes.map((m) => ({ ...m, p: map(m.p) })).filter((m) => m.p),
    };
    await switchSource(target, () => {
      undo.push(snapshot());
      if (undo.length > 60) undo.shift();
      redo = [];
    });
    sync();
  } finally {
    busy = false;
  }
}
on("rotate", () => arrange("rotate"));
on("remove", async () => {
  if (await ask("Delete page " + page + "? You can undo this."))
    await arrange("delete");
});
on("move", async () => {
  let n = await ask("Move page to position", String(page));
  if (n) await arrange("move", Number(n));
});
on("insert", () => $("append").click());
$("append").onchange = (e) => {
  let f = e.target.files[0];
  if (f) arrange("insert", f).catch(fail);
  e.target.value = "";
};

// Simple rich text. Keep imported data as text, never insert document HTML.
function documentText() {
  return richMode ? rich.innerText : text.value;
}
for (const [id, key] of [
  ["strong", "bold"],
  ["em", "italic"],
  ["under", "underline"],
]) {
  $(id).onmousedown = (e) => e.preventDefault();
  on(id, () => {
    rich.focus();
    document.execCommand(key);
  });
}
rich.onpaste = (e) => {
  e.preventDefault();
  document.execCommand(
    "insertText",
    false,
    e.clipboardData.getData("text/plain"),
  );
};
rich.ondrop = (e) => {
  e.preventDefault();
};
function readRTF(source) {
  if (!source.startsWith("{\\rtf")) throw Error("Invalid RTF");
  const fragment = document.createDocumentFragment(),
    stack = [],
    decoder = new TextDecoder("windows-1252");
  let state = { uc: 1 },
    skip = 0,
    buffer = "";
  function flush() {
    if (!buffer) return;
    let n = document.createTextNode(buffer);
    for (let key of ["b", "i", "ul"])
      if (state[key]) {
        const wrapper = el(key === "ul" ? "u" : key);
        wrapper.append(n);
        n = wrapper;
      }
    fragment.append(n);
    buffer = "";
  }
  for (const [token, cmd, param, hex] of source.matchAll(
    /\\(?:([a-zA-Z]+)(-?\d+)? ?|'([0-9a-fA-F]{2})|.)|[{}]|[^{}\\\r\n]+/g,
  )) {
    if (token === "{") {
      flush();
      stack.push(state);
      state = { ...state };
      continue;
    }
    if (token === "}") {
      flush();
      state = stack.pop() || { uc: 1 };
      continue;
    }
    if (state.hidden) continue;
    if (
      token === "\\*" ||
      [
        "fonttbl",
        "colortbl",
        "stylesheet",
        "info",
        "pict",
        "object",
        "header",
        "footer",
        "listtable",
        "listoverridetable",
        "fldinst",
        "generator",
        "xmlnstbl",
      ].includes(cmd)
    ) {
      flush();
      state.hidden = true;
      continue;
    }
    if (cmd === "bin") throw Error("Binary RTF attachments are unsupported");
    if (["b", "i", "ul", "ulnone", "plain"].includes(cmd)) {
      flush();
      if (cmd === "plain") state = { uc: state.uc };
      else if (cmd === "ulnone") state.ul = false;
      else state[cmd] = param !== "0";
      continue;
    }
    if (cmd === "uc") {
      state.uc = clamp(+param, 0, 10);
      continue;
    }
    if (cmd === "u") {
      buffer += String.fromCharCode(+param);
      skip = state.uc;
      continue;
    }
    let part = hex
      ? decoder.decode(Uint8Array.of(parseInt(hex, 16)))
      : cmd
        ? {
            par: "\n",
            line: "\n",
            tab: "\t",
            emdash: "—",
            endash: "–",
            bullet: "•",
            lquote: "‘",
            rquote: "’",
            ldblquote: "“",
            rdblquote: "”",
          }[cmd] || ""
        : token.startsWith("\\")
          ? token.slice(1)
          : token;
    buffer += part.slice(skip);
    skip = Math.max(0, skip - part.length);
  }
  flush();
  return fragment;
}
function writeRTF() {
  function serialize(n) {
    if (n.nodeType === 3)
      return n.data.replace(/[\\{}\n\t]|[^ -~]/g, (x) =>
        x === "\n"
          ? "\\par\n"
          : x === "\t"
            ? "\\tab "
            : x.charCodeAt(0) > 126
              ? "\\u" + ((x.charCodeAt(0) << 16) >> 16) + "?"
              : "\\" + x,
      );
    if (n.nodeName === "BR") return "\\line ";
    let contents = [...n.childNodes].map(serialize).join("");
    const key = { B: "b", STRONG: "b", I: "i", EM: "i", U: "ul" }[n.nodeName];
    if (key) return "{\\" + key + " " + contents + "}";
    return (
      (n !== rich && n.previousSibling && ["DIV", "P"].includes(n.nodeName)
        ? "\\par "
        : "") + contents
    );
  }
  return (
    "{\\rtf1\\ansi\\uc1{\\fonttbl{\\f0 Arial;}}\\f0\\fs28 " +
    serialize(rich) +
    "}"
  );
}
on("print", async () => {
  if (busy) return;
  busy = true;
  const area = el("section");
  area.id = "printArea";
  document.body.append(area);
  let job;
  try {
    if (doc) {
      msg("Preparing pages…");
      job = await getDocument({ data: await exportPDF() }).promise;
      const size = Math.min(1700, Math.sqrt(45000000 / job.numPages));
      for (let i = 1; i <= job.numPages; i++)
        area.append(await imageOf(await job.getPage(i), size));
    } else if (richMode)
      area.append(...[...rich.childNodes].map((n) => n.cloneNode(true)));
    else area.textContent = documentText();
    document.body.classList.add("printing");
    window.print();
  } finally {
    document.body.classList.remove("printing");
    area.remove();
    busy = false;
    await job?.loadingTask.destroy();
  }
});
let wheelDelta = 0,
  wheelTime = 0,
  turned = 0;
stage.addEventListener(
  "wheel",
  (e) => {
    if (
      !doc ||
      editing ||
      busy ||
      drawing.busy ||
      drawing.tool ||
      e.ctrlKey ||
      e.metaKey ||
      !e.deltaY
    )
      return;
    const now = performance.now(),
      down = e.deltaY > 0;
    if (now - turned < 450) return;
    if (
      down
        ? stage.scrollTop + stage.clientHeight < stage.scrollHeight - 2
        : stage.scrollTop > 2
    ) {
      wheelDelta = 0;
      return;
    }
    if (now - wheelTime > 250 || Math.sign(wheelDelta) !== Math.sign(e.deltaY))
      wheelDelta = 0;
    wheelTime = now;
    wheelDelta += e.deltaY * (e.deltaMode ? 32 : 1);
    if (
      Math.abs(wheelDelta) < 95 ||
      (down && page === doc.numPages) ||
      (!down && page === 1)
    )
      return;
    wheelDelta = 0;
    turned = now;
    go(page + (down ? 1 : -1))
      .then(() => {
        if (!down) stage.scrollTop = stage.scrollHeight;
      })
      .catch(fail);
  },
  { passive: true },
);

import {
  createDrawing,
  drawingTypes,
  inkPath,
  validDrawing,
  rotateDrawing,
} from "./drawing.js";
import { createAutosave } from "./autosave.js";

function setZoom(percent) {
  const value = Math.min(500, Math.max(25, Math.round(percent))) + "%";
  const old = zoom.querySelector("[data-custom]");
  if (old) old.remove();
  if (![...zoom.options].some((o) => o.value === value)) {
    const o = new Option(value, value);
    o.dataset.custom = "true";
    zoom.add(o);
  }
  zoom.value = value;
}
const drawing = createDrawing({
  zoomAt: (factor, anchor) => {
    setZoom(scale * factor * 100);
    remember();
    render(anchor).catch(fail);
  },
  get: () => ({ paper, view, scale, page, marks, busy }),
  clear: () => arm(false),
  commit: (m, removed) => {
    change();
    if (m) marks.push(m);
    else marks = marks.filter((x) => !removed.has(x));
    // Pen previews become the finished vector paths in place.
    if (!m) update();
    else {
      sync();
      if (tab === "notes") sidebar();
    }
  },
  notify: msg,
});
// IndexedDB keeps shared references within a record. A null source means the
// current document. Limit storage for older page arrangements independently.
function editHistory() {
  const seen = new Set([bytes]);
  let budget = 48 * 1024 * 1024;
  function keep(stack) {
    const result = [];
    for (let i = stack.length - 1; i >= 0; i--) {
      const s = stack[i];
      if (!seen.has(s.bytes)) {
        if (s.bytes.byteLength > budget) break;
        budget -= s.bytes.byteLength;
        seen.add(s.bytes);
      }
      result.unshift({ ...s, bytes: s.bytes === bytes ? null : s.bytes });
    }
    return result;
  }
  return { undo: keep(undo), redo: keep(redo) };
}
function captureDraft() {
  if (mode === "home") return null;
  const pdf = doc,
    source = bytes,
    items = marks,
    content = pdf ? null : richMode ? writeRTF() : text.value;
  const pending = editing
    ? {
        index: editIndex,
        text: draft.value,
        size: $("size").value,
        color: $("color").value,
        bold: $("bold").checked,
        point,
      }
    : null;
  const ext = pdf
    ? "pdf"
    : richMode
      ? "rtf"
      : name.toLowerCase().endsWith(".md")
        ? "md"
        : "txt";
  return {
    source,
    record: {
      name,
      content,
      marks: items,
      edits: pdf ? editHistory() : null,
      position: pdf ? drawing.position() : null,
      pins,
      page,
      zoom: zoom.value,
      pending,
    },
    filename: base() + " - working." + ext,
    ext,
    mime: pdf ? "application/pdf" : richMode ? "application/rtf" : "text/plain",
    exportFile: () => (pdf ? exportPDF(null, source, items, pdf) : content),
  };
}
async function restoreDraft(record, source) {
  if (!source) {
    await load(new File([record.content], record.name), record);
    return;
  }
  await load(
    new File([source], record.name, { type: "application/pdf" }),
    record,
  );
}
const autosave = createAutosave({
  capture: captureDraft,
  restore: restoreDraft,
  confirmDelete: (n) => ask("Delete the local draft of " + n + "?"),
  notify: msg,
});
draft.addEventListener("input", autosave.schedule);
