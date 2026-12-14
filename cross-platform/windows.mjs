import { downloadArtifact } from "@electron/get";
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";
import "./build.mjs";
const require = createRequire(import.meta.url);
const version = require("./node_modules/electron/package.json").version;
const path = await downloadArtifact({
  version,
  artifactName: "electron",
  platform: "win32",
  arch: "x64",
  checksums: require("./node_modules/electron/checksums.json"),
});
execFileSync(
  process.platform === "win32" ? "python" : "python3",
  ["package_windows.py", path],
  { stdio: "inherit" },
);
