// The words on the status card.
import type { Settings, Status } from '../../shared/types.ts';

export interface StatusView {
  error: boolean;
  heading: string;
  detail: string;
  progress: { value: number | null; max: number | null } | null;
  offerChoose: boolean;
  /** Links waiting behind this one; shown apart, in a colour that catches the eye. */
  waiting: string;
}

const megabytes = (bytes: number) => `${Math.round(bytes / 1024 ** 2)} MB`;
const programName = (path: string) => path.split(/[\\/]/).pop()!.replace(/\.exe$/i, '');

/** The Reader program box. Clear is only for a program the person chose; the default one can't be cleared. */
export const readerField = ({ externalReader, defaultReader }: Settings) => ({
  text: externalReader ?? 'None chosen',
  canClear: !!externalReader && !defaultReader,
});

export function describeStatus(status: Status, readerPath: string | null): StatusView {
  const view = { error: false, detail: '', progress: null, offerChoose: false, waiting: '' };
  switch (status.kind) {
    case 'idle':
      return { ...view, heading: 'Waiting for a comic', detail: 'Click Read in your library, with "Reader Launcher" chosen.' };
    case 'working': {
      const { received, total } = status;
      let detail = received === undefined ? '' : megabytes(received);
      if (total !== undefined) detail += ` of ${megabytes(total)}`;
      const waiting = status.queued ? `${status.queued} more waiting` : '';
      return { ...view, heading: status.text, detail, waiting, progress: { value: total ? received! : null, max: total ?? null } };
    }
    case 'done': {
      const where = readerPath ? `In ${programName(readerPath)}. ` : '';
      return { ...view, heading: status.text, detail: `${where}This window then goes to the tray.` };
    }
    case 'error':
      return { ...view, error: true, heading: "Couldn't open that comic", detail: status.text };
    case 'placeholder':
      return {
        ...view,
        heading: "The built-in reader isn't here yet",
        detail: `It would open ${status.title} at page ${status.page}. Choose a reader program to read it now.`,
        offerChoose: true,
      };
  }
}
