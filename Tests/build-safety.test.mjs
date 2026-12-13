import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync, existsSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const root = resolve(fileURLToPath(new URL('..', import.meta.url)));
const common = join(root, 'script/build_common.sh');
const localBuild = join(root, 'script/build_and_run.sh');
const candidateBuild = join(root, 'script/build_app_store_candidate.sh');

function temporaryFixture(action) {
  const directory = mkdtempSync(join(tmpdir(), 'qmacs-build-test-'));
  try { action(directory); } finally { rmSync(directory, { recursive: true, force: true }); }
}

test('failed toolchain preflight never requests quit or modifies a running app', () => {
  temporaryFixture((directory) => {
    const log = join(directory, 'commands.log');
    for (const command of ['uname', 'cargo', 'swift', 'xcrun', 'codesign', 'install_name_tool', 'otool', 'plutil', 'xattr', 'pgrep', 'osascript', 'open']) {
      const body = command === 'uname' ? 'echo Darwin' : command === 'cargo'
        ? 'echo injected-cargo-failure >&2; exit 1'
        : `printf '%s\\n' '${command}' >> "$QMACS_TEST_LOG"; exit 0`;
      writeFileSync(join(directory, command), `#!/bin/sh\n${body}\n`, { mode: 0o755 });
    }
    const result = spawnSync('/bin/bash', [localBuild], {
      cwd: directory,
      env: { ...process.env, PATH: `${directory}:/usr/bin:/bin`, QMACS_TEST_LOG: log },
      encoding: 'utf8',
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Rust toolchain is unavailable/);
    assert.doesNotMatch(result.stdout, /Requesting normal app quit|Built local app/);
  });
});

test('cancelled graceful quit aborts immediately without attempting a signal fallback', () => {
  const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
pgrep() { return 0; }
osascript() { cat >/dev/null; echo user-cancelled >&2; return 1; }
kill() { echo UNEXPECTED-SIGNAL >&2; return 0; }
pkill() { echo UNEXPECTED-SIGNAL >&2; return 0; }
qmacs_gracefully_quit
echo UNEXPECTED-CONTINUATION
`, 'test', common], { encoding: 'utf8' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /app quit was cancelled/);
  assert.doesNotMatch(result.stderr + result.stdout, /UNEXPECTED/);
});

test('process lookup failure aborts quit without mistaking an unknown process for a closed app', () => {
  const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
pgrep() { return 2; }
osascript() { echo UNEXPECTED-QUIT; return 0; }
qmacs_gracefully_quit
echo UNEXPECTED-CONTINUATION
`, 'test', common], { encoding: 'utf8' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /cannot query the app process list \(pgrep exit 2\)/);
  assert.doesNotMatch(result.stdout, /UNEXPECTED/);
});

