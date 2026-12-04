#!/usr/bin/env bun
import { copyFileSync, existsSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const scriptDir = dirname(fileURLToPath(import.meta.url));
const exactAppDir = resolve(scriptDir, "..");
const exactRoot = resolve(exactAppDir, "..", "third_party", "exact");

const { buildBake, contractLast, developmentBuildEnv, HOST_DEV, resolveApp } = await import(
  resolve(exactRoot, "scripts", "app.mjs")
);
const { appleProduction, deploymentTargets } = await import(
  resolve(exactRoot, "host", "apple", "link.mjs")
);

const args = process.argv.slice(2);
let rustTarget = null;
let release = false;
let outDir = null;

for (let i = 0; i < args.length; i += 1) {
  const arg = args[i];
  if (arg === "--target") {
    rustTarget = args[++i];
  } else if (arg === "--release") {
    release = true;
  } else if (arg === "--out-dir") {
    outDir = args[++i];
  } else {
    console.error(`Unknown argument: ${arg}`);
    process.exit(2);
  }
}

if (!rustTarget) {
  console.error("Usage: bun exact-app/scripts/bake-macos-target.mjs --target <triple> [--release] [--out-dir <dir>]");
  process.exit(2);
}

process.chdir(exactAppDir);
const app = resolveApp(exactAppDir);
const targets = deploymentTargets(app);
const { profile: productionProfile } = appleProduction(app, "macos", release ? ["--release"] : []);
const profile = release ? productionProfile : HOST_DEV;

const env = {
  ...developmentBuildEnv(),
  EXACT_UPDATE_TRUST: release ? "production" : "development",
  EXACT_APPLE_LINK: release ? "plan" : "all",
  EXACT_FEEDBACK: process.env.EXACT_FEEDBACK ?? "0",
  MACOSX_DEPLOYMENT_TARGET: targets.macos,
  // Preserve librime/cc env vars for cross-compiling keytao-app-core / librime-sys.
  RIME_INCLUDE_DIR: process.env.RIME_INCLUDE_DIR ?? "",
  RIME_LIB_DIR: process.env.RIME_LIB_DIR ?? "",
  BINDGEN_EXTRA_CLANG_ARGS: process.env.BINDGEN_EXTRA_CLANG_ARGS ?? "",
};
if (!release) {
  env.CARGO_INCREMENTAL = "1";
}

const receipt = contractLast(() =>
  buildBake(app, "macos", rustTarget, {
    env,
    profile,
    link: false,
  }),
);

const crate = app.crate("macos");
const archiveName = `lib${crate.replace(/-/g, "_")}.a`;
const builtArchive = resolve(app.target, rustTarget, profile, archiveName);
if (!existsSync(builtArchive)) {
  const fallback = receipt.products?.find((p) => p.path?.endsWith(archiveName))?.path;
  if (!fallback || !existsSync(fallback)) {
    throw new Error(`Baked archive missing for ${rustTarget}: ${builtArchive}`);
  }
}

const destDir = outDir ? resolve(outDir) : resolve(exactAppDir, "build", "embed", rustTarget, profile);
mkdirSync(destDir, { recursive: true });
const destArchive = resolve(destDir, archiveName);
copyFileSync(builtArchive, destArchive);
if (receipt.compat) {
  writeFileSync(resolve(destDir, "compat.json"), JSON.stringify(receipt.compat, null, 2) + "\n");
}

console.log(JSON.stringify({ path: destDir, archive: destArchive, target: rustTarget, profile }));
