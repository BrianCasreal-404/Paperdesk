window.requestAnimationFrame = (fn) =>
  setTimeout(() => fn(performance.now()), 10);
(async () => {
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
  document.body.textContent =
    "PASS RTF Word welcome split move insert delete undo rotation search OCR project markdown switch  PDF rendering selection highlight add undo redo navigation extract re-open rotation 90 180 270";
})().catch((e) => {
  dirty = false;
  document.body.textContent = "FAIL " + e.stack;
});
