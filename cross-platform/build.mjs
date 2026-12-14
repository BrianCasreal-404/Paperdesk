import { build } from "esbuild";
import fs from "node:fs";
const engine = Buffer.concat([
  fs.readFileSync("node_modules/tesseract.js-core/tesseract-core-lstm.wasm.js"),
  Buffer.from("\n;self.TesseractCore=TesseractCore;\n"),
  fs.readFileSync("node_modules/tesseract.js/dist/worker.min.js"),
]).toString("base64");
const language = fs.readFileSync(
  "node_modules/@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz",
  "base64",
);
const template = fs
  .readFileSync("index.html", "utf8")
  .replaceAll("ICON_DATA", fs.readFileSync("icon.png", "base64"));
function embed(code) {
  return code.replace("OCR_ENGINE", engine).replace("OCR_LANGUAGE", language);
}
let r = await build({
  entryPoints: ["app.js"],
  bundle: true,
  write: false,
  minify: true,
  format: "iife",
  target: "es2023",
  legalComments: "inline",
  define: { "import.meta.url": "location.href" },
});
let notices = [
  "pdfjs-dist/LICENSE",
  "pdf-lib/LICENSE.md",
  "perfect-freehand/LICENSE",
  "lucide/LICENSE",
  "fflate/LICENSE",
  "tesseract.js/LICENSE.md",
  "tesseract.js-core/LICENSE",
  "tesseract.js/dist/worker.min.js.LICENSE.txt",
]
  .filter((f) => fs.existsSync("node_modules/" + f))
  .map((f) => f + "\n" + fs.readFileSync("node_modules/" + f, "utf8"))
  .join("\n");
fs.writeFileSync(
  "Paperdesk.html",
  template.replace("/*APP*/", () =>
    embed(r.outputFiles[0].text).replace(/<\/script/gi, "<\\/script"),
  ) +
    "\n<!--" +
    notices.replaceAll("--", "–") +
    "-->",
);
if (process.argv.includes("--test")) {
  const source =
    fs.readFileSync("app.js", "utf8") +
    "\n;" +
    fs.readFileSync("tests.js", "utf8");
  const test = await build({
    stdin: { contents: source, resolveDir: process.cwd() },
    bundle: true,
    write: false,
    minify: true,
    format: "iife",
    target: "es2023",
    define: { "import.meta.url": "location.href" },
  });
  fs.writeFileSync(
    "test.html",
    template.replace("/*APP*/", () =>
      embed(test.outputFiles[0].text).replace(/<\/script/gi, "<\\/script"),
    ),
  );
}
