// "Issue complete": offered when the reader deliberately steps past the last page and there is a next issue (the approved v2.12
// Item 0 mock-up, and board 32 for a comic read from this PC). Enter takes it, Esc or "Stay here" leaves it. The keys are the reader's.
import { useEffect, useState } from 'preact/hooks';
import type { NextOffer } from '../../../shared/types.ts';
import { readerHost } from './host.ts';
import { Check } from './icons.tsx';

export function NextPrompt({ offer, busy, onStay, onNext }: { offer: NextOffer; busy: boolean; onStay: () => void; onNext: () => void }) {
  // The server's offer may not have a name yet: ask for it.
  const [asked, setAsked] = useState<string | null>(null);
  const issue = offer.source === 'server' ? offer.issue : 0;
  const needsName = offer.source === 'server' && offer.label === null;
  useEffect(() => {
    if (!needsName) return;
    let current = true;
    void readerHost().getIssueLabel(issue).then((name) => current && setAsked(name));
    return () => {
      current = false;
    };
  }, [issue, needsName]);
  const label = offer.label ?? asked;
  const onPc = offer.source === 'pc';

  return (
    <div class="rd-prompt-shade" role="presentation">
      <div class="rd-prompt" role="dialog" aria-modal="true" aria-labelledby="rd-prompt-title">
        <div class="rd-prompt-tick"><Check size={26} /></div>
        <h2 id="rd-prompt-title">Issue complete</h2>
        <p class={onPc ? 'has-more' : undefined}>{onPc ? `Up next on this PC: ${label}` : label ? `Up next: ${label}` : 'Up next: the next issue'}</p>
        {onPc && <p class="rd-prompt-why">Your server can’t be reached, so this is the next copy of the series on this PC.</p>}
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
