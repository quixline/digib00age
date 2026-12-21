// Reading a .cbr: finding the program that unpacks it, and the pages it gives (v2.12 Item 9 step 3). The tests that unpack run the
// real system bsdtar and are skipped on a computer that has none; the sample files are the mobile app's (read, not copied).
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdir, mkdtemp, readdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { crc32 } from 'node:zlib';
import {
  bsdtarCommand,
  escapePattern,
  findBsdtar,
  parseBsdtarVersion,
  readsRar5,
  rememberingFinder,
  UnpackerUnavailable,
} from '../src/main/archive/rar-unpacker.ts';
import type { Bsdtar } from '../src/main/archive/rar-unpacker.ts';
import { DeviceStore } from '../src/main/library/device-store.ts';
import { FileDetailsReader, inspectComic } from '../src/main/library/file-details.ts';
import { LocalComics, solidFolderFor } from '../src/main/pages/local-pages.ts';
import { PageCache } from '../src/main/pages/page-cache.ts';
import { rar4Archive, rar4End, rar4Main, rar4Stored, rar5Archive, rar5End, rar5File, rar5Main, rar5Stored } from './support/rar-builder.ts';

const FIXTURES = join(dirname(fileURLToPath(import.meta.url)), '../../flutter_app/test/fixtures/fingerprint');
const enc = new TextEncoder();
const bytes = (text: string): Uint8Array => enc.encode(text);

let realBsdtar: Bsdtar | null = null;
try {
  realBsdtar = await findBsdtar();
} catch {
  realBsdtar = null;
}
const skip = realBsdtar ? false : 'no usable bsdtar on this computer';

