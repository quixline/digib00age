// The states Browse and Home share: loading, and "can't reach the server" with Retry.
export function Loading({ what }: { what: string }) {
  return (
    <div class="browse-state" role="status">
      <span class="spinner" aria-hidden="true" />
      {what}
    </div>
  );
}

export function Trouble({ server, problem, onRetry }: { server: string; problem: string; onRetry(): void }) {
  return (
    <div class="browse-state">
      <h2>Can't reach {server}</h2>
      <p>{problem} Check the address in Settings, or that the server is running.</p>
      <button type="button" class="primary" onClick={onRetry}>Retry</button>
    </div>
  );
}
