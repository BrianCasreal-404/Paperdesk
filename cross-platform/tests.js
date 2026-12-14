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
  $("penOnly").checked = true;
  stroke("pen", [50, 60], [140, 60], 0.5, "touch");
  check(!marks.length, "ignore palm");
  $("penOnly").checked = false;
  stroke("pen", [50, 60], [140, 60], 0.15);
  stroke("pen", [50, 80], [140, 80], 0.93);
  check(
    layer.children[1].getBBox().height >
      layer.children[0].getBBox().height * 1.6,
    "pressure width",
  );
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
  check(view.rotation === 90, "rotate");
  await travel(undo, redo);
  check(view.rotation === 0, "undo rotation");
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
    "PASS draw pressure palm eraser circle line rectangle ink-PDF autosave recovery disk conflict RTF Word welcome split move insert delete undo rotation search OCR project markdown switch  PDF rendering selection highlight add undo redo navigation extract re-open rotation 90 180 270";
})().catch((e) => {
  dirty = false;
  document.body.textContent = "FAIL " + (e.stack || String(e));
});