async function withFolder<T>(body: (folder: string) => Promise<T>): Promise<T> {
  const folder = await mkdtemp(join(tmpdir(), 'rar-pages-'));
  try {
    return await body(folder);
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}

const comics = (folder: string, extra: ConstructorParameters<typeof LocalComics>[0] = {}): LocalComics =>
  new LocalComics({ cache: new PageCache(), solidFolder: join(folder, 'solid'), ...extra });

/** Closes a solid comic and waits until its pages folder has gone, so the test's own folder can be removed after it. */
async function closed(files: LocalComics, folder: string, token: string): Promise<void> {
  files.close(token);
  for (let i = 0; i < 100 && existsSync(join(folder, 'solid', token)); i++) await new Promise((r) => setTimeout(r, 20));
}

async function allPages(files: LocalComics, path: string): Promise<{ token: string; pages: Uint8Array[] }> {
  const { token, pageCount } = await files.open(path);
  const pages: Uint8Array[] = [];
  for (let i = 0; i < pageCount; i++) pages.push((await files.page(token, i)).bytes);
  return { token, pages };
}

describe('finding bsdtar', () => {
  test('its version line is read, and GNU tar or anything else is not bsdtar', () => {
    assert.deepEqual(parseBsdtarVersion('bsdtar 3.8.9 - libarchive 3.8.9 zlib/1.2.13.1-motley liblzma/5.8.3\n'), { bsdtar: '3.8.9', libarchive: [3, 8, 9] });
    assert.deepEqual(parseBsdtarVersion('bsdtar 3.4.0 - libarchive 3.4.2'), { bsdtar: '3.4.0', libarchive: [3, 4, 2] });
    assert.equal(parseBsdtarVersion('tar (GNU tar) 1.35\nCopyright (C) 2023'), null);
    assert.equal(parseBsdtarVersion('v24.20.0'), null);
    assert.equal(parseBsdtarVersion(''), null);
  });

  test('RAR5 needs libarchive 3.4 or newer', () => {
    assert.equal(readsRar5([3, 4, 0]), true);
    assert.equal(readsRar5([3, 8, 9]), true);
    assert.equal(readsRar5([4, 0, 0]), true);
    assert.equal(readsRar5([3, 3, 3]), false);
    assert.equal(readsRar5([2, 9, 9]), false);
  });

  test('on Windows it is the program in the system folder, never one found on the path; elsewhere bsdtar', () => {
    assert.equal(bsdtarCommand('win32', { SystemRoot: 'C:\\Windows' }), join('C:\\Windows', 'System32', 'tar.exe'));
    assert.equal(bsdtarCommand('linux', {}), 'bsdtar');
  });

  test('a name with wildcard characters is escaped so it matches only itself', () => {
    assert.equal(escapePattern('a[1].jpg'), 'a\\[1\\].jpg');
    assert.equal(escapePattern('b*?.jpg'), 'b\\*\\?.jpg');
    assert.equal(escapePattern('plain name.jpg'), 'plain name.jpg');
    assert.equal(escapePattern('back\\slash'), 'back\\\\slash');
  });

  test('a program that is missing, or is not bsdtar, says so in words fit to show', async () => {
    await assert.rejects(findBsdtar(join(tmpdir(), 'no-such-program-here')), { name: 'UnpackerUnavailable', problem: 'missing' });
    // node answers --version with its own number: a program, but not bsdtar.
    await assert.rejects(findBsdtar(process.execPath), { name: 'UnpackerUnavailable', problem: 'notBsdtar' });
    const linux = new UnpackerUnavailable('missing', 'linux').message;
    assert.match(linux, /sudo apt install libarchive-tools/);
    assert.match(new UnpackerUnavailable('missing', 'win32').message, /tar\.exe/);
    assert.match(new UnpackerUnavailable('tooOld', 'linux').message, /3\.4/);
  });

  test('a program that was found is remembered; one that was not is looked for again', async () => {
    let looks = 0;
    const found = rememberingFinder(async () => (looks++, { command: 'x', version: '3.8.9' }));
    await found();
    await found();
    assert.equal(looks, 1);

    let tries = 0;
    const later = rememberingFinder(async () => {
      if (++tries === 1) throw new UnpackerUnavailable('missing');
      return { command: 'x', version: '3.8.9' };
    });
    await assert.rejects(later(), { name: 'UnpackerUnavailable' });
    assert.equal((await later()).command, 'x');
  });

  test('opening a .cbr without a bsdtar says what is missing, before any page is asked for', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'a.cbr');
      await writeFile(path, rar5Archive([rar5Main(), rar5Stored('1.jpg', bytes('one')), rar5End()]));
      const files = comics(folder, { bsdtar: async () => Promise.reject(new UnpackerUnavailable('missing', 'linux')) });
      await assert.rejects(files.open(path), { message: /libarchive-tools/ });
    });
  });

  test('a .cbz opens without looking for bsdtar at all', async () => {
    await withFolder(async (folder) => {
      const { buildZip } = await import('./support/zip-builder.ts');
      const path = join(folder, 'a.cbz');
      await writeFile(path, buildZip([{ name: '1.jpg', data: 'page' }]));
      const files = comics(folder, { bsdtar: async () => Promise.reject(new Error('should not be asked')) });
      assert.equal((await files.open(path)).pageCount, 1);
    });
  });
});

