// A window that asks a question has to be seen. On GNOME (Wayland) an app can't
// raise its own window, so a question can sit hidden behind other windows
// (BUG-080). When the window is still not in front a moment after asking, a
// desktop notification says so; clicking the notification is allowed to raise it.

/** How long to give the window to come forward on its own before nudging. */
export const NUDGE_AFTER_MS = 600;

export interface AttentionDeps {
  /** Whether the window is visible and has the focus. */
  isInFront(): boolean;
  /** Brings the window forward. */
  raise(): void;
  /** Shows a notification; null when the system can't. `onClick` runs when it is clicked. */
  notify(title: string, body: string, onClick: () => void): { close(): void } | null;
  /** Runs `run` once after the wait; returns a function that cancels it. */
  later(run: () => void, ms: number): () => void;
}

/**
 * Call when a question is put to the person. Returns a function to call once it
 * is answered: it cancels a notification still to come, or closes the one shown.
 */
export function watchForAttention(deps: AttentionDeps, title: string, text: string): () => void {
  let shown: { close(): void } | null = null;

  const cancelWait = deps.later(() => {
    if (deps.isInFront()) return;
    try {
      shown = deps.notify(title, `${text} Click to answer.`, () => deps.raise());
    } catch {
      // No notification service: the question is still there, just not announced.
    }
  }, NUDGE_AFTER_MS);

  return () => {
    cancelWait();
    try {
      shown?.close();
    } catch {
      // Already gone.
    }
    shown = null;
  };
}
