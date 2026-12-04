#!/usr/bin/env node
import fs from "node:fs"

const exactCargoPath = "exact-app/Cargo.toml"

const explicitVersion = process.argv[2] === "--set" ? process.argv[3] : null

if (process.argv[2] === "--set" && !explicitVersion) {
  throw new Error("Usage: node exact-app/scripts/sync-version.mjs --set <version>")
}

function readExactVersion() {
  const cargoToml = fs.readFileSync(exactCargoPath, "utf8")
  const match = cargoToml.match(
    /^\[workspace\.package\]\s*?\n(?:(?!^\[)[\s\S])*?^version\s*=\s*"([^"]+)"/m
  )
  if (!match) {
    throw new Error("exact-app/Cargo.toml is missing [workspace.package].version")
  }
  return match[1]
}

function writeExactVersion(version) {
  if (!/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(version)) {
    throw new Error(`Unsupported Exact app version: ${version}`)
  }
  const cargoToml = fs.readFileSync(exactCargoPath, "utf8")
  const versionPattern =
    /^(\[workspace\.package\]\s*?\n(?:(?!^\[)[\s\S])*?^version\s*=\s*")[^"]+(")/m
  if (!versionPattern.test(cargoToml)) {
    throw new Error("Failed to update exact-app [workspace.package].version")
  }
  const next = cargoToml.replace(versionPattern, `$1${version}$2`)
  fs.writeFileSync(exactCargoPath, next)
}

if (explicitVersion) {
  writeExactVersion(explicitVersion)
}

const version = readExactVersion()
console.log(`Synced Exact version ${version}`)