describe('reading a .cbr with the real bsdtar', { skip }, () => {
  // The same pages in a zip and in a RAR give the same bytes.
  const TWINS = ['plain', 'mac_junk', 'nested_mixed_case', 'excluded_types'];

  for (const twin of TWINS) {
    for (const version of [4, 5]) {
      test(`${twin} as RAR${version} gives the pages of its zip`, async () => {
        await withFolder(async (folder) => {
          const files = comics(folder);
          const zip = await allPages(files, join(FIXTURES, `${twin}.cbz`));
          const rar = await allPages(files, join(FIXTURES, `${twin}_rar${version}.cbr`));
          assert.ok(zip.pages.length > 0);
          assert.deepEqual(rar.pages.map((p) => [...p]), zip.pages.map((p) => [...p]));
        });
      });
    }
  }

  // Windows' tar.exe can't name a file outside the Windows code page (an emoji, a fullwidth letter), so only elsewhere.
  for (const version of [4, 5]) {
    test(`unicode_order as RAR${version} gives the pages of its zip, whatever the names`, { skip: process.platform === 'win32' && 'tar.exe reads names in the Windows code page' }, async () => {
      await withFolder(async (folder) => {
        const files = comics(folder);
        const zip = await allPages(files, join(FIXTURES, 'unicode_order.cbz'));
        const rar = await allPages(files, join(FIXTURES, `unicode_order_rar${version}.cbr`));
        assert.deepEqual(rar.pages.map((p) => [...p]), zip.pages.map((p) => [...p]));
      });
    });
  }

  test('a solid RAR5 gives the pages of its zip, in any order, and its folder goes when the comic is closed', async () => {
    await withFolder(async (folder) => {
      const files = comics(folder);
      const zip = await allPages(files, join(FIXTURES, 'plain.cbz'));
      const { token, pageCount } = await files.open(join(FIXTURES, 'solid_rar5.cbr'));
      assert.equal(pageCount, 3);
      // The last page first: it has to wait for the run to reach it.
      assert.deepEqual([...(await files.page(token, 2)).bytes], [...zip.pages[2]]);
      assert.deepEqual([...(await files.page(token, 0)).bytes], [...zip.pages[0]]);
      assert.deepEqual([...(await files.page(token, 1)).bytes], [...zip.pages[1]]);
      assert.ok(existsSync(join(folder, 'solid', token)));
      files.close(token);
      for (let i = 0; i < 50 && existsSync(join(folder, 'solid', token)); i++) await new Promise((r) => setTimeout(r, 20));
      assert.equal(existsSync(join(folder, 'solid', token)), false, 'its pages are deleted');
    });
  });

  test('a RAR4 and a RAR5 whose names hold spaces, folders, brackets and stars read the right pages', async () => {
    await withFolder(async (folder) => {
      const names = ['plain.jpg', 'a[1].jpg', 'b*.jpg', 'c?.jpg', '-d.jpg', 'x y.jpg', 'sub/e.jpg', 'f (2).png'];
      const content = (name: string): Uint8Array => bytes(`content of ${name}`);
      const four = join(folder, 'four.cbr');
      const five = join(folder, 'five.cbr');
      await writeFile(four, rar4Archive([rar4Main(), ...names.map((n) => rar4Stored(n, content(n))), rar4End()]));
      await writeFile(five, rar5Archive([rar5Main(), ...names.map((n) => rar5Stored(n, content(n))), rar5End()]));
      const files = comics(folder);
      for (const path of [four, five]) {
        const { token, pageCount } = await files.open(path);
        assert.equal(pageCount, names.length);
        const sorted = [...names].sort();
        for (let i = 0; i < pageCount; i++) {
          assert.equal(new TextDecoder().decode((await files.page(token, i)).bytes), `content of ${sorted[i]}`, `${path} page ${i}`);
        }
      }
    });
  });

  test('a solid RAR5 with a file that is not a page between the pages reads each page, not the wrong file', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'solid.cbr');
      await writeFile(
        path,
        rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('first')), rar5Stored('notes.txt', bytes('not a page, and longer than the others')), rar5Stored('2.jpg', bytes('second')), rar5End()]),
      );
      const files = comics(folder);
      const { token } = await files.open(path);
      assert.equal(new TextDecoder().decode((await files.page(token, 1)).bytes), 'second');
      assert.equal(new TextDecoder().decode((await files.page(token, 0)).bytes), 'first');
    });
  });

  test('a page whose bytes are not what the list says is refused, not shown', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'wrong.cbr');
      // The first page is stored with a checksum that isn't its own.
      await writeFile(path, rar5Archive([rar5Main(), rar5Stored('1.jpg', bytes('one'), 12345), rar5Stored('2.jpg', bytes('two')), rar5End()]));
      const files = comics(folder);
      const { token } = await files.open(path);
      await assert.rejects(files.page(token, 0), { status: 500, message: "This page couldn't be read from the comic." });
      assert.equal(new TextDecoder().decode((await files.page(token, 1)).bytes), 'two', 'the next page is unaffected');
    });
  });

  test('a solid RAR5 page that fails its check fails alone', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'solid-wrong.cbr');
      await writeFile(path, rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('one'), 7), rar5Stored('2.jpg', bytes('two')), rar5End()]));
      const files = comics(folder);
      const { token } = await files.open(path);
      await assert.rejects(files.page(token, 0), { message: "This page couldn't be read from the comic." });
      assert.equal(new TextDecoder().decode((await files.page(token, 1)).bytes), 'two');
    });
  });

  // Security review, 21 December 2026, finding 2: the sizes come from the file's own headers, so they are held to limits.
  test('a solid RAR5 page over the size limit is never collected, and refused when asked for', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'solid-big.cbr');
      await writeFile(path, rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('one')), rar5Stored('2.jpg', bytes('a page that is too big')), rar5Stored('3.jpg', bytes('three')), rar5End()]));
      const files = comics(folder, { maxPageBytes: 10 });
      const { token } = await files.open(path);
      assert.equal(new TextDecoder().decode((await files.page(token, 2)).bytes), 'three');
      assert.equal(new TextDecoder().decode((await files.page(token, 0)).bytes), 'one');
      await assert.rejects(files.page(token, 1), { status: 413 });
      const written = await readdir(join(folder, 'solid', token));
      assert.deepEqual(written.sort(), ['0', '2'], 'the big page was not written');
      await closed(files, folder, token);
    });
  });

  test('the solid pages folder is per-user on Linux and in the temp folder elsewhere', () => {
    const home = '/home/someone';
    assert.equal(solidFolderFor({ platform: 'linux', temp: '/tmp', home, env: {} }), join(home, '.cache', 'digib00age-reader-solid'));
    assert.equal(solidFolderFor({ platform: 'linux', temp: '/tmp', home, env: { XDG_CACHE_HOME: '/c' } }), join('/c', 'digib00age-reader-solid'));
    assert.equal(solidFolderFor({ platform: 'win32', temp: 'T', home, env: {} }), join('T', 'digib00age-reader-solid'));
  });

  test('a solid RAR5 whose pages come to more than the budget is not opened', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'solid-budget.cbr');
      await writeFile(path, rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('first')), rar5Stored('2.jpg', bytes('second')), rar5End()]));
      await assert.rejects(comics(folder, { solidBudget: 10 }).open(path), { message: /too large to open/ });
      const files = comics(folder, { solidBudget: 11 });
      const { token } = await files.open(path);
      assert.equal(new TextDecoder().decode((await files.page(token, 1)).bytes), 'second');
      await closed(files, folder, token);
    });
  });

  test('a page with the same name twice is refused rather than shown joined', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'twice.cbr');
      await writeFile(path, rar5Archive([rar5Main(), rar5Stored('1.jpg', bytes('old')), rar5Stored('1.jpg', bytes('new')), rar5End()]));
      const files = comics(folder);
      const { token } = await files.open(path);
      await assert.rejects(files.page(token, 0), { message: "This page couldn't be read from the comic." });
    });
  });

  test('a file in a folder whose name has characters from other languages and an emoji reads', async () => {
    await withFolder(async (folder) => {
      const dir = join(folder, '日本語 フォルダ 😀 Ünï');
      await mkdir(dir);
      const path = join(dir, 'テスト 😀.cbr');
      await writeFile(path, rar5Archive([rar5Main(), rar5Stored('1.jpg', bytes('one')), rar5Stored('2.jpg', bytes('two')), rar5End()]));
      const files = comics(folder);
      const { token } = await files.open(path);
      assert.equal(new TextDecoder().decode((await files.page(token, 1)).bytes), 'two');
      // A solid one takes the same road.
      const solid = join(dir, 'solid 😀.cbr');
      await writeFile(solid, rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('one')), rar5Stored('2.jpg', bytes('two')), rar5End()]));
      const again = await files.open(solid);
      assert.equal(new TextDecoder().decode((await files.page(again.token, 1)).bytes), 'two');
    });
  });

  test('reading ahead fills the memory of pages for a RAR as it does for a zip', async () => {
    await withFolder(async (folder) => {
      const cache = new PageCache();
      const files = comics(folder, { cache });
      const { token } = await files.open(join(FIXTURES, 'nested_mixed_case_rar5.cbr'));
      await files.page(token, 0);
      for (let i = 0; i < 100 && cache.size === 0; i++) await new Promise((r) => setTimeout(r, 20));
      assert.ok(cache.size > 0);
    });
  });

  test('what an earlier run left in the folder is deleted at start', async () => {
    await withFolder(async (folder) => {
      const left = join(folder, 'solid');
      await mkdir(join(left, 'oldtoken'), { recursive: true });
      await writeFile(join(left, 'oldtoken', '0'), 'x');
      await LocalComics.deleteLeftovers(left);
      assert.equal(existsSync(left), false);
      await LocalComics.deleteLeftovers(left); // nothing there: no complaint
    });
  });

  test('every page of a real-sized comic checks out against the list (the comics in the Downloads folder, if they are there)', async (t) => {
    const dir = join(process.env.USERPROFILE ?? process.env.HOME ?? '', 'Downloads', 'comics');
    if (!existsSync(dir)) return t.skip('no comics folder');
    const cbrs = (await readdir(dir)).filter((f) => f.toLowerCase().endsWith('.cbr'));
    if (cbrs.length === 0) return t.skip('no .cbr there');
    await withFolder(async (folder) => {
      const files = comics(folder);
      for (const name of cbrs) {
        const { token, pageCount } = await files.open(join(dir, name));
        // Every page is checked against its stored size and CRC-32 as it is unpacked; asking for them is the test.
        const fingerprint = (await files.open(join(dir, name))).fingerprint;
        assert.match(fingerprint, /^[0-9a-f]{64}$/);
        for (let i = 0; i < pageCount; i++) assert.ok((await files.page(token, i)).bytes.length > 0, `${name} page ${i}`);
        files.close(token);
      }
    });
  });
});

