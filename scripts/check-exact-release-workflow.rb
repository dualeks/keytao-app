#!/usr/bin/env ruby
# Offline Exact release CI contract check; uses Ruby stdlib and Node.
require 'yaml'
require 'json'
require 'open3'

Dir.chdir(File.expand_path('..', __dir__))
source = File.read('.github/workflows/release-exact.yml')
workflow = YAML.safe_load(source)
jobs = workflow.fetch('jobs')

def check(condition, message)
  abort "FAIL: #{message}" unless condition
end

check(workflow.dig('on', 'push', 'tags') == ['exact-v*'], 'Exact release must trigger only on exact-v* tags')
input = workflow.dig('on', 'workflow_dispatch', 'inputs', 'version')
check(input && input['default'] == '' && input['required'] == false, 'Dispatch defaults to exact-app/Cargo.toml version')
check(workflow['permissions'] == { 'contents' => 'read' }, 'Builds must have read-only repository access')
check(jobs.keys.sort == %w[prepare build-desktop create-release].sort, 'Unexpected Exact release job set')

# Verify Flutter and Exact tag triggers never overlap.
flutter_workflow = YAML.safe_load(File.read('.github/workflows/release.yml'))
flutter_tags = flutter_workflow.dig('on', 'push', 'tags')
exact_tags = workflow.dig('on', 'push', 'tags')
check(flutter_tags == ['v*'] && exact_tags == ['exact-v*'], 'Flutter (v*) and Exact (exact-v*) tags must stay disjoint')

prepare = jobs.fetch('prepare')
prepare_checkout = prepare.fetch('steps').find { |s| s['uses'] == 'actions/checkout@v4' }
check(prepare_checkout && prepare_checkout.dig('with', 'submodules') == true, 'prepare must check out third_party/exact submodule to read Exact rust-toolchain.toml')
check(
  prepare.fetch('outputs').keys.sort == %w[version rust-toolchain exact-rust-toolchain librime-version].sort,
  'prepare must export version, rust-toolchain, exact-rust-toolchain, and librime-version'
)

build = jobs.fetch('build-desktop')
check(build['needs'] == 'prepare' && !build.key?('if'), 'build-desktop must run in both tag and dispatch modes')
check(!build.key?('permissions'), 'build-desktop must inherit read-only permissions')
check(build.dig('strategy', 'fail-fast') == false, 'build-desktop must not fail-fast across desktop OSes')

matrix = build.dig('strategy', 'matrix', 'include')
check(matrix.is_a?(Array) && matrix.length == 4, 'Exact release must cover all 4 desktop legs (linux x64/arm64, macos universal, windows x64)')
legs = matrix.map { |entry| [entry['platform'], entry['os_name'], entry['package_arch']] }
expected_legs = [
  %w[ubuntu-22.04 linux x64],
  %w[ubuntu-24.04-arm linux arm64],
  %w[macos-26 macos universal],
  %w[windows-latest windows x64],
]
check(legs.sort == expected_legs.sort, "Unexpected Exact desktop matrix legs: #{legs.inspect}")

assets = matrix.flat_map { |entry| entry.fetch('artifacts').lines.map(&:strip).reject(&:empty?).map { |p| File.basename(p) } }.sort
v = '${{ needs.prepare.outputs.version }}'
expected_assets = [
  "keytao-exact-#{v}-linux-x64.deb",
  "keytao-exact-#{v}-linux-x64.rpm",
  "keytao-exact-#{v}-linux-arm64.deb",
  "keytao-exact-#{v}-linux-arm64.rpm",
  "keytao-exact-#{v}-macos.dmg",
  "keytao-exact-#{v}-macos-arm64.dmg",
  "keytao-exact-#{v}-macos-x86_64.dmg",
  "keytao-exact-#{v}-windows-x64-setup.exe",
].sort
check(assets == expected_assets, "Unexpected Exact desktop assets:\n  got:      #{assets.inspect}\n  expected: #{expected_assets.inspect}")

