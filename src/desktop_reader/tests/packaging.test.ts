import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

// The installer settings live in package.json ("build"). These checks keep the Desktop Reader's identity apart
// from the Reader Launcher's (the two install side by side) and keep the parts the app relies on from changing by accident.
const root = new URL('..', import.meta.url);
const read = (url: URL) => JSON.parse(readFileSync(url, 'utf8'));
const pkg = read(new URL('package.json', root));
const launcher = read(new URL('../reader_launcher/package.json', root));
const build = pkg.build ?? {};
const targetNames = (targets: unknown): string[] =>
  (Array.isArray(targets) ? targets : [targets]).map((t) => (typeof t === 'string' ? t : t?.target));

test('the installer is named for the Desktop Reader', () => {
  assert.equal(build.appId, 'cc.digib00age.reader');
  assert.equal(build.productName, 'digib00age Reader');
});

test('nothing that names the app or its files is shared with the Reader Launcher', () => {
  const identity = (p: typeof pkg) => [
    p.build.appId,
    p.build.productName,
    p.desktopName,
    p.build.linux.executableName,
    p.build.deb.packageName,
    p.build.nsis.artifactName,
    p.build.linux.artifactName,
  ];
  const ours = identity(pkg);
  const theirs = new Set(identity(launcher));
  for (const value of ours) assert.ok(!theirs.has(value), `${value} is also the Reader Launcher's`);
});

test('it does not take over the digib00age link scheme, which belongs to the Reader Launcher', () => {
  assert.equal(build.protocols, undefined);
});

// Opening a comic from the file manager needs the reader registered for both extensions; the app reads the path from its
// command line (argv.ts). Whether the installed app really is offered for a double-click is Item 8's hand test.
test('it is registered as a viewer for .cbz and .cbr files', () => {
  const associations = (build as { fileAssociations?: { ext: string; role?: string; mimeType?: string }[] }).fileAssociations ?? [];
  assert.deepEqual(associations.map((a) => a.ext).sort(), ['cbr', 'cbz']);
  for (const a of associations) {
    assert.equal(a.role, 'Viewer');
    assert.ok(a.mimeType, `${a.ext} needs a MIME type for the Linux desktop file`);
  }
});

test('Windows gets a per-user NSIS installer that keeps its data on uninstall', () => {
  assert.deepEqual(targetNames(build.win?.target), ['nsis']);
  assert.equal(build.nsis?.perMachine, false);
  assert.equal(build.nsis?.deleteAppDataOnUninstall, false);
});

// The Microsoft Store copy (v2.16). The identity values are Partner Center's and the shown name is the one reserved there.
test('the Store package carries the identity and name Partner Center holds', () => {
  assert.equal(build.appx?.identityName, 'Quixline.digib00ageComicReader');
  assert.equal(build.appx?.publisher, 'CN=4FB968AD-F260-401E-90F7-9E519AB67588');
  assert.equal(build.appx?.publisherDisplayName, 'Quixline');
  assert.equal(build.appx?.displayName, 'digib00age Comic Reader');
});

test('the Store package has its own command, and npm run dist and the release builds leave it out', () => {
  assert.match(pkg.scripts?.['dist:store'] ?? '', /electron-builder --win appx --publish never/);
  assert.doesNotMatch(pkg.scripts?.dist ?? '', /appx/);
  assert.ok(!targetNames(build.win?.target).includes('appx'));
});

test('the Store tiles are there, each at the size its name says', () => {
  const tiles: [string, number, number][] = [
    ['StoreLogo.png', 50, 50], ['StoreLogo.scale-200.png', 100, 100],
    ['Square44x44Logo.png', 44, 44], ['Square150x150Logo.png', 150, 150], ['Square150x150Logo.scale-200.png', 300, 300],
    ['Wide310x150Logo.png', 310, 150], ['Wide310x150Logo.scale-200.png', 620, 300],
    ...[16, 24, 32, 48, 256].map((n): [string, number, number] => [`Square44x44Logo.targetsize-${n}_altform-unplated.png`, n, n]),
  ];
  for (const [name, width, height] of tiles) {
    const png = readFileSync(new URL(`assets/appx/${name}`, root));
    assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [width, height], name);
  }
});

// An AppImage can't carry the AppArmor profile that lets Ubuntu 24.04+ run the app with its sandbox on.
test('Linux gets a .deb and nothing that would run without the sandbox', () => {
  assert.deepEqual(targetNames(build.linux?.target), ['deb']);
});

