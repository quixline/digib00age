// Two start-up choices, apart from Electron so they can be tested.
import { join } from 'node:path';

/**
 * How the app registers the digib00age:// link. The installed app registers itself. A copy run from the code folder
 * registers itself on Windows, pointing back at the code folder; on Linux the dev script
 * (`scripts/register-linux-dev.sh`) does that, and the app doing it too could overwrite the script's entry (review minor #9).
 */
export function protocolRegistration(packaged: boolean, platform: string): 'plain' | 'with-code-folder' | 'none' {
  if (packaged) return 'plain';
  return platform === 'win32' ? 'with-code-folder' : 'none';
}

/**
 * What the window loads. Always the built page, except that a copy run with `npm run dev` is given the dev server's address
 * (`ELECTRON_RENDERER_URL`) and loads that, so its changes show (review minor #10). Only an address on this computer counts.
 */
export function rendererTarget(options: {
  packaged: boolean;
  devUrl: string | undefined;
  pagesFolder: string;
}): { kind: 'url'; url: string } | { kind: 'file'; file: string } {
  const { devUrl } = options;
  if (!options.packaged && devUrl && URL.canParse(devUrl)) {
    const url = new URL(devUrl);
    if (['http:', 'https:'].includes(url.protocol) && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
      return { kind: 'url', url: devUrl };
    }
  }
  return { kind: 'file', file: join(options.pagesFolder, 'index.html') };
}
