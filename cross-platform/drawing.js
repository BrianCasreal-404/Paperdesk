import { getStroke } from "perfect-freehand";

const svgNS = "http://www.w3.org/2000/svg";
export const drawingTypes = ["pen", "line", "circle", "rect"];
export function validDrawing(m) {
  return (
    drawingTypes.includes(m.type) &&
    m.size > 0 &&
    m.size <= 100 &&
    Array.isArray(m.points) &&
    m.points.length > 0 &&
    m.points.every(
      (p) =>
        Array.isArray(p) &&
        p.length === 3 &&
        p.every((n) => Number.isFinite(n) && Math.abs(n) < 1e6) &&
        p[2] >= 0 &&
        p[2] <= 1,
    )
  );
}
const round = (x) => Math.round(x * 100) / 100;
const pair = ([x, y]) => round(x) + " " + round(y);
export function inkPath(m, final = true) {
  const points = m.points;
  if (m.type === "pen") {
    const contour = getStroke(points, {
      size: m.size * 1.45,
      thinning: m.pressure ? 0.72 : 0,
      simulatePressure: false,
      smoothing: 0.56,
      streamline: 0.34,
      last: final,
    });
    if (!contour.length) return "";
    return "M " + contour.map(pair).join(" L ") + " Z";
  }
  const [x, y] = points[0],
    [u, v] = points.at(-1);
  if (m.type === "line") return "M " + pair([x, y]) + " L " + pair([u, v]);
  if (m.type === "rect")
    return (
      "M " +
      [
        [x, y],
        [u, y],
        [u, v],
        [x, v],
      ]
        .map(pair)
        .join(" L ") +
      " Z"
    );
  const cx = (x + u) / 2,
    cy = (y + v) / 2,
    r = Math.abs(x - u) / 2,
    k = 0.55228475 * r;
  return (
    "M " +
    pair([cx + r, cy]) +
    [
      [cx + r, cy + k, cx + k, cy + r, cx, cy + r],
      [cx - k, cy + r, cx - r, cy + k, cx - r, cy],
      [cx - r, cy - k, cx - k, cy - r, cx, cy - r],
      [cx + k, cy - r, cx + r, cy - k, cx + r, cy],
    ]
      .map((a) => " C " + a.map(round).join(" "))
      .join("") +
    " Z"
  );
}
export function rotateDrawing(m, height) {
  return { ...m, points: m.points.map(([x, y, p]) => [height - y, x, p]) };
}
function addPath(layer, m) {
  const path = document.createElementNS(svgNS, "path");
  path.setAttribute("fill", m.type === "pen" ? m.color : "none");
  path.setAttribute("stroke", m.type === "pen" ? "none" : m.color);
  path.setAttribute("stroke-width", m.size);
  path.setAttribute("stroke-linecap", "round");
  path.setAttribute("stroke-linejoin", "round");
  layer.append(path);
  return path;
}
export function shapeEndpoint(a, b, type, shift, view) {
  let dx = b[0] - a[0],
    dy = b[1] - a[1];
  if (type === "circle" || (type === "rect" && shift)) {
    const sx = dx < 0 ? -1 : 1,
      sy = dy < 0 ? -1 : 1;
    const side = Math.min(
      Math.max(Math.abs(dx), Math.abs(dy)),
      sx < 0 ? a[0] : view.width - a[0],
      sy < 0 ? a[1] : view.height - a[1],
    );
    dx = side * sx;
    dy = side * sy;
  } else if (type === "line" && shift) {
    const angle =
        (Math.round((Math.atan2(dy, dx) * 4) / Math.PI) * Math.PI) / 4,
      d = Math.hypot(dx, dy);
    dx = Math.cos(angle) * d;
    dy = Math.sin(angle) * d;
    const ratio = Math.min(
      1,
      dx ? (dx > 0 ? view.width - a[0] : -a[0]) / dx : 1,
      dy ? (dy > 0 ? view.height - a[1] : -a[1]) / dy : 1,
    );
    dx *= ratio;
    dy *= ratio;
  }
  return [a[0] + dx, a[1] + dy, 0.5];
}
export function createDrawing({ get, commit, clear, notify }) {
  const $ = (id) => document.getElementById(id);
  let tool = "",
    active = null,
    layer,
    paths = new Map(),
    frame = 0,
    cache = new WeakMap();
  const choices = [...document.querySelectorAll("[data-tool]")];
  const colors = ["#172534", "#1643aa", "#00796b", "#dd3240", "#8537c6"];
  for (const color of colors) {
    const b = document.createElement("button");
    b.style.background = color;
    b.title = color;
    b.onclick = () => {
      $("penColor").value = color;
      selectColor();
    };
    $("inks").append(b);
  }
  function selectColor() {
    [...$("inks").children].forEach((b) =>
      b.classList.toggle("picked", b.title === $("penColor").value),
    );
  }
  selectColor();
  $("penColor").oninput = selectColor;
  $("weight").oninput = () => {
    $("pt").textContent = $("weight").value + " pt";
  };
  function set(name) {
    if (active) finish(null, true);
    tool = name;
    document.body.classList.toggle("drawing", !!tool);
    $("drawBar").hidden = !tool;
    $("draw").classList.toggle("active", !!tool);
    for (const b of choices) {
      b.classList.toggle("active", b.dataset.tool === name);
      b.setAttribute("aria-pressed", b.dataset.tool === name);
    }
    if (tool) {
      clear();
      getSelection().removeAllRanges();
    }
  }
  choices.forEach((b) => (b.onclick = () => set(b.dataset.tool)));
  $("draw").onclick = () => set(tool ? "" : "pen");
  $("drawDone").onclick = () => set("");
  function paint() {
    const { paper, view, marks, page } = get();
    if (!view || !paper.querySelector("#marks")) return;
    if (!layer || layer.parentNode !== paper) {
      layer = document.createElementNS(svgNS, "svg");
      layer.id = "inkLayer";
      paper.append(layer);
      layer.onpointerdown = begin;
      layer.onpointermove = move;
      layer.onpointerup = (e) => finish(e, false);
      layer.onpointercancel = layer.onlostpointercapture = (e) =>
        finish(e, true);
      layer.oncontextmenu = (e) => e.preventDefault();
    }
    layer.setAttribute("viewBox", "0 0 " + view.width + " " + view.height);
    layer.replaceChildren();
    paths.clear();
    for (const m of marks) {
      if (m.p !== page || !drawingTypes.includes(m.type)) continue;
      const path = addPath(layer, m);
      if (!cache.has(m)) cache.set(m, inkPath(m));
      path.setAttribute("d", cache.get(m));
      paths.set(m, path);
    }
  }
  function coords(e) {
    const rect = layer.getBoundingClientRect(),
      { view } = get();
    return [
      Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)) *
        view.width,
      Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height)) *
        view.height,
      e.pointerType === "pen" && e.pressure > 0 ? e.pressure : 0.5,
    ];
  }
  function begin(e) {
    const { page, paper, busy } = get();
    if (
      !tool ||
      busy ||
      page !== +paper.dataset.page ||
      (e.button !== 0 && e.button !== 5) ||
      ($("penOnly").checked && e.pointerType !== "pen")
    )
      return;
    if (active && e.pointerType === "pen" && active.pointer === "touch")
      finish(null, true);
    if (active) return;
    e.preventDefault();
    layer.setPointerCapture(e.pointerId);
    const type = e.button === 5 ? "erase" : tool;
    const m = {
      p: page,
      type,
      x: 0,
      y: 0,
      w: 0,
      h: 0,
      size: +$("weight").value,
      text: "",
      color: $("penColor").value,
      points: [coords(e)],
      pressure: e.pointerType === "pen" && $("pressure").checked,
    };
    active = {
      id: e.pointerId,
      m,
      pointer: e.pointerType,
      removed: new Set(),
      preview: type === "erase" ? null : addPath(layer, m),
    };
    if (type === "erase") erase(m.points[0]);
    else preview();
  }
  function erase([x, y]) {
    const pos = new DOMPoint(x, y),
      tolerance = 8 / get().scale;
    for (const [m, p] of paths) {
      if (active.removed.has(m)) continue;
      const b = p.getBBox(),
        r = tolerance + m.size;
      if (
        x < b.x - r ||
        x > b.x + b.width + r ||
        y < b.y - r ||
        y > b.y + b.height + r
      )
        continue;
      p.setAttribute("stroke-width", m.size + 2 * tolerance);
      const hit =
        p.isPointInStroke(pos) || (m.type === "pen" && p.isPointInFill(pos));
      p.setAttribute("stroke-width", m.size);
      if (hit) {
        active.removed.add(m);
        p.style.visibility = "hidden";
      }
    }
  }
  function preview() {
    frame = 0;
    if (active?.preview)
      active.preview.setAttribute("d", inkPath(active.m, false));
  }
  function move(e) {
    if (!active || active.id !== e.pointerId) return;
    const { m } = active;
    const events = e.getCoalescedEvents?.();
    for (const event of events?.length ? events : [e]) {
      const v = coords(event),
        last = m.points.at(-1);
      if (m.type === "erase") {
        erase(v);
        continue;
      }
      if (m.type === "pen") {
        if (Math.hypot(last[0] - v[0], last[1] - v[1]) * get().scale < 0.45)
          continue;
        if (!event.pressure) v[2] = last[2];
        m.points.push(v);
      } else
        m.points[1] = shapeEndpoint(
          m.points[0],
          v,
          m.type,
          e.shiftKey,
          get().view,
        );
    }
    if (!frame && active.preview) frame = requestAnimationFrame(preview);
  }
  function finish(e, cancel) {
    if (!active || (e && e.pointerId !== active.id)) return;
    if (e && !cancel) move(e);
    const { m, removed } = active;
    active = null;
    cancelAnimationFrame(frame);
    frame = 0;
    if (cancel || m.p !== get().page) return paint();
    if (m.type === "erase") {
      if (removed.size) commit(null, removed);
      else paint();
      return;
    }
    const [a, b] = m.points;
    if (m.type !== "pen" && (!b || Math.hypot(a[0] - b[0], a[1] - b[1]) < 1))
      return paint();
    commit(m);
  }
  return {
    set,
    paint,
    get tool() {
      return tool;
    },
    get busy() {
      return !!active;
    },
  };
}
