window.requestAnimationFrame = (fn) =>
  setTimeout(() => fn(performance.now()), 10);
(async () => {
  const pulse = setInterval(() => {
    for (let i = 0; i < 4000; i++) window.testClock = Math.sqrt(i);
  }, 5);
  const check = (v, label) => {
    if (!v) throw Error(label);
    console.log("PASS", label);
  };
  await load(await demo());
  await go(1);
  check(
    doc.numPages === 3 && paper.querySelectorAll("span").length > 4,
    "text layer",
  );
  drawing.set("pen");
  const layer = $("inkLayer");
  // Synthetic browser events have no OS capture target.
  layer.setPointerCapture = () => {};
  function stroke(
    tool,
    start,
    end,
    pressure = 0.5,
    kind = "pen",
    shift = false,
  ) {
    drawing.set(tool);
    const bounds = layer.getBoundingClientRect();
    const send = (event, x, y, p) =>
      layer.dispatchEvent(
        new PointerEvent(event, {
          pointerType: kind,
          pointerId: 21,
          button: 0,
          buttons: 1,
          clientX: bounds.left + x * scale,
          clientY: bounds.top + y * scale,
          pressure: p,
          shiftKey: shift,
          bubbles: true,
        }),
      );
    send("pointerdown", ...start, pressure);
    for (let i = 1; i < 15; i++)
      send(
        "pointermove",
        start[0] + (i * (end[0] - start[0])) / 15,
        start[1] + (i * (end[1] - start[1])) / 15,
        pressure,
      );
    send("pointerup", ...end, 0);
  }
  const pointer = (target, type, id, x, y, device = "touch", pressure = 0.5) =>
    target.dispatchEvent(
      new PointerEvent("pointer" + type, {
        pointerId: id,
        pointerType: device,
        clientX: x,
        clientY: y,
        button: 0,
        buttons: 1,
        pressure,
        bubbles: true,
        cancelable: true,
      }),
    );
  check(
    document.querySelectorAll("#drawBar [data-tool] svg").length === 6,
    "icon buttons",
  );
  const startLeft = stage.scrollLeft,
    startTop = stage.scrollTop;
  drawing.set("hand");
  pointer(layer, "down", 5, 380, 320, "mouse");
  pointer(layer, "move", 5, 310, 270, "mouse");
  pointer(layer, "up", 5, 310, 270, "mouse");
  check(
    stage.scrollLeft > startLeft + 60 &&
      stage.scrollTop > startTop + 40 &&
      !marks.length,
    "hand pan",
  );
  drawing.set("pen");
  document.body.dispatchEvent(
    new KeyboardEvent("keydown", { code: "Space", key: " ", bubbles: true }),
  );
  pointer(layer, "down", 6, 310, 270, "mouse");
  pointer(layer, "move", 6, 380, 320, "mouse");
  pointer(layer, "up", 6, 380, 320, "mouse");
  document.body.dispatchEvent(
    new KeyboardEvent("keyup", { code: "Space", key: " ", bubbles: true }),
  );
  check(
    Math.abs(stage.scrollLeft - startLeft) < 2 && !marks.length,
    "space drag",
  );
  pointer(layer, "down", 31, 350, 200);
  pointer(layer, "down", 32, 450, 200);
  pointer(layer, "move", 31, 380, 255);
  pointer(layer, "move", 32, 480, 255);
  pointer(layer, "up", 31, 380, 255);
  pointer(layer, "up", 32, 480, 255);
  check(
    !drawing.busy && !marks.length && stage.scrollTop < startTop - 40,
    "two finger pan cancels initial touch",
  );
  $("penOnly").checked = true;
  stroke("pen", [50, 60], [140, 60], 0.5, "touch");
  check(!marks.length, "ignore palm");
  $("penOnly").checked = false;
  stroke("pen", [50, 60], [140, 60], 0.15);
  const firstPath = layer.firstChild;
  stroke("pen", [50, 80], [140, 80], 0.93);
  check(
    layer.children[1].getBBox().height >
      layer.children[0].getBBox().height * 1.6,
    "pressure width",
  );
  check(layer.firstChild === firstPath, "preserve existing paths on pen up");
  stroke("line", [50, 100], [180, 105], 0.5, "mouse", true);
  check(
    Math.abs(marks[2].points[0][1] - marks[2].points[1][1]) < 0.01,
    "line snap",
  );
  stroke("circle", [90, 140], [160, 190]);
  const b = layer.lastChild.getBBox();
  check(Math.abs(b.width - b.height) < 0.1, "circle geometry");
  stroke("rect", [200, 100], [320, 170]);
  check(layer.children.length === 5, "rectangle");
  stroke("erase", [200, 100], [202, 100]);
  check(marks.length === 4, "erase");
  travel(undo, redo);
  check(marks.length === 5, "undo eraser");
  const inkPDF = await exportPDF();
  const inkReader = await getDocument({ data: inkPDF }).promise;
  const rendered = await imageOf(await inkReader.getPage(1), 1120);
  const pix = rendered.getContext("2d").getImageData(395, 208, 12, 80).data;
  check(
    pix.some((n, i) => i % 4 === 0 && n < 80 && pix[i + 2] > 130),
    "ink PDF pixels",
  );
  await inkReader.loadingTask.destroy();
  drawing.set("");
  await autosave.flush();
  check(autosave.safe, "draft transaction");
  await load();
  check($("localList").children.length > 0, "home lists draft");
  await $("localList").querySelector(".resume").onclick();
  check(
    marks.length === 5 && marks[1].points[0][2] > 0.8,
    "reopen real IndexedDB draft",
  );
  check(undo.length === 5 && redo.length === 1, "recover both history stacks");
  await travel(redo, undo);
  check(marks.length === 4, "redo recovered erase");
  await travel(undo, redo);
  check(marks.length === 5, "undo recovered erase");
  drawing.set("pen");
  const ink = $("inkLayer");
  const box = ink.getBoundingClientRect();
  const longPoint = (type, i) =>
    pointer(
      ink,
      type,
      23,
      box.left + 50 + i * 0.8,
      box.top + 130 + Math.sin(i / 11) * 12,
      "pen",
      0.1 + (0.8 * i) / 320,
    );
  longPoint("down", 0);
  for (let i = 1; i < 320; i++) {
    longPoint("move", i);
    if (i % 99 === 0) await new Promise((resolve) => setTimeout(resolve, 18));
  }
  longPoint("up", 320);
  check(
    ink.lastChild.getAttribute("d") === inkPath(marks.at(-1)) &&
      marks.at(-1).points.length > 280,
    "consistent long stroke",
  );
  check(!redo.length, "new stroke clears future edits");
  drawing.set("hand");
  const prior = scale;
  pointer(ink, "down", 42, 410, 240);
  pointer(ink, "down", 43, 510, 240);
  pointer(ink, "move", 43, 570, 240);
  pointer(ink, "up", 42, 410, 240);
  pointer(ink, "up", 43, 570, 240);
  await render();
  check(
    scale > prior * 1.45 && !drawing.busy,
    "pinch zoom " + scale + " vs " + prior + " " + zoom.value,
  );
  drawing.set("");
  zoom.value = "fit";
  await render();
  if (navigator.storage?.getDirectory && location.protocol !== "file:") {
    const dir = await navigator.storage.getDirectory();
    const tmp = crypto.randomUUID() + ".pdf";
    const handle = await dir.getFileHandle(tmp, { create: true });
    try {
      const file = await handle.getFile();
      autosave.session.link = {
        handle,
        time: file.lastModified,
        size: file.size,
      };
      autosave.schedule();
      await new Promise((resolve) => setTimeout(resolve, 1000));
      await autosave.flush();
      check(
        (await (await handle.getFile()).slice(0, 5).text()) === "%PDF-",
        "scheduled PDF write to temporary file",
      );
    } finally {
      autosave.session.link = null;
      await dir.removeEntry(tmp);
    }
  }
  let writes = 0,
    savedData,
    stamp = 0;
  autosave.session.link = {
    time: 0,
    size: 0,
    handle: {
      getFile: async () => ({ lastModified: stamp, size: 0 }),
      createWritable: async () => ({
        write: async (d) => (savedData = d),
        close: async () => {
          writes++;
          stamp++;
        },
      }),
    },
  };
  autosave.schedule();
  autosave.schedule();
  await autosave.flush();
  check(writes === 1 && savedData.length > 1000, "coalesced autosave");
  stamp++;
  autosave.schedule();
  await autosave.flush();
  check(writes === 1 && !autosave.session.link, "external edit guard");
  dirty = false;
  await load(await demo());
  await go(1);
  let s = paper.querySelector(".textLayer span"),
    r = new Range();
  r.selectNodeContents(s);
  selected = r;
  $("highlight").click();
  check(marks.length > 0, "highlight");
  point = { x: 55, y: 600 };
  edit();
  $("content").value = "My notes";
  $("apply").click();
  check(marks.at(-1).text === "My notes", "add");
  $("undo").click();
  check(!marks.some((m) => m.type === "note"), "undo");
  $("redo").click();
  await go(2);
  check(page === 2, "next");
  let data = await exportPDF([0, 2]),
    re = await getDocument({ data }).promise;
  check(re.numPages === 2, "extract");
  let tc = await (await re.getPage(1)).getTextContent();
  check(
    tc.items.some((i) => i.str === "My notes"),
    "export",
  );
  dirty = false;
  for (let angle of [90, 180, 270]) {
    let rot = await PDFDocument.load(await (await demo()).arrayBuffer());
    rot.getPage(0).setRotation(degrees(angle));
    await load(new File([await rot.save()], "rotation.pdf"));
    marks = [
      {
        p: 1,
        x: 45,
        y: 80,
        text: "Rotated",
        color: "#006f65",
        type: "note",
        size: 16,
        w: 60,
        h: 20,
      },
    ];
    let out = await getDocument({ data: await exportPDF() }).promise,
      pg = await out.getPage(1),
      item = (await pg.getTextContent()).items.find((i) => i.str === "Rotated"),
      pos = pg
        .getViewport({ scale: 1 })
        .convertToViewportPoint(...item.transform.slice(4));
    check(
      Math.abs(pos[0] - 45) < 1 && Math.abs(pos[1] - 95.2) < 1,
      "rotation " + angle,
    );
  }
  const note = marks[0];
  let encoded = "";
  for (let i = 0; i < bytes.length; i += 32768)
    encoded += String.fromCharCode(...bytes.subarray(i, i + 32768));
  await load(
    new File(
      [
        JSON.stringify({
          pdf: btoa(encoded),
          version: 1,
          page: 1,
          pins: [1],
          notes: marks,
        }),
      ],
      "case.paperdesk",
    ),
  );
  check(marks[0].text === note.text && pins.includes(1), "project");
  await load(new File(["Field notes"], "test.md"));
  check(text.value === "Field notes" && mode === "text", "text");
  await load(await demo());
  await go(1);
  check(doc.numPages === 3, "reopen");
  await go(1);
  await pin();
  check(referencePage === 1 && $("refCanvas").width > 0, "pin");
  await go(2);
  check(referencePage === 1, "reference remains");
  closeRef();
  pins = [2];
  await arrange("move", 1);
  check(
    page === 1 &&
      pins[0] === 1 &&
      (await pageText()).includes("Between the tides"),
    "page move",
  );
  await arrange("insert", await demo());
  check(doc.numPages === 6 && page === 2, "insert");
  await arrange("delete");
  check(doc.numPages === 5, "delete");
  await travel(undo, redo);
  check(doc.numPages === 6, "undo page change");
  await arrange("rotate");
  check(
    view.rotation === 90,
    "rotate " +
      view.rotation +
      " page " +
      page +
      " pdf " +
      (await doc.getPage(page)).rotate +
      " busy " +
      busy +
      " " +
      drawing.busy,
  );
  await travel(undo, redo);
  check(view.rotation === 0, "undo rotation");
  await autosave.flush();
  await load();
  await $("localList").querySelector(".resume").onclick();
  await travel(redo, undo);
  check(view.rotation === 90, "redo rotation from draft");
  await travel(undo, redo);
  check(view.rotation === 0, "undo rotation from draft");
  await sidebar();
  $("query").value = "moon";
  tab = "search";
  show("aside", true);
  await sidebar();
  check(list.children.length > 0, "search");
  $("query").value = "";
  tab = "pages";
  const canvas = el("canvas");
  canvas.width = 1200;
  canvas.height = 230;
  const ctx = canvas.getContext("2d");
  ctx.fillStyle = "white";
  ctx.fillRect(0, 0, 1200, 230);
  ctx.fillStyle = "black";
  ctx.font = "64px Arial";
  ctx.fillText("Paperdesk reads this page", 100, 120);
  const keepAlive = setInterval(() => {
    for (let i = 0; i < 5000; i++) window.testClock = Math.sqrt(i);
  }, 5);
  const result = await recognize(canvas);
  clearInterval(keepAlive);
  check(result.toLowerCase().includes("reads this page"), "OCR " + result);
  dirty = false;
  await load(new File(["{\\rtf1 Hello {\\b World} \\u233?}"], "demo.rtf"));
  check(
    richMode &&
      rich.querySelector("b")?.textContent === "World" &&
      rich.innerText.includes("é"),
    "rtf",
  );
  check(readRTF(writeRTF()).textContent === "Hello World é", "rtf roundtrip");
  const { zipSync, strToU8 } = await import("fflate");
  const word = zipSync({
    "word/document.xml": strToU8(
      '<w:document xmlns:w="urn:word"><w:body><w:p><w:r><w:t>Hello document</w:t></w:r></w:p></w:body></w:document>',
    ),
  });
  await load(new File([word], "test.docx"));
  check(richMode && rich.innerText.includes("Hello document"), "Word");
  await load(new File(["empty"], "note.txt"));
  check(!richMode && !doc, "switch text");
  await load();
  check(!$("home").hidden && $("header").hidden, "welcome");
  clearInterval(pulse);
  document.body.textContent =
    "PASS draw icons hand space two-finger-pan pinch long-stroke restored-history pressure palm eraser circle line rectangle ink-PDF autosave recovery disk conflict RTF Word welcome split move insert delete undo rotation search OCR project markdown switch  PDF rendering selection highlight add undo redo navigation extract re-open rotation 90 180 270";
})().catch((e) => {
  dirty = false;
  document.body.textContent = "FAIL " + (e.stack || String(e));
});
