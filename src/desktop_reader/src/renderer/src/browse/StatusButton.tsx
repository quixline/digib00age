import type { ReadStatus } from '../../../shared/types.ts';

/** The round read-state mark at the end of an issue row: a tick for read, half full for part-read, empty for unread. Click to flip read and unread. */
export function StatusButton({ status, onToggle, disabled }: { status: ReadStatus; onToggle(): void; disabled?: boolean }) {
  const label = status === 'read' ? 'Read. Mark as unread' : status === 'reading' ? 'Part read. Mark as read' : 'Unread. Mark as read';
  return (
    <button
      type="button"
      class={`status-btn ${status}`}
      aria-label={label}
      title={label}
      disabled={disabled}
      onClick={(event) => {
        event.stopPropagation();
        onToggle();
      }}
      onKeyDown={(event) => event.stopPropagation()}
    >
      {status === 'read' && (
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12l5 5 9-10" /></svg>
      )}
      {status === 'reading' && <span class="half" />}
    </button>
  );
}
