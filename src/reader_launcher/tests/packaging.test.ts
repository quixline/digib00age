import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

// The installer settings live in package.json ("build"). These checks keep the parts the app relies on
// from being changed by accident: the link scheme, a per-user Windows install, and the Linux packages.
const root = new URL('..', import.meta.url);
const pkg = JSON.parse(readFileSync(new URL('package.json', root), 'utf8'));
const build = pkg.build ?? {};
const targetNames = (targets: unknown): string[] =>
  (Array.isArray(targets) ? targets : [targets]).map((t) => (typeof t === 'string' ? t : t?.target));

test('the installer is named for the Reader Launcher', () => {
  assert.equal(build.appId, 'cc.digib00age.reader-launcher');
  assert.equal(build.productName, 'digib00age Reader Launcher');
});

test('the digib00age link scheme is registered by the installers', () => {
  const schemes = (build.protocols ?? []).flatMap((p: { schemes: string[] }) => p.schemes);
  assert.deepEqual(schemes, ['digib00age']);
});

test('Windows gets a per-user NSIS installer', () => {
  assert.deepEqual(targetNames(build.win?.target), ['nsis']);
  assert.equal(build.nsis?.perMachine, false);
  assert.equal(build.nsis?.deleteAppDataOnUninstall, false);
});

// An AppImage can't carry the AppArmor profile that lets Ubuntu 24.04+ run the app with its sandbox on, and its
// launch script then adds --no-sandbox by itself. The sandbox is never turned off, so there is only a .deb.
test('Linux gets a .deb and nothing that would run without the sandbox', () => {
  assert.deepEqual(targetNames(build.linux?.target), ['deb']);
});

test('only the built app goes into the package, and the icons exist', () => {
  assert.ok(build.files.includes('out/**'));
  assert.ok(!build.files.some((f: string) => /^(src|tests)\b/.test(f)));
  for (const icon of [build.win?.icon, build.linux?.icon]) {
    assert.ok(icon && existsSync(new URL(icon, root)), `${icon} is missing`);
  }
});

test('npm run dist builds the installers', () => {
  assert.match(pkg.scripts?.dist ?? '', /electron-builder/);
});

test('the author has an email, which the .deb needs for its maintainer field', () => {
  assert.match(pkg.author?.email ?? '', /^[^@\s]+@[^@\s]+\.[^@\s]+$/);
});

test('the .deb is named for the Reader Launcher, so the Desktop Reader can have its own package name', () => {
  assert.equal(build.deb?.packageName, 'digib00age-reader-launcher');
});

test('Electron registers links against the desktop file the .deb installs', () => {
  // Electron's setAsDefaultProtocolClient names the .desktop file from package.json's desktopName.
  assert.equal(pkg.desktopName, `${build.linux?.executableName}.desktop`);
});

// The build workflow runs by hand and only leaves downloadable files: nothing is published before v1.2.0.
const workflowUrl = new URL('../../.github/workflows/reader-launcher-build.yml', root);
const workflow = existsSync(workflowUrl) ? readFileSync(workflowUrl, 'utf8') : '';

test('the build workflow exists and runs only when started by hand', () => {
  assert.notEqual(workflow, '', 'reader-launcher-build.yml is missing');
  assert.match(workflow, /^on:\s*\n\s+workflow_dispatch:/m);
  assert.doesNotMatch(workflow, /^\s+(push|pull_request|schedule|release|workflow_run):/m);
});

test('the build workflow checks the code, then builds on Windows and Linux', () => {
  assert.match(workflow, /windows-latest/);
  assert.match(workflow, /ubuntu-latest/);
  assert.match(workflow, /npm run typecheck/);
  assert.match(workflow, /npm test/);
  assert.match(workflow, /npm run dist -- --publish never/);
  assert.match(workflow, /working-directory: src\/reader_launcher/);
});

test('the build workflow uploads files and never publishes a release', () => {
  assert.match(workflow, /actions\/upload-artifact@v4/);
  assert.doesNotMatch(workflow, /gh release|action-gh-release|softprops|GH_TOKEN/);
});

// electron-builder registers the link scheme on Windows only when the running app asks (setAsDefaultProtocolClient),
// and its uninstaller doesn't undo that. This hook removes it, but only if it still points at the install being removed.
const uninstallHook = existsSync(new URL('assets/installer.nsh', root)) ? readFileSync(new URL('assets/installer.nsh', root), 'utf8') : '';

test('uninstalling removes the digib00age link registration, but only our own', () => {
  assert.match(uninstallHook, /!macro customUnInstall/);
  assert.match(uninstallHook, /ReadRegStr \$0 HKCU "Software\\Classes\\digib00age\\shell\\open\\command"/);
  assert.match(uninstallHook, /StrCmp \$0 '"\$INSTDIR\\\$\{APP_EXECUTABLE_FILENAME\}" "%1"'/);
  assert.match(uninstallHook, /DeleteRegKey HKCU "Software\\Classes\\digib00age"/);
});

// Extra hardening (review minor #13): shared with the Desktop Reader, whose test of the same kind is in its own packaging.test.ts.
const main = readFileSync(new URL('src/main/index.ts', root), 'utf8');
test("only the app's own page may message the main process, no permission is ever given, and no webview can be attached", () => {
  assert.match(main, /guardIpc\(ipcMain, \(event\) => senderIsOwnPage\(event, pageRules\)\)/);
  assert.match(main, /denyAllPermissions\(session\.defaultSession\)/);
  assert.match(main, /switchOffSpellChecker\(session\.defaultSession\)/);
  assert.match(main, /'will-attach-webview', \(event\) => event\.preventDefault\(\)/);
  // the guard goes in before the first handler is registered
  assert.ok(main.indexOf('guardIpc(') < main.indexOf('ipcMain.handle('), 'guardIpc must come before the first ipcMain.handle');
});

test('the pictures the tray icon is made from go into the package', () => {
  for (const icon of ['assets/icon.ico', 'assets/icon.png']) assert.ok(build.files.includes(icon), icon);
});