steps = build.fetch('steps')
checkout = steps.find { |s| s['uses'] == 'actions/checkout@v4' }
check(checkout && checkout.dig('with', 'submodules') == true, 'Exact build must check out third_party/exact submodule')
bun = steps.find { |s| s['uses'] == 'oven-sh/setup-bun@v2' }
check(bun && bun.dig('with', 'bun-version') == '1.4.2', 'Exact build must pin bun 1.4.2')
toolchains = steps.select { |s| s['uses'] == 'dtolnay/rust-toolchain@master' }
check(toolchains.length == 2, 'Exact desktop build must install both workspace and Exact pinned Rust toolchains')
upload = steps.find { |s| s['uses'] == 'actions/upload-artifact@v4' }
check(upload && upload.dig('with', 'if-no-files-found') == 'error', 'Upload must fail if artifacts are missing')
check(!steps.to_json.match?(/createRelease|gh release/), 'build-desktop must never mutate Releases')

paths = source.scan(%r{(?:(?:exact-app|third_party/exact|packaging/windows/tests)/)?(?:scripts/)?[\w.-]+\.(?:sh|ps1|mjs)\b}).uniq
script_paths = source.scan(%r{(?:(?:exact-app|third_party/exact)/)?scripts/[\w.-]+\.(?:sh|ps1|mjs)\b|packaging/windows/tests/[\w.-]+\.ps1\b|crates/keytao-macos-ime/[\w.-]+\.sh\b}).uniq
check(!script_paths.empty?, 'Expected script references in release-exact.yml')
script_paths.each { |path| check(File.file?(path), "Missing referenced script: #{path}") }

# Ensure Docker/Linux/Windows Exact host crates and specs exist on disk.
%w[
  exact-app/apple/Cargo.toml
  exact-app/linux/Cargo.toml
  exact-app/windows/Cargo.toml
  exact-app/packaging/linux/install-update.sh
  exact-app/packaging/linux/key-tao-exact.spec
  exact-app/scripts/Dockerfile.linux-builder
  exact-app/scripts/bake-macos-target.mjs
  exact-app/scripts/package-linux.sh
  exact-app/scripts/verify-linux-bundles.sh
  exact-app/scripts/verify-windows-exact.ps1
].each { |path| check(File.file?(path), "Missing Exact packaging file: #{path}") }

release = jobs.fetch('create-release')
check(release['if'] == "github.event_name == 'push' && startsWith(github.ref, 'refs/tags/exact-v')", 'Release must be exact-v* tag-push-only')
check(release['needs'].sort == %w[prepare build-desktop].sort, 'Release must wait for prepare and build-desktop')
check(release['permissions'] == { 'contents' => 'write' }, 'Release needs contents write access')
check(release['concurrency'] == { 'group' => 'publish-exact-release-${{ github.ref }}', 'cancel-in-progress' => false }, 'Serialize Exact publication per tag')
release_steps = release.fetch('steps')
create_index = release_steps.index { |s| s['id'] == 'create' }
upload_index = release_steps.index { |s| s['run'] == 'gh release upload "$GITHUB_REF_NAME" dist/release-upload/* --clobber' }
notes_index = release_steps.index { |s| s.fetch('run', '').include?('node scripts/release-download-table.mjs ') }
publish_index = release_steps.index { |s| s['run'] == 'gh release edit "$GITHUB_REF_NAME" --draft=false --latest=false' }
check(
  create_index && upload_index && notes_index && publish_index &&
    create_index < upload_index && upload_index < notes_index && notes_index < publish_index,
  'Exact release must create draft, upload assets, add download table, then publish'
)