test('encryption plist declaration is absent by default and uses only an explicit assessment value', () => {
  temporaryFixture((directory) => {
    for (const value of ['', 'questionnaire', 'true', 'false']) {
      const plist = join(directory, `Info-${value || 'unset'}.plist`);
      const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
plutil() { return 0; }
qmacs_write_plist "$2"
`, 'test', common, plist], {
        env: { ...process.env, ITS_APP_USES_NON_EXEMPT_ENCRYPTION: value },
        encoding: 'utf8',
      });
      assert.equal(result.status, 0, result.stderr);
      const content = readFileSync(plist, 'utf8');
      if (value === 'true' || value === 'false') assert.ok(content.includes(`<key>ITSAppUsesNonExemptEncryption</key><${value}/>`));
      else assert.doesNotMatch(content, /ITSAppUsesNonExemptEncryption/);
    }
  });
});

test('candidate requires an explicit encryption assessment before building', () => {
  temporaryFixture((directory) => {
    const profile = join(directory, 'profile.provisionprofile');
    writeFileSync(profile, 'test-placeholder');
    const result = spawnSync('/bin/bash', [candidateBuild], {
      cwd: directory,
      env: {
        ...process.env,
        APP_SIGN_IDENTITY: 'test-app-identity',
        INSTALLER_SIGN_IDENTITY: 'test-installer-identity',
        PROVISIONING_PROFILE_PATH: profile,
        BUILD_NUMBER: '5',
        ITS_APP_USES_NON_EXEMPT_ENCRYPTION: '',
      },
      encoding: 'utf8',
    });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /completed export-compliance assessment/);
    assert.doesNotMatch(result.stdout, /Built App Store/);
  });
});

test('Mac signing grants the iPhone vault container only to profile-backed builds', () => {
  temporaryFixture((directory) => {
    const info = join(directory, 'Info.plist');
    const plist = spawnSync('/bin/bash', ['-c', 'source "$1"; plutil() { return 0; }; qmacs_write_plist "$2"', 'test', common, info]);
    assert.equal(plist.status, 0);
    const check = spawnSync('python3', ['-c', `
from datetime import datetime, timedelta
import copy, hashlib, plistlib, runpy, sys
from pathlib import Path
root, info = map(Path, sys.argv[1:])
read = lambda file: plistlib.loads(file.read_bytes())
ios_info = read(root / 'iOS/Config/Info.plist')
assert read(info)['NSUbiquitousContainers'] == ios_info['NSUbiquitousContainers']
mac = read(root / 'Config/QMacsEditor.entitlements')
adhoc = read(root / 'Config/QMacsEditor.local.entitlements')
for key, value in read(root / 'iOS/Config/QmacsMobile.entitlements').items():
    assert mac[key] == value and key not in adhoc
assert mac['com.apple.developer.icloud-container-environment'] == 'Production'
verify = runpy.run_path(str(root / 'script/check_mac_profile.py'))['check_profile']
cert = b'test certificate'
sha = hashlib.sha1(cert).hexdigest().upper()
profile = dict(Platform=['OSX'], ExpirationDate=datetime.now() + timedelta(days=1), DeveloperCertificates=[cert],
               ProvisionsAllDevices=True, Entitlements=mac.copy())
profile['Entitlements']['com.apple.developer.icloud-services'] = '*'
verify(profile, mac, sha, 'Developer ID Application: Example', 'local')
for key, value in [('Platform',['iOS']),('DeveloperCertificates',[b'other']),('ProvisionsAllDevices',False),
                   ('com.apple.developer.icloud-container-environment','Development'),
                   ('com.apple.developer.ubiquity-container-identifiers',['iCloud.different']),
                   ('com.apple.developer.icloud-services',['CloudKit'])]:
    wrong = copy.deepcopy(profile)
    if key.startswith('com.'): wrong['Entitlements'][key] = value
    else: wrong[key] = value
    try: verify(wrong, mac, sha, 'Developer ID Application: Example', 'local')
    except ValueError: continue
    raise AssertionError('Accepted ' + key)
`, root, info], { encoding: 'utf8' });
    assert.equal(check.status, 0, check.stderr);
  });
});

test('custom Swift options are identical for compilation, output lookup, and tests', () => {
  temporaryFixture((directory) => {
    const calls = join(directory, 'swift-calls.log');
    const scratch = join(directory, 'scratch with spaces');
    const output = join(scratch, 'arm64-apple-macosx/release');
    const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
cargo() { return 0; }
swift() {
  printf '%s\\0' "$@" >> "$QMACS_TEST_SWIFT_CALLS"
  printf '\\n' >> "$QMACS_TEST_SWIFT_CALLS"
  if [[ "$*" == *--show-bin-path* ]]; then printf '%s\\n' "$QMACS_TEST_SWIFT_OUTPUT"; fi
}
qmacs_build
qmacs_test
printf '%s\\n' "$QMACS_BUILD_BINARY"
`, 'test', common], {
      env: {
        ...process.env,
        SWIFT_BUILD_SYSTEM: 'native',
        SWIFT_SCRATCH_PATH: scratch,
        SWIFT_DISABLE_SANDBOX: '1',
        QMACS_TEST_SWIFT_CALLS: calls,
        QMACS_TEST_SWIFT_OUTPUT: output,
      },
      encoding: 'utf8',
    });
    assert.equal(result.status, 0, result.stderr);
    const invocations = readFileSync(calls, 'utf8').trimEnd().split('\n').map((line) => line.split('\0').filter(Boolean));
    assert.equal(invocations.length, 3);
    for (const argumentsList of invocations) {
      assert.equal(argumentsList[argumentsList.indexOf('--build-system') + 1], 'native');
      assert.equal(argumentsList[argumentsList.indexOf('--scratch-path') + 1], scratch);
      assert.ok(argumentsList.includes('--disable-sandbox'));
    }
    assert.ok(invocations[0].includes('--product'));
    assert.ok(invocations[1].includes('--show-bin-path'));
    assert.equal(invocations[2][0], 'test');
    assert.equal(result.stdout.trim(), join(output, 'QMacsEditor'));
  });
});

