// "Issue complete": offered when the reader deliberately steps past the last page and the server has a next issue
// (the approved v2.12 Item 0 mock-up). Enter takes it, Esc or "Stay here" leaves it. The keys are the reader's.
import { useEffect, useState } from 'preact/hooks';
import { Check } from './icons.tsx';

export function NextPrompt({ issue, busy, onStay, onNext }: { issue: number; busy: boolean; onStay: () => void; onNext: () => void }) {
  const [label, setLabel] = useState<string | null>(null);
  useEffect(() => {
    let current = true;
    void window.reader.getIssueLabel(issue).then((name) => current && setLabel(name));
    return () => {
      current = false;
    };
  }, [issue]);

  return (
    <div class="rd-prompt-shade" role="presentation">
      <div class="rd-prompt" role="dialog" aria-modal="true" aria-labelledby="rd-prompt-title">
        <div class="rd-prompt-tick"><Check size={26} /></div>
        <h2 id="rd-prompt-title">Issue complete</h2>
        <p>{label ? `Up next: ${label}` : 'Up next: the next issue'}</p>
        <div class="rd-prompt-buttons">
          <button class="rd-prompt-stay" disabled={busy} onClick={onStay}>Stay here</button>
          <button class="rd-prompt-next" disabled={busy} onClick={onNext}>
            Next issue
            <kbd>Enter</kbd>
          </button>
        </div>
      </div>
    </div>
  );
}
