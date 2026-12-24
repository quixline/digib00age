// Settings, as drawn in the approved mock-up. The server address applies when Save is pressed; Go offline or online (v2.18
// Item 5), the theme, the reading mode and the titles per page apply as soon as they are chosen.
import { useEffect, useRef, useState } from 'preact/hooks';
import { TITLES_PER_PAGE } from '../../../shared/types.ts';
import type { ConnectionResult, ReadingMode, Settings, Theme } from '../../../shared/types.ts';
import { isUnprotectedAddress } from '../../../../../electron_shared/server.ts';
import { Check, Icon } from '../reader/icons.tsx';

interface Choice<T> {
  value: T;
  label: string;
}

function Segmented<T extends string | number>(props: { label: string; value: T; choices: Choice<T>[]; onChoose(value: T): void }) {
  return (
    <div class="segmented" role="radiogroup" aria-label={props.label}>
      {props.choices.map((choice) => (
        <button
          key={choice.value}
          type="button"
          role="radio"
          aria-checked={choice.value === props.value}
          class={choice.value === props.value ? 'on' : ''}
          onClick={() => props.onChoose(choice.value)}
        >
          {choice.label}
        </button>
      ))}
    </div>
  );
}

const THEMES: Choice<Theme>[] = [
  { value: 'auto', label: 'Auto' },
  { value: 'light', label: 'Light' },
  { value: 'dark', label: 'Dark' },
];
const MODES: Choice<ReadingMode>[] = [
  { value: 'scroll', label: 'Scroll' },
  { value: 'page', label: 'Page' },
];
const TITLES: Choice<number>[] = TITLES_PER_PAGE.map((n) => ({ value: n, label: String(n) }));

export function SettingsDialog({ settings, onClose }: { settings: Settings; onClose(): void }) {
  const [address, setAddress] = useState(settings.server ?? '');
  const [testing, setTesting] = useState(false);
  const [test, setTest] = useState<ConnectionResult | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const dialog = useRef<HTMLDivElement>(null);
  const field = useRef<HTMLInputElement>(null);

  useEffect(() => {
    field.current?.focus();
    field.current?.select();
  }, []);

  // A failed change is told plainly; the control keeps showing what is saved.
  async function change(patch: Parameters<typeof window.reader.updateSettings>[0]): Promise<boolean> {
    const result = await window.reader.updateSettings(patch);
    // An address that was refused stays told about until it is changed; another choice working doesn't clear it.
    if (!result.ok) setProblem(result.message);
    else if ('server' in patch) setProblem(null);
    return result.ok;
  }

  async function runTest() {
    setTesting(true);
    setTest(null);
    setTest(await window.reader.testConnection(address));
    setTesting(false);
  }

  async function save() {
    if (address.trim() === (settings.server ?? '') || (await change({ server: address }))) onClose();
  }

  // Esc leaves, and Tab stays inside the dialog.
  function onKeyDown(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    } else if (event.key === 'Tab') {
      const items = Array.from(dialog.current?.querySelectorAll<HTMLElement>('button:not([disabled]), input:not([disabled])') ?? []);
      const first = items[0];
      const last = items[items.length - 1];
      if (event.shiftKey && document.activeElement === first) (event.preventDefault(), last?.focus());
      else if (!event.shiftKey && document.activeElement === last) (event.preventDefault(), first?.focus());
    }
  }

  return (
    <div class="overlay" onKeyDown={onKeyDown}>
      <div class="dialog" role="dialog" aria-modal="true" aria-labelledby="settings-title" ref={dialog}>
        <h2 id="settings-title">Settings</h2>

        <section>
          <h3>Server</h3>
          <label class="field-label" for="server-address">digib00age server</label>
          <div class="server-row">
            <input
              id="server-address"
              ref={field}
              type="text"
              spellcheck={false}
              autocomplete="off"
              placeholder="library:9800"
              value={address}
              onInput={(event) => {
                setAddress(event.currentTarget.value);
                setTest(null);
                setProblem(null);
              }}
              onKeyDown={(event) => event.key === 'Enter' && void save()}
            />
            <button type="button" class="pill" disabled={testing || address.trim() === ''} onClick={() => void runTest()}>
              {testing ? 'Testing…' : 'Test connection'}
            </button>
            {/* Only for a saved server: there's nothing else to go offline from. */}
            {settings.server !== null &&
              (settings.offline ? (
                <button type="button" class="pill primary" onClick={() => void change({ offline: false })}>Go online</button>
              ) : (
                <button type="button" class="pill" onClick={() => void change({ offline: true })}>Go offline</button>
              ))}
          </div>
          <div class="test-result" role="status" aria-live="polite">
            {test?.ok && (
              <span class="good"><Check />Connected successfully{test.address !== address.trim() ? ` · ${test.address}` : ''}</span>
            )}
            {test && !test.ok && <span class="bad">{test.message}</span>}
          </div>
          {settings.server !== null && settings.offline && (
            <div class="warn-note" role="status">
              <Icon size={20}><path d="M2 8.5a15 15 0 0 1 20 0" /><path d="M5.5 12a10 10 0 0 1 13 0" /><path d="M9 15.5a5 5 0 0 1 6 0" /><path d="M12 19v.01" /><path d="M3 3l18 18" /></Icon>
              <div>
                <strong>Offline</strong>
                <span>
                  The app won't contact your server until you press Go online, even after it restarts. Comics on this PC still open,
                  and places you read are sent when you go back online.
                </span>
              </div>
            </div>
          )}
          {isUnprotectedAddress(address) && (
            <div class="warn-note" role="note">
              <Icon size={20}><path d="M12 3 2.5 20h19L12 3Z" /><path d="M12 10v4.5" /><path d="M12 17.5v.01" /></Icon>
              <div>
                <strong>This connection isn't encrypted</strong>
                <span>
                  This address is on the internet and starts with http://. On a shared or public network, others could see which
                  comics you read and change your reading places. If your server has https://, use that instead. Otherwise, keep to
                  your home network.
                </span>
              </div>
            </div>
          )}
        </section>

        <div class="two-up">
          <section>
            <h3>Appearance</h3>
            <div class="field-label">Theme</div>
            <Segmented label="Theme" value={settings.theme} choices={THEMES} onChoose={(theme) => void change({ theme })} />
          </section>
          <section>
            <h3>Reading</h3>
            <div class="field-label">Reading mode</div>
            <Segmented label="Reading mode" value={settings.readingMode} choices={MODES} onChoose={(readingMode) => void change({ readingMode })} />
          </section>
        </div>

        <section>
          <h3>Library</h3>
          <div class="field-label">Titles per page</div>
          <Segmented
            label="Titles per page"
            value={settings.titlesPerPage as number}
            choices={TITLES}
            onChoose={(titlesPerPage) => void change({ titlesPerPage: titlesPerPage as Settings['titlesPerPage'] })}
          />
        </section>

        {problem && <p class="bad" role="alert">{problem}</p>}

        <footer>
          <p class="muted">The server address applies when you press Save. Everything else applies as soon as you choose it.</p>
          <div class="actions">
            <button type="button" class="pill quiet" onClick={onClose}>Cancel</button>
            <button type="button" class="pill primary" onClick={() => void save()}>Save</button>
          </div>
        </footer>
      </div>
    </div>
  );
}
