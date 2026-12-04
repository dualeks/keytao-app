import fs from "node:fs"
import { pathToFileURL } from "node:url"

const startMarker = "<!-- keytao-downloads:start -->"
const endMarker = "<!-- keytao-downloads:end -->"
const windowsLogo = "data:image/svg%2Bxml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI+PHBhdGggZmlsbD0iI2ZmZiIgZD0iTTAgMGgxMS40djExLjRIMHptMTIuNiAwSDI0djExLjRIMTIuNnpNMCAxMi42aDExLjRWMjRIMHptMTIuNiAwSDI0VjI0SDEyLjZ6Ii8%2BPC9zdmc%2B"

const rows = [
  ["Windows", windowsLogo, "安装包", [
    ["windows-x64-setup.exe", "x64", "0078D4"],
  ]],
  ["macOS", "apple", "DMG", [
    ["macos.dmg", "通用", "30343B"],
    ["macos-arm64.dmg", "Apple 芯片", "565FC4"],
    ["macos-x86_64.dmg", "Intel", "4C718A"],
  ]],
  ["Debian / Ubuntu", "debian", "DEB", [
    ["linux-x64.deb", "x64", "A80030"],
    ["linux-arm64.deb", "ARM64", "C2410C"],
  ]],
  ["Fedora / openSUSE", "fedora", "RPM", [
    ["linux-x64.rpm", "x64", "294172"],
    ["linux-arm64.rpm", "ARM64", "376C8B"],
  ]],
  ["Android", "android", "APK", [
    ["android-arm64-release.apk", "ARM64", "176B42"],
    ["android-arm-release.apk", "ARMv7", "2D7331"],
    ["android-x86_64-release.apk", "x86_64", "006C67"],
  ]],
  ["iOS / iPadOS", "apple", "IPA", [
    ["ios-arm64-unsigned.ipa", "未签名", "754C9C"],
  ]],
]

function badgeText(text) {
  return encodeURIComponent(text.replaceAll("-", "--").replaceAll("_", "__"))
}

export function assetPrefixForTag(tag) {
  return tag.startsWith("exact-v") ? "keytao-exact-" : "keytao-app-"
}

export function buildDownloadTable({ repo, tag, version, assets, assetPrefix = assetPrefixForTag(tag) }) {
  const unknownAssets = new Set(assets)
  const repoPath = repo.split("/").map(encodeURIComponent).join("/")
  const downloadUrl = `https://github.com/${repoPath}/releases/download/${encodeURIComponent(tag)}`
  const tableRows = []

  for (const [os, logo, label, variants] of rows) {
    const badges = []
    for (const [suffix, message, color] of variants) {
      const asset = `${assetPrefix}${version}-${suffix}`
      if (!unknownAssets.delete(asset)) continue

      const href = `${downloadUrl}/${encodeURIComponent(asset)}`
      const src = `https://img.shields.io/badge/${badgeText(label)}-${badgeText(message)}-${color}.svg?logo=${logo}`
      badges.push(`<a href="${href}"><img src="${src}" alt="${label} ${message}"></a>`)
    }
    if (badges.length) {
      tableRows.push(`    <tr>\n      <td>${os}</td>\n      <td>\n        ${badges.join("\n        ")}\n      </td>\n    </tr>`)
    }
  }

  const block = tableRows.length ? [
    startMarker,
    "",
    "**按系统下载：**",
    "",
    "<table>",
    "  <thead>",
    "    <tr><th>系统</th><th>下载</th></tr>",
    "  </thead>",
    "  <tbody>",
    ...tableRows,
    "  </tbody>",
    "</table>",
    "",
    endMarker,
  ].join("\n") : ""

  return { block, unknownAssets: [...unknownAssets] }
}

export function updateReleaseBody(body, block) {
  const start = body.indexOf(startMarker)
  const end = body.indexOf(endMarker)
  if (start === -1 && end === -1) {
    if (!body || /(?:\r?\n){2}$/.test(body)) return `${body}${block}\n`
    const separator = body.endsWith("\n") ? "\n" : "\n\n"
    return `${body}${separator}${block}\n`
  }
  if (start === -1 || end < start) throw new Error("Invalid download table markers")
  return body.slice(0, start) + block + body.slice(end + endMarker.length)
}

function main(args) {
  if (args.length !== 5 || args.some(arg => !arg)) {
    throw new Error("Usage: node scripts/release-download-table.mjs <repo> <tag> <version> <assets-dir> <body-file>")
  }
  const [repo, tag, version, assetsDir, bodyFile] = args
  const assets = fs.readdirSync(assetsDir, { withFileTypes: true })
    .filter(entry => entry.isFile())
    .map(entry => entry.name)
  const { block, unknownAssets } = buildDownloadTable({ repo, tag, version, assets })
  for (const asset of unknownAssets) console.warn(`Warning: unrecognized release asset ${JSON.stringify(asset)}`)
  if (!block) throw new Error("No release assets match the download table")

  process.stdout.write(updateReleaseBody(fs.readFileSync(bodyFile, "utf8"), block))
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    main(process.argv.slice(2))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