// Reading a .cbr needs the system's bsdtar (DECISIONS.md, v2.12 Item 9). Naming `depends` replaces electron-builder's own
// list, so its defaults (from app-builder-lib's FpmTarget.getDefaultDepends) have to be kept beside the new one.
test('the .deb depends on bsdtar, and still on what Electron needs', () => {
  const depends: string[] = build.deb?.depends ?? [];
  assert.ok(depends.includes('libarchive-tools'));
  for (const needed of ['libgtk-3-0', 'libnotify4', 'libnss3', 'libxss1', 'libxtst6', 'xdg-utils', 'libatspi2.0-0', 'libuuid1', 'libsecret-1-0']) {
    assert.ok(depends.includes(needed), needed);
  }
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

test('the desktop file name matches the executable the .deb installs', () => {
  assert.equal(pkg.desktopName, `${build.linux?.executableName}.desktop`);
});

test('npm test runs the code both Electron apps share', () => {
  assert.match(pkg.scripts?.test ?? '', /\.\.\/electron_shared\/tests/);
});

test('the Store copy says nothing at startup about a newer version', () => {
  const source = readFileSync(new URL('src/main/index.ts', root), 'utf8');
  assert.match(source, /const fromStore = process\.windowsStore === true;/);
  assert.match(source, /if \(!fromStore\) setTimeout\(\(\) => void checkForUpdates\(false\), 8000\);/);
});

// The window must stay sandboxed and isolated, and the page may load nothing from outside itself.
const main = readFileSync(new URL('src/main/index.ts', root), 'utf8');
const page = readFileSync(new URL('src/renderer/index.html', root), 'utf8');

test('the window is sandboxed, isolated, and cannot open or navigate anywhere', () => {
  assert.match(main, /contextIsolation: true/);
  assert.match(main, /sandbox: true/);
  assert.match(main, /nodeIntegration: false/);
  assert.match(main, /setWindowOpenHandler\(\(\) => \(\{ action: 'deny' \}\)\)/);
  assert.match(main, /'will-navigate', \(event\) => event\.preventDefault\(\)/);
});

test('only the app\'s own page may message the main process, no permission is ever given, and no webview can be attached', () => {
  assert.match(main, /guardIpc\(ipcMain, \(event\) => senderIsOwnPage\(event, pageRules\)\)/);
  assert.match(main, /denyAllPermissions\(session\.defaultSession\)/);
  assert.match(main, /switchOffSpellChecker\(session\.defaultSession\)/);
  assert.match(main, /'will-attach-webview', \(event\) => event\.preventDefault\(\)/);
  // the guard goes in before the first handler is registered
  assert.ok(main.indexOf('guardIpc(') < main.indexOf('ipcMain.handle('), 'guardIpc must come before the first ipcMain.handle');
});

test('only one copy runs, and the app never claims the digib00age link', () => {
  assert.match(main, /requestSingleInstanceLock\(\)/);
  assert.doesNotMatch(main, /setAsDefaultProtocolClient/);
});

test('the page allows nothing from outside itself, except pictures from the two page schemes, and no plug-ins, base or forms', () => {
  assert.match(
    page,
    /Content-Security-Policy" content="default-src 'self'; img-src 'self' dgb-server: dgb-local:; object-src 'none'; base-uri 'none'; form-action 'none'"/,
  );
});

// To a page from a file, 'self' is any file: address, a network share's included; the main process gives out only the app's own.
test('file: addresses are answered only for the app\'s own files', () => {
  assert.match(main, /protocol\.handle\('file', \(request\) =>\s+isOwnPage\(request\.url, pageRules\)/);
});

// The build workflow runs by hand and only leaves downloadable files: nothing is published.
const workflowUrl = new URL('../../.github/workflows/desktop-reader-build.yml', root);
const workflow = existsSync(workflowUrl) ? readFileSync(workflowUrl, 'utf8') : '';

test('the build workflow exists and runs only when started by hand', () => {
  assert.notEqual(workflow, '', 'desktop-reader-build.yml is missing');
  assert.match(workflow, /^on:\s*\n\s+workflow_dispatch:/m);
  assert.doesNotMatch(workflow, /^\s+(push|pull_request|schedule|release|workflow_run):/m);
});

test('the build workflow checks the code, then builds on Windows and Linux', () => {
  assert.match(workflow, /windows-latest/);
  assert.match(workflow, /ubuntu-latest/);
  assert.match(workflow, /npm run typecheck/);
  assert.match(workflow, /npm test/);
  assert.match(workflow, /npm run dist -- --publish never/);
  assert.match(workflow, /working-directory: src\/desktop_reader/);
});

test('the build workflow uploads files and never publishes a release', () => {
  assert.match(workflow, /actions\/upload-artifact@v4/);
  assert.doesNotMatch(workflow, /gh release|action-gh-release|softprops|GH_TOKEN/);
});

// The fonts and logos the page names must exist, and the licence texts it shows must be the real ones.
const css = readFileSync(new URL('src/renderer/src/theme.css', root), 'utf8');

test('every font file the theme names is in the project', () => {
  const urls = [...css.matchAll(/url\('([^']+)'\)/g)].map((m) => m[1]);
  assert.ok(urls.length >= 6);
  for (const url of urls) assert.ok(existsSync(new URL(`src/renderer/src/${url}`, root)), `${url} is missing`);
});

test('the theme has a dark and a light set of colours', () => {
  assert.match(css, /--canvas: #0d0e10/);
  assert.match(css, /prefers-color-scheme: light/);
  assert.match(css, /--canvas: #d2edf5/);
});

test('the licence texts shown in About are the real licences', () => {
  for (const name of ['hanken-grotesk-ofl', 'big-shoulders-display-ofl']) {
    const text = readFileSync(new URL(`assets/licences/${name}.txt`, root), 'utf8');
    assert.match(text, /SIL OPEN FONT LICENSE Version 1\.1/);
  }
  assert.match(readFileSync(new URL('node_modules/preact/LICENSE', root), 'utf8'), /MIT License/i);
});

test('small fonts and images are never turned into data: URLs, which the page policy would refuse', () => {
  assert.match(readFileSync(new URL('electron.vite.config.ts', root), 'utf8'), /assetsInlineLimit: 0/);
});

// BUG-090: electron-builder writes the file types, but not the entries Windows' Default apps page lists apps from.
const hookUrl = new URL('assets/installer.nsh', root);
const hook = existsSync(hookUrl) ? readFileSync(hookUrl, 'utf8') : '';
const macroBody = (name: string): string => hook.match(new RegExp(`!macro ${name}\\r?\\n([\\s\\S]*?)!macroend`))?.[1] ?? '';
const OURS = 'Software\\digib00age Reader';

test('the installer lists the reader in Windows Default apps, for both comic types', () => {
  const install = macroBody('customInstall');
  assert.ok(install.includes(`WriteRegStr HKCU "Software\\RegisteredApplications" "digib00age Reader" "${OURS}\\Capabilities"`));
  assert.ok(install.includes(`WriteRegStr HKCU "${OURS}\\Capabilities" "ApplicationName" "digib00age Reader"`));
  assert.ok(install.includes(`WriteRegStr HKCU "${OURS}\\Capabilities" "ApplicationDescription"`));
  // Each extension points at the file type electron-builder registers, which it names after the association.
  for (const a of build.fileAssociations) {
    assert.ok(install.includes(`WriteRegStr HKCU "${OURS}\\Capabilities\\FileAssociations" ".${a.ext}" "${a.name}"`), a.ext);
  }
});

test('uninstalling takes the reader off that list again', () => {
  const uninstall = macroBody('customUnInstall');
  assert.ok(uninstall.includes('DeleteRegValue HKCU "Software\\RegisteredApplications" "digib00age Reader"'));
  assert.ok(uninstall.includes(`DeleteRegKey HKCU "${OURS}\\Capabilities"`));
  assert.ok(uninstall.includes(`DeleteRegKey /ifempty HKCU "${OURS}"`));
});

// Security review, 21 December 2026, finding 4: the switches built into the program are set so the signed program can't be
// run as plain Node.js, given code through an environment variable or --inspect, or made to load code from outside app.asar.
test("Electron's fuses are set so the signed program only ever runs the app's own checked code", () => {
  assert.deepEqual(build.electronFuses, {
    runAsNode: false,
    enableCookieEncryption: true,
    enableNodeOptionsEnvironmentVariable: false,
    enableNodeCliInspectArguments: false,
    enableEmbeddedAsarIntegrityValidation: true,
    onlyLoadAppFromAsar: true,
  });
  assert.notEqual(build.asar, false, 'the fuses need the app packed in app.asar');
});
