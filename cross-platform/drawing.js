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
// Stable overlapping sections bound the work per input frame, even for long flourishes.
// Both the live preview and the PDF writer use the same outline.
const section = 96;
function contour(m, points) {
  const outline = getStroke(points, {
    size: m.size * 1.45,
    thinning: m.pressure ? 0.72 : 0,
    simulatePressure: false,
    smoothing: m.flow ? 0.25 : 0.56,
    streamline: m.flow ? 0.06 : 0.34,
    last: true,
  });
  return outline.length ? "M " + outline.map(pair).join(" L ") + " Z " : "";
}
export function inkPath(m) {
  const points = m.points;
  if (m.type === "pen") {
    if (!m.flow) return contour(m, points);
    let d = "";
    for (
      let start = 0;
      start < Math.max(points.length - 1, 1);
      start += section
    )
      d += contour(m, points.slice(start, start + section + 1));
    return d;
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
export function createDrawing({ get, commit, clear, zoomAt }) {
  const $ = (id) => document.getElementById(id);
  let tool = "",
    active = null,
    layer,
    paths = new Map(),
    frame = 0,
    cache = new WeakMap();
  const stage = $("stage"),
    sheet = $("sheet");
  let space = false,
    gesture = null,
    lastPen = -Infinity,
    deviceForce = null;
  const fingers = new Map();
  const boxes = new WeakMap();
  function cursor() {
    document.body.classList.toggle(
      "hand",
      !!tool && (tool === "hand" || space),
    );
    document.body.classList.toggle("grabbing", !!gesture);
  }
  function layout() {
    sheet.style.padding = tool
      ? Math.round(stage.clientHeight / 2) +
        "px " +
        Math.round(stage.clientWidth / 2) +
        "px"
      : "";
  }
  function panTo(anchor) {
    const rect = get().paper.getBoundingClientRect();
    stage.scrollLeft += rect.left + anchor.u * rect.width - anchor.x;
    stage.scrollTop += rect.top + anchor.v * rect.height - anchor.y;
  }
  function position(x, y) {
    const s = stage.getBoundingClientRect(),
      r = get().paper.getBoundingClientRect();
    x ??= s.left + stage.clientWidth / 2;
    y ??= s.top + stage.clientHeight / 2;
    return { x, y, u: (x - r.left) / r.width, v: (y - r.top) / r.height };
  }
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
    if (gesture) endGesture(true);
    fingers.clear();
    const changed = !!tool !== !!name;
    const anchor =
      changed && get().view && get().paper.offsetWidth ? position() : null;
    tool = name;
    if (!tool) {
      space = false;
      lastPen = -Infinity;
    }
    cursor();
    document.body.classList.toggle("drawing", !!tool);
    $("drawBar").hidden = !tool;
    if (changed) {
      layout();
      if (anchor) {
        const r = stage.getBoundingClientRect();
        if (tool && $("zoom").value === "fit") {
          anchor.v = 0;
          anchor.y = r.top + 18;
        }
        panTo(anchor);
      }
    }
    $("drawBar").classList.toggle(
      "navigation",
      tool === "hand" || tool === "erase",
    );
    $("toolHint").textContent =
      tool === "hand"
        ? "Drag to move · Pinch to zoom"
        : "Drag across a stroke to erase";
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
  // Pointer Events deliver pressure from active Chromebook pens and Apple Pencil.
  // Some WebKit trackpads additionally send force changes with mouse events.
  stage.addEventListener("webkitmouseforcechanged", (e) => {
    if (tool && Number.isFinite(e.webkitForce))
      deviceForce = Math.min(1, Math.max(0, (e.webkitForce - 1) / 2));
  });
  stage.addEventListener("webkitmouseforcewillbegin", (e) => {
    if (tool) e.preventDefault();
  });
  window.addEventListener(
    "keydown",
    (e) => {
      if (
        !tool ||
        e.code !== "Space" ||
        e.target.closest?.("input,textarea,select,[contenteditable]") ||
        document.querySelector("dialog[open]")
      )
        return;
      space = true;
      e.preventDefault();
      cursor();
    },
    true,
  );
  window.addEventListener("keyup", (e) => {
    if (e.code === "Space") {
      space = false;
      cursor();
    }
  });
  window.addEventListener("blur", () => {
    space = false;
    deviceForce = null;
    fingers.clear();
    if (gesture) endGesture(true);
    if (active) finish(null, false);
    cursor();
  });
  function center() {
    const [a, b] = [...fingers.values()];
    if (!b) return { ...a, d: 0 };
    return {
      x: (a.x + b.x) / 2,
      y: (a.y + b.y) / 2,
      d: Math.max(1, Math.hypot(a.x - b.x, a.y - b.y)),
    };
  }
  function endGesture(cancel) {
    const g = gesture;
    gesture = null;
    cursor();
    if (!g) return;
    get().paper.style.transform = "";
    if (!cancel && g.factor !== 1) zoomAt(g.factor, g.anchor);
    else panTo(g.anchor);
  }
  function capture(e, element) {
    if (e.isTrusted) element.setPointerCapture(e.pointerId);
    e.preventDefault();
  }
  stage.addEventListener(
    "pointerdown",
    (e) => {
      if (!tool || get().busy) return;
      const touch = e.pointerType === "touch";
      if (e.pointerType === "pen") {
        if (gesture) {
          endGesture(true);
          fingers.clear();
        }
        lastPen = performance.now();
      }
      if (touch && active?.pointer === "pen") {
        e.preventDefault();
        return;
      }
      if (touch) fingers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      const multi = touch && fingers.size >= 2;
      if (
        !multi &&
        tool !== "hand" &&
        !space &&
        e.button !== 1 &&
        !(
          touch &&
          ($("penOnly").checked ||
            performance.now() - lastPen < 8000 ||
            !layer.contains(e.target))
        )
      )
        return;
      if (active?.pointer === "touch" && multi) finish(null, true);
      if (active) return;
      capture(e, stage);
      e.stopPropagation();
      if (gesture && gesture.factor !== 1) return;
      const p = touch ? center() : { x: e.clientX, y: e.clientY, d: 0 };
      gesture = {
        id: e.pointerId,
        touch,
        anchor: position(p.x, p.y),
        d: p.d,
        factor: 1,
      };
      cursor();
    },
    true,
  );
  stage.addEventListener(
    "pointermove",
    (e) => {
      if (fingers.has(e.pointerId))
        fingers.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (
        !gesture ||
        !(gesture.touch ? fingers.has(e.pointerId) : gesture.id === e.pointerId)
      )
        return;
      const p = gesture.touch ? center() : { x: e.clientX, y: e.clientY };
      const { anchor, d } = gesture;
      anchor.x = p.x;
      anchor.y = p.y;
      if (d && p.d) {
        const { scale, paper } = get();
        gesture.factor = Math.max(0.25, Math.min(5, (scale * p.d) / d)) / scale;
        paper.style.transform = "scale(" + gesture.factor + ")";
      }
      panTo(anchor);
      e.preventDefault();
    },
    true,
  );
  function release(e) {
    if (!gesture) {
      fingers.delete(e.pointerId);
      return;
    }
    const involved = gesture.touch
      ? fingers.has(e.pointerId)
      : gesture.id === e.pointerId;
    fingers.delete(e.pointerId);
    if (!involved) return;
    endGesture(e.type === "pointercancel");
    fingers.clear();
  }
  for (const type of ["pointerup", "pointercancel", "lostpointercapture"])
    stage.addEventListener(type, release, true);
  function coords(e, rect, view) {
    let p = 0.5;
    if (e.pointerType === "mouse" && deviceForce != null) p = deviceForce;
    else if (e.pointerType !== "touch" && e.pressure > 0)
      p = Math.min(1, e.pressure);
    return [
      Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)) *
        view.width,
      Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height)) *
        view.height,
      p,
    ];
  }
  function begin(e) {
    const { page, paper, busy, view } = get();
    if (
      !tool ||
      busy ||
      gesture ||
      page !== +paper.dataset.page ||
      (e.button !== 0 && e.button !== 5) ||
      ($("penOnly").checked && e.pointerType !== "pen")
    )
      return;

    if (active && e.pointerType === "pen" && active.pointer === "touch")
      finish(null, true);
    if (active) return;
    capture(e, layer);
    const rect = layer.getBoundingClientRect();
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
      flow: true,
      points: [coords(e, rect, view)],
      pressure: e.pointerType !== "touch" && $("pressure").checked,
    };
    active = {
      id: e.pointerId,
      offset: 0,
      frozen: [],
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
      const b = boxes.get(p) || p.getBBox(),
        r = tolerance + m.size;
      boxes.set(p, b);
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
    if (!active?.preview) return;
    const { m, preview, frozen } = active;
    if (m.type !== "pen") {
      preview.setAttribute("d", inkPath(m));
      return;
    }
    while (m.points.length > active.offset + section + 1) {
      const chunk = addPath(layer, m);
      chunk.setAttribute(
        "d",
        contour(m, m.points.slice(active.offset, active.offset + section + 1)),
      );
      frozen.push(chunk);
      active.offset += section;
    }
    preview.setAttribute("d", contour(m, m.points.slice(active.offset)));
  }
  function move(e) {
    if (!active || active.id !== e.pointerId) return;
    const { m } = active,
      { scale, view } = get(),
      rect = layer.getBoundingClientRect();
    const events = e.getCoalescedEvents?.();
    for (const event of events?.length ? events : [e]) {
      const v = coords(event, rect, view),
        last = m.points.at(-1);
      if (m.type === "erase") {
        const distance = Math.hypot(v[0] - last[0], v[1] - last[1]) * scale;
        const steps = Math.min(200, Math.max(1, Math.ceil(distance / 6)));
        for (let i = 1; i <= steps; i++)
          erase([
            last[0] + ((v[0] - last[0]) * i) / steps,
            last[1] + ((v[1] - last[1]) * i) / steps,
          ]);
        m.points[0] = v;
        continue;
      }
      if (m.type === "pen") {
        if (Math.hypot(last[0] - v[0], last[1] - v[1]) * scale < 0.32) continue;
        if (!event.pressure && deviceForce == null) v[2] = last[2];
        m.points.push(v);
      } else
        m.points[1] = shapeEndpoint(m.points[0], v, m.type, e.shiftKey, view);
    }
    if (!frame && active.preview) frame = requestAnimationFrame(preview);
  }
  function finish(e, cancel) {
    if (!active || (e && e.pointerId !== active.id)) return;
    if (e && !cancel) move(e);
    const { m, removed, preview: path, frozen, pointer } = active;
    if (pointer === "pen") lastPen = performance.now();
    deviceForce = null;
    cancelAnimationFrame(frame);
    frame = 0;
    if (!cancel && path) preview();
    active = null;
    const [a, b] = m.points;
    if (
      cancel ||
      m.p !== get().page ||
      (path &&
        m.type !== "pen" &&
        (!b || Math.hypot(a[0] - b[0], a[1] - b[1]) < 1))
    ) {
      frozen.forEach((p) => p.remove());
      path?.remove();
      for (const old of removed) paths.get(old).style.visibility = "";
      return;
    }
    if (!path) {
      for (const old of removed) {
        paths.get(old).remove();
        paths.delete(old);
      }
      if (removed.size) commit(null, removed);
      return;
    }
    if (frozen.length) {
      const d = [...frozen, path].map((p) => p.getAttribute("d")).join("");
      frozen.forEach((p) => p.remove());
      path.setAttribute("d", d);
    }
    cache.set(m, path.getAttribute("d"));
    paths.set(m, path);
    commit(m);
  }
  return {
    set,
    path(m) {
      if (!cache.has(m)) cache.set(m, inkPath(m));
      return cache.get(m);
    },
    paint,
    position,
    panTo,
    layout,
    get tool() {
      return tool;
    },
    get busy() {
      return !!active || !!gesture;
    },
  };
}
