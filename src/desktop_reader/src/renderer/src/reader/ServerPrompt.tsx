// Shown over a comic the Reader Launcher handed over from a server the reader isn't connected to (BUG-086): its place
// won't reach that server until it is. It comes up before anything is read, so connecting opens the comic at the
// server's place. Enter connects, Esc or "Not now" leaves it. The keys are the reader's.
export function ServerPrompt({ from, connected, busy, onLater, onConnect }: { from: string; connected: string | null; busy: boolean; onLater: () => void; onConnect: () => void }) {
  return (
    <div class="rd-prompt-shade" role="presentation">
      <div class="rd-prompt rd-prompt-server" role="dialog" aria-modal="true" aria-labelledby="rd-server-title">
        <h2 id="rd-server-title">{connected === null ? 'Not connected to your server' : 'Connected to a different server'}</h2>
        <p>
          This comic came from <b>{from}</b>
          {connected === null ? '.' : <>, but the reader is connected to <b>{connected}</b>.</>} {connected === null ? 'Connect' : 'Switch'} to open it where you
          left off. Until then your place is only saved on this PC.
        </p>
        <div class="rd-prompt-buttons">
          <button class="rd-prompt-stay" disabled={busy} onClick={onLater}>
            Not now
            <kbd>Esc</kbd>
          </button>
          <button class="rd-prompt-next" disabled={busy} onClick={onConnect}>
            {connected === null ? 'Connect' : 'Switch'}
            <kbd>Enter</kbd>
          </button>
        </div>
      </div>
    </div>
  );
}