test('AppleDouble cleanup removes only files in the owned staging bundle', () => {
  temporaryFixture((directory) => {
    const project = join(directory, 'project');
    const stage = join(project, 'dist/.qmacs-local.test');
    const bundle = join(stage, 'Qmacs Editor.app');
    const source = join(project, 'Sources/Resources');
    mkdirSync(bundle, { recursive: true });
    mkdirSync(source, { recursive: true });
    writeFileSync(join(bundle, '._AppIcon.icns'), 'staged metadata');
    writeFileSync(join(bundle, 'AppIcon.icns'), 'real icon');
    writeFileSync(join(source, '._AppIcon.icns'), 'source metadata');
    symlinkSync(source, join(bundle, 'source-link'));
    const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
QMACS_ROOT_DIR="$2"
QMACS_STAGE_ROOT="$3"
qmacs_prune_staged_metadata "$4"
`, 'test', common, project, stage, bundle], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(existsSync(join(bundle, '._AppIcon.icns')), false);
    assert.equal(existsSync(join(bundle, 'AppIcon.icns')), true);
    assert.equal(readFileSync(join(source, '._AppIcon.icns'), 'utf8'), 'source metadata');

    const refused = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
QMACS_ROOT_DIR="$2"
QMACS_STAGE_ROOT="$3"
qmacs_prune_staged_metadata "$4"
`, 'test', common, project, stage, source], { encoding: 'utf8' });
    assert.equal(refused.status, 1);
    assert.match(refused.stderr, /refused outside the owned staging directory/);
    assert.equal(existsSync(join(source, '._AppIcon.icns')), true);
  });
});

test('native temporary staging permits metadata cleanup while source directories remain protected', { skip: process.platform !== 'darwin' }, () => {
  const stage = mkdtempSync('/private/tmp/qmacs-local.test-');
  try {
    temporaryFixture((directory) => {
      const project = join(directory, 'project');
      const bundle = join(stage, 'Qmacs Editor.app');
      mkdirSync(join(project, 'dist'), { recursive: true });
      mkdirSync(bundle, { recursive: true });
      writeFileSync(join(bundle, '._QMacsEditor'), 'generated metadata');
      const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
QMACS_ROOT_DIR="$2"
QMACS_STAGE_ROOT="$3"
qmacs_prune_staged_metadata "$4"
`, 'test', common, project, stage, bundle], { encoding: 'utf8' });
      assert.equal(result.status, 0, result.stderr);
      assert.equal(existsSync(join(bundle, '._QMacsEditor')), false);
    });
  } finally { rmSync(stage, { recursive: true, force: true }); }
});

test('nested code signature failure aborts verification without masking the error', () => {
  const result = spawnSync('/bin/bash', ['-c', `
set -euo pipefail
source "$1"
codesign() {
  if [[ "$*" == *libqmacs_core.dylib* ]]; then echo injected-signature-failure >&2; return 1; fi
  echo UNEXPECTED-BUNDLE-VERIFICATION
}
qmacs_verify_app /test/Qmacs.app
echo UNEXPECTED-CONTINUATION
`, 'test', common], { encoding: 'utf8' });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /injected-signature-failure/);
  assert.doesNotMatch(result.stdout, /UNEXPECTED/);
});
