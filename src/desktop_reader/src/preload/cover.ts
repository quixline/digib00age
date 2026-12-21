// The hidden window that shrinks covers (security review, 21 December 2026, finding 3). A cover is the first page of a comic
// that may never have been opened, from any folder being watched, so its picture is decoded here, in a sandboxed renderer
// with no way to the app, and never in the main process. The main process hands over a port; pages come in on it and PNGs
// (or null, for something that isn't a picture) go back. Nothing is put on the page and nothing is exposed to it.
import { ipcRenderer } from 'electron';

interface Job {
  id: number;
  page: Uint8Array;
  width: number;
}

/** The page as a PNG no wider than [width], or null if it isn't a picture this window can read. */
async function shrink(page: Uint8Array, width: number): Promise<Uint8Array | null> {
  const bitmap = await createImageBitmap(new Blob([page as Uint8Array<ArrayBuffer>]));
  try {
    const scale = Math.min(1, width / bitmap.width);
    const w = Math.max(1, Math.round(bitmap.width * scale));
    const h = Math.max(1, Math.round(bitmap.height * scale));
    const canvas = new OffscreenCanvas(w, h);
    const context = canvas.getContext('2d');
    if (!context) return null;
    context.imageSmoothingQuality = 'high';
    context.drawImage(bitmap, 0, 0, w, h);
    const png = await canvas.convertToBlob({ type: 'image/png' });
    return new Uint8Array(await png.arrayBuffer());
  } finally {
    bitmap.close();
  }
}

ipcRenderer.once('coverPort', (event) => {
  const [port] = event.ports;
  if (!port) return;
  port.onmessage = async ({ data }: MessageEvent<Job>) => {
    let png: Uint8Array | null = null;
    try {
      png = await shrink(data.page, data.width);
    } catch {
      png = null;
    }
    port.postMessage({ id: data.id, png });
  };
  port.start();
});
