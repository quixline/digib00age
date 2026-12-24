// The sort bar over Local files (v2.18 Item 7, board 8): the organising bar's look and words, cut down to what a comic on
// this PC can be sorted and filtered by.
import { Dropdown } from '../browse/Dropdown.tsx';
import type { Choice } from '../browse/Dropdown.tsx';
import { Icon } from '../reader/icons.tsx';
import { clearLocalAll, clearLocalChip, LOCAL_SORTS, localChips, withLocalSort } from './localsort.ts';
import type { LocalFilterOptions, LocalOrganise, LocalSortKey } from './localsort.ts';

interface Props {
  value: LocalOrganise;
  options: LocalFilterOptions;
  /** Favourites are the server's: with none set there is nothing for the button to keep. */
  server: boolean;
  disabled: boolean;
  onChange(next: LocalOrganise): void;
}

const any = (label: string): Choice => ({ value: '', label });
const list = (values: string[]): Choice[] => values.map((v) => ({ value: v, label: v }));

export function LocalSortBar({ value, options, server, disabled, onChange }: Props) {
  const set = (change: Partial<LocalOrganise>) => onChange({ ...value, ...change });
  const chips = localChips(server ? value : { ...value, favourites: false });
  const sortLabel = LOCAL_SORTS.find((s) => s.value === value.sort)?.label ?? '';
  return (
    <div class="organise local-sort">
      <div class="bar" role="toolbar" aria-label="Sort and filter the comics on this PC">
        <Dropdown label={`Sort: ${sortLabel}`} choices={LOCAL_SORTS} value={value.sort} disabled={disabled} onChoose={(v) => onChange(withLocalSort(value, v as LocalSortKey))} />
        <button
          type="button"
          class="bar-item icon"
          disabled={disabled}
          aria-label={value.desc ? 'Sorted high to low. Switch to low to high' : 'Sorted low to high. Switch to high to low'}
          title={value.desc ? 'High to low' : 'Low to high'}
          onClick={() => set({ desc: !value.desc })}
        >
          <Icon size={15}>{value.desc ? <path d="M12 5v14M6 13l6 6 6-6" /> : <path d="M12 19V5M6 11l6-6 6 6" />}</Icon>
        </button>
        <span class="divider" />
        {server && (
          <button type="button" class={`bar-item${value.favourites ? ' favourite-on' : ''}`} aria-pressed={value.favourites} disabled={disabled} onClick={() => set({ favourites: !value.favourites })}>
            ★ Favourites
          </button>
        )}
        <Dropdown label="Format" active={!!value.format} disabled={disabled} value={value.format} choices={[any('Any format'), ...list(options.formats)]} onChoose={(v) => set({ format: v })} />
        <Dropdown label="Genre" active={!!value.genre} disabled={disabled} value={value.genre} choices={[any('Any genre'), ...list(options.genres)]} onChoose={(v) => set({ genre: v })} />
        <Dropdown label="Year" active={!!value.year} disabled={disabled} value={value.year} choices={[any('Any year'), ...list(options.years)]} onChoose={(v) => set({ year: v })} />
      </div>
      {chips.length > 0 && (
        <div class="chips">
          {chips.map((chip) => (
            <span class="chip" key={chip.id}>
              {chip.label}
              <button type="button" aria-label={`Remove ${chip.label}`} onClick={() => onChange(clearLocalChip(value, chip.id))}>×</button>
            </span>
          ))}
          <button type="button" class="clear-all" onClick={() => onChange(clearLocalAll(value))}>Clear All Filters</button>
        </div>
      )}
    </div>
  );
}