# Verify Exact metadata resolution, prerelease detection, and download table rendering for all 8 Exact desktop assets.
metadata = prepare['steps'].find { |s| s['id'] == 'metadata' }.dig('with', 'script')
release_code = release_steps[create_index].dig('with', 'script')
output, status = Open3.capture2e('node', '--input-type=commonjs', '-e', <<~'JS', metadata, release_code)
  const assert = require('node:assert/strict')
  const resolve = new Function('context', 'core', 'require', process.argv[1])
  function run(eventName, ref, requested = '') {
    process.env.REQUESTED_VERSION = requested
    const output = {}
    resolve({eventName, ref}, {setOutput: (key, value) => output[key] = value}, require)
    return output
  }
  const exactVersion = require('node:fs').readFileSync('exact-app/Cargo.toml', 'utf8').match(/^\[workspace\.package\]\s*\n(?:(?!^\[)[\s\S])*?^version\s*=\s*"([^"]+)"/m)[1]
  const out = run('workflow_dispatch', 'refs/heads/exact')
  assert.equal(out.version, exactVersion)
  assert.ok(out['exact-rust-toolchain'], 'missing exact-rust-toolchain output')
  assert.equal(run('workflow_dispatch', 'refs/heads/exact', ' 6.0.0-alpha.2 ').version, '6.0.0-alpha.2')
  assert.equal(run('push', 'refs/tags/exact-v6.0.0-alpha.1').version, '6.0.0-alpha.1')
  assert.equal(run('push', 'refs/tags/exact-v6.0.0').version, '6.0.0')
  for (const bad of ['v6.0.0', 'exact-v6.0.0', '../bad', '6.0.0\nBAD=1']) {
    assert.throws(() => run('workflow_dispatch', 'refs/heads/exact', bad))
  }

  const create = new (Object.getPrototypeOf(async function() {}).constructor)('context', 'github', process.argv[2])
  async function createForTag(tag, version, releases = []) {
    process.env.EXACT_VERSION = version
    let payload
    const id = await create({ref: `refs/tags/${tag}`, repo: {owner: 'test', repo: 'test'}}, {
      paginate: async () => releases,
      rest: {repos: {createRelease: async value => { payload = value; return {data: {id: 1}} }}}
    })
    return {id, payload}
  }
  ;(async () => {
    for (const [tag, ver, prerelease] of [
      ['exact-v6.0.0-alpha.1', '6.0.0-alpha.1', true],
      ['exact-v6.0.0-rc.1', '6.0.0-rc.1', true],
      ['exact-v6.0.0', '6.0.0', false],
    ]) {
      const {payload} = await createForTag(tag, ver, [{tag_name: 'v2.4.0', draft: false, id: 2}])
      assert.equal(payload.prerelease, prerelease, `prerelease mismatch for ${tag}`)
      assert.equal(payload.tag_name, tag)
      assert.equal(payload.name, `KeyTao (Exact) ${tag}`)
      assert.equal(payload.make_latest, 'false')
      assert.equal(payload.draft, true)
    }
    const draft = {tag_name: 'exact-v6.0.0-alpha.1', draft: true, id: 9}
    assert.deepEqual(await createForTag(draft.tag_name, '6.0.0-alpha.1', [draft]), {id: 9, payload: undefined})
    await assert.rejects(createForTag(draft.tag_name, '6.0.0-alpha.1', [{...draft, draft: false}]), /Cannot publish/)

    const tableMod = await import('./scripts/release-download-table.mjs')
    const ver = '6.0.0-alpha.1'
    const tag = `exact-v${ver}`
    const exactAssets = [
      `keytao-exact-${ver}-windows-x64-setup.exe`,
      `keytao-exact-${ver}-macos.dmg`,
      `keytao-exact-${ver}-macos-arm64.dmg`,
      `keytao-exact-${ver}-macos-x86_64.dmg`,
      `keytao-exact-${ver}-linux-x64.deb`,
      `keytao-exact-${ver}-linux-arm64.deb`,
      `keytao-exact-${ver}-linux-x64.rpm`,
      `keytao-exact-${ver}-linux-arm64.rpm`,
    ]
    const { block, unknownAssets } = tableMod.buildDownloadTable({
      repo: 'xkinput/keytao-app',
      tag,
      version: ver,
      assets: exactAssets,
    })
    assert.deepEqual(unknownAssets, [], `unrecognized Exact assets: ${unknownAssets}`)
    for (const label of ['Windows', 'macOS', 'Debian / Ubuntu', 'Fedora / openSUSE']) {
      assert.ok(block.includes(`<td>${label}</td>`), `missing download table row for ${label}`)
    }
    for (const asset of exactAssets) {
      assert.ok(block.includes(asset), `missing asset link ${asset} in download table`)
    }
  })().catch(error => { console.error(error); process.exitCode = 1 })
JS
check(status.success?, "Exact metadata/release/table checks: #{output}")
puts "PASS: release-exact.yml YAML, disjoint exact-v* vs v* triggers, 4 desktop legs (8 Exact assets), #{script_paths.length} script paths, submodule/bun/toolchain pins, download table rendering, stable vs prerelease detection, and draft publication order"