describe('a .cbr that cannot be read says why, in the words the cards use', () => {
  const asked = async (name: string): Promise<string> => {
    const files = new LocalComics({ bsdtar: async () => ({ command: 'unused', version: '0' }) });
    try {
      await files.open(join(FIXTURES, name));
    } catch (error) {
      return (error as Error).message;
    }
    return 'opened';
  };

  test('password, split set, solid RAR4, no checksums and damaged', async () => {
    assert.equal(await asked('password_rar5.cbr'), "This comic is locked with a password, which the app can't use.");
    assert.equal(await asked('hidden_list_rar4.cbr'), "This comic is locked with a password, which the app can't use.");
    assert.equal(await asked('multi_part1_rar5.cbr'), "This is one part of a comic split across several files. The app can't read split files.");
    assert.equal(
      await asked('solid_rar4.cbr'),
      "This CBR uses an old kind of RAR (solid RAR4) that can't be opened a page at a time. Convert it to CBZ on your server with Convert Archives.",
    );
    assert.match(await asked('blake2_rar5.cbr'), /without the page checksums \(CRC-32\) the app needs to tell comics apart\. Convert it to CBZ/);
    assert.equal(await asked('cut_off_rar4.cbr'), "This file looks damaged or cut short, so the app can't read it.");
  });
});

