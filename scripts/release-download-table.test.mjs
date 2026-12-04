import assert from "node:assert/strict"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { spawnSync } from "node:child_process"
import test from "node:test"
import { fileURLToPath } from "node:url"
import { buildDownloadTable, updateReleaseBody } from "./release-download-table.mjs"

const scriptPath = fileURLToPath(new URL("./release-download-table.mjs", import.meta.url))
const release = { repo: "xkinput/keytao-app", tag: "v2.3.0", version: "2.3.0" }
const prefix = "keytao-app-2.3.0-"
const startMarker = "<!-- keytao-downloads:start -->"
const endMarker = "<!-- keytao-downloads:end -->"

test("renders every v2.3.0 asset in its OS row in download order", () => {
  const expected = [
    ["Windows", ["windows-x64-setup.exe"]],
    ["macOS", ["macos.dmg", "macos-arm64.dmg", "macos-x86_64.dmg"]],
    ["Debian / Ubuntu", ["linux-x64.deb", "linux-arm64.deb"]],
    ["Fedora / openSUSE", ["linux-x64.rpm", "linux-arm64.rpm"]],
    ["Android", ["android-arm64-release.apk", "android-arm-release.apk", "android-x86_64-release.apk"]],
    ["iOS / iPadOS", ["ios-arm64-unsigned.ipa"]],
  ]
  const assets = expected.flatMap(([, suffixes]) => suffixes.map(suffix => prefix + suffix)).reverse()
  const { block, unknownAssets } = buildDownloadTable({ ...release, assets })
  const actualRows = [...block.matchAll(/<tr>\s*<td>([^<]+)<\/td>\s*<td>([\s\S]*?)<\/td>\s*<\/tr>/g)]

  assert.deepEqual(unknownAssets, [])
  assert.ok(block.startsWith(`${startMarker}\n\n**按系统下载：**\n\n<table>`))
  assert.match(block, /<th>系统<\/th><th>下载<\/th>/)
  assert.ok(block.endsWith(`</table>\n\n${endMarker}`))
  assert.deepEqual(actualRows.map(([, os, cell]) => [
    os,
    [...cell.matchAll(/href="([^"]+)"/g)].map(([, href]) => href),
  ]), expected.map(([os, suffixes]) => [
    os,
    suffixes.map(suffix => `https://github.com/xkinput/keytao-app/releases/download/v2.3.0/${prefix}${suffix}`),
  ]))
  assert.match(block, /badge\/%E5%AE%89%E8%A3%85%E5%8C%85-x64-[A-F0-9]{6}\.svg\?logo=data:image\/svg%2Bxml;base64,/)
  assert.match(block, /badge\/DMG-Apple%20%E8%8A%AF%E7%89%87-[A-F0-9]{6}\.svg\?logo=apple/)
  assert.match(block, /badge\/APK-x86__64-[A-F0-9]{6}\.svg\?logo=android/)
})

test("appends after the maintainer notes and is byte-identical on a second run", () => {
  const { block } = buildDownloadTable({ ...release, assets: [`${prefix}macos.dmg`] })
  const body = "## 更新说明\n\n保留原文  \n"
  const updated = updateReleaseBody(body, block)

  assert.equal(updated, `${body}\n${block}\n`)
  assert.equal(updateReleaseBody(updated, block), updated)
})

test("replaces the table in place and preserves notes before and after it", () => {
  const { block } = buildDownloadTable({ ...release, assets: [`${prefix}linux-x64.deb`] })
  const before = "## 更新说明\n\n"
  const after = "\n\n## 兼容性\n保留原文\n"
  const body = `${before}${startMarker}\n旧的表格\n${endMarker}${after}`
  const updated = updateReleaseBody(body, block)

  assert.equal(updated, `${before}${block}${after}`)
  assert.equal(updateReleaseBody(updated, block), updated)
})

test("warns about unknown files and only renders OS rows with matching assets", (t) => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), "keytao-release-downloads-"))
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }))
  const assetsDir = path.join(directory, "assets")
  const bodyFile = path.join(directory, "body.md")
  const known = `${prefix}macos.dmg`
  fs.mkdirSync(assetsDir)
  fs.writeFileSync(bodyFile, "更新说明")
  fs.writeFileSync(path.join(assetsDir, known), "")
  fs.writeFileSync(path.join(assetsDir, "checksums.txt"), "")

  const run = () => spawnSync(process.execPath, [
    scriptPath, release.repo, release.tag, release.version, assetsDir, bodyFile,
  ], { encoding: "utf8" })
  const partial = run()
  assert.equal(partial.status, 0, partial.stderr)
  assert.match(partial.stderr, /Warning: unrecognized release asset "checksums\.txt"/)
  assert.doesNotMatch(partial.stdout, /checksums\.txt/)
  assert.deepEqual([...partial.stdout.matchAll(/<td>([^<\n]+)<\/td>/g)].map(([, os]) => os), ["macOS"])

  fs.unlinkSync(path.join(assetsDir, known))
  const unmatched = run()
  assert.equal(unmatched.status, 1)
  assert.match(unmatched.stderr, /Warning: unrecognized release asset "checksums\.txt"/)
  assert.match(unmatched.stderr, /No release assets match the download table/)
  assert.equal(unmatched.stdout, "")
})

test("automatically selects keytao-exact- asset prefix for exact-v* tags", () => {
  const exactRelease = { repo: "xkinput/keytao-app", tag: "exact-v6.0.0-alpha.1", version: "6.0.0-alpha.1" }
  const asset = "keytao-exact-6.0.0-alpha.1-macos-arm64.dmg"
  const { block, unknownAssets } = buildDownloadTable({ ...exactRelease, assets: [asset] })

  assert.deepEqual(unknownAssets, [])
  assert.match(block, /<td>macOS<\/td>/)
  assert.match(
    block,
    /href="https:\/\/github\.com\/xkinput\/keytao-app\/releases\/download\/exact-v6\.0\.0-alpha\.1\/keytao-exact-6\.0\.0-alpha\.1-macos-arm64\.dmg"/
  )
})