describe('the cover of a .cbr', { skip }, () => {
  const comicWith = async (folder: string, name: string, blocks: number[][]): Promise<string> => {
    const path = join(folder, name);
    await writeFile(path, rar5Archive([rar5Main(), ...blocks, rar5End()]));
    return path;
  };
  const find = async (): Promise<Bsdtar> => realBsdtar!;

  test('is its first page, unpacked', async () => {
    await withFolder(async (folder) => {
      const path = await comicWith(folder, 'a.cbr', [rar5Stored('2.jpg', bytes('second')), rar5Stored('1.jpg', bytes('first'))]);
      const facts = await inspectComic(path, { bsdtar: find });
      assert.equal(facts.pageCount, 2);
      assert.equal(new TextDecoder().decode(facts.cover!), 'first', 'the first by name, not by position');
    });
  });

  test('is the first page of a RAR4 too', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'four.cbr');
      await writeFile(path, rar4Archive([rar4Main(), rar4Stored('1.jpg', bytes('first four')), rar4End()]));
      assert.equal(new TextDecoder().decode((await inspectComic(path, { bsdtar: find })).cover!), 'first four');
    });
  });

  test('is the plain stand-in for a solid RAR5, whose first page can take most of the file to reach', async () => {
    await withFolder(async (folder) => {
      const path = join(folder, 'solid.cbr');
      await writeFile(path, rar5Archive([rar5Main({ solid: true }), rar5Stored('1.jpg', bytes('first')), rar5End()]));
      const facts = await inspectComic(path, { bsdtar: find });
      assert.equal(facts.cover, null);
      assert.equal(facts.pageCount, 1, 'but it is a comic like any other');
    });
  });

  test('is left out, and the comic still reads, when there is no bsdtar, or the page is wrong', async () => {
    await withFolder(async (folder) => {
      const good = await comicWith(folder, 'good.cbr', [rar5Stored('1.jpg', bytes('first'))]);
      assert.equal((await inspectComic(good)).cover, null, 'no program given');
      const missing = async (): Promise<Bsdtar> => Promise.reject(new UnpackerUnavailable('missing'));
      const facts = await inspectComic(good, { bsdtar: missing });
      assert.deepEqual([facts.cover, facts.pageCount], [null, 1]);

      const wrong = await comicWith(folder, 'wrong.cbr', [rar5Stored('1.jpg', bytes('first'), 99)]);
      assert.equal((await inspectComic(wrong, { bsdtar: find })).cover, null);
    });
  });

  test('reaches the card: the details reader keeps a cover for a .cbr, and none, without trying again, when bsdtar is missing', async () => {
    await withFolder(async (folder) => {
      const path = await comicWith(folder, 'a.cbr', [rar5Stored('1.jpg', bytes('first'))]);
      const made: string[] = [];
      const makeCover = async (fingerprint: string, page: Uint8Array): Promise<string | null> => {
        made.push(new TextDecoder().decode(page));
        const kept = join(folder, `${fingerprint}.png`);
        await writeFile(kept, page);
        return kept;
      };
      const details = new FileDetailsReader(new DeviceStore(':memory:'), { makeCover, bsdtar: find });
      const read = await details.read(path, 1, 1);
      assert.equal(read?.pageCount, 1);
      assert.deepEqual(made, ['first']);
      assert.ok(read?.coverPath);

      const without = new FileDetailsReader(new DeviceStore(':memory:'), { makeCover, bsdtar: async () => Promise.reject(new UnpackerUnavailable('missing')) });
      const bare = await without.read(path, 1, 1);
      assert.equal(bare?.pageCount, 1, 'still listed and readable');
      assert.equal(bare?.coverPath, null);
      assert.equal(made.length, 1, 'no cover was made');
    });
  });
});

test('the checksum used to check a page is the one the list gives', () => {
  // The list's CRC-32 is the ordinary one: this is what bsdtar's output is held to.
  assert.equal(crc32(bytes('123456789')), 0xcbf43926);
  void rar5File;
});
