// The organising bar: sort, direction, grid or list, and the filters and grouping the web library has.
import { Icon } from '../reader/icons.tsx';
import { Dropdown } from './Dropdown.tsx';
import type { Choice } from './Dropdown.tsx';
import { activeChips, clearAll, clearChip, GROUPS, SORTS } from './organise.ts';
import type { SortKey } from './organise.ts';
import type { ChipId, FilterOptions, Organise } from './organise.ts';

export type View = 'grid' | 'list';

interface Props {
  value: Organise;
  options: FilterOptions;
  view: View;
  /** Nothing to organise (the screen has no titles at all). */
  disabled: boolean;
  /** What is typed in the top bar's search, shown as the first chip. */
  search: string;
  onClearSearch(): void;
  /** On a "view all" page, the page's own filter: shown as the first chip; its × and Clear All Filters leave it. */
  scope?: { label: string; onClear(): void };
  /** Folder View has no Group by (the folders already group the comics). */
  noGroup?: boolean;
  /** The sort choices; Browse's own unless given (a series' issues sort by number). */
  sorts?: { value: SortKey; label: string }[];
  onChange(next: Organise): void;
  onView(view: View): void;
}

const ANY = '';
const any = (label: string): Choice => ({ value: ANY, label });
const list = (values: string[], format: (v: string) => string = (v) => v): Choice[] => values.map((v) => ({ value: v, label: format(v) }));

export function OrganisingBar({ value, options, view, disabled, search, onClearSearch, scope, noGroup, sorts = SORTS, onChange, onView }: Props) {
  const set = (change: Partial<Organise>) => onChange({ ...value, ...change });
  const chips = activeChips(value);
  const sortLabel = sorts.find((s) => s.value === value.sort)?.label ?? '';

  return (
    <div class="organise">
      <div class="bar" role="toolbar" aria-label="Organise the library">
        <Dropdown
          label={`Sort: ${sortLabel}`}
          choices={sorts}
          value={value.sort}
          disabled={disabled}
          onChoose={(v) => set({ sort: v as Organise['sort'] })}
        />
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
        <button
          type="button"
          class="bar-item icon"
          aria-label={view === 'grid' ? 'Show as a list' : 'Show as a grid'}
          title={view === 'grid' ? 'Show as a list' : 'Show as a grid'}
          onClick={() => onView(view === 'grid' ? 'list' : 'grid')}
        >
          <Icon size={15}>
            {view === 'grid' ? <path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01" /> : <><rect x="3" y="3" width="7" height="7" /><rect x="14" y="3" width="7" height="7" /><rect x="3" y="14" width="7" height="7" /><rect x="14" y="14" width="7" height="7" /></>}
          </Icon>
        </button>
        <span class="divider" />
        <Dropdown
          label={value.stars === null ? 'Rated' : `Rated ★ ${value.stars}`}
          active={value.stars !== null}
          disabled={disabled}
          value={value.stars === null ? ANY : String(value.stars)}
          choices={[any('Any'), ...[1, 2, 3, 4, 5].map((n) => ({ value: String(n), label: `★ ${n}` }))]}
          onChoose={(v) => set({ stars: v === ANY ? null : Number(v) })}
        />
        <button type="button" class={`bar-item${value.favourites ? ' active' : ''}`} aria-pressed={value.favourites} disabled={disabled} onClick={() => set({ favourites: !value.favourites })}>
          ★ Favourites
        </button>
        <button type="button" class={`bar-item${value.flagged ? ' active' : ''}`} aria-pressed={value.flagged} disabled={disabled} onClick={() => set({ flagged: !value.flagged })}>
          Flagged
        </button>
        <span class="divider" />
        {!noGroup && (
          <>
            <Dropdown
              label="Group by"
              active={value.groupBy !== ''}
              disabled={disabled}
              value={value.groupBy}
              choices={GROUPS}
              onChoose={(v) => set({ groupBy: v as Organise['groupBy'] })}
            />
            <span class="divider" />
          </>
        )}
        <Dropdown label="Genre" active={!!value.genre} disabled={disabled} value={value.genre} choices={[any('Any genre'), ...list(options.genres)]} onChoose={(v) => set({ genre: v })} />
        <Dropdown label="Format" active={!!value.format} disabled={disabled} value={value.format} choices={[any('Any format'), ...list(options.formats)]} onChoose={(v) => set({ format: v })} />
        <Dropdown label="Decade" active={!!value.decade} disabled={disabled} value={value.decade} choices={[any('Any decade'), ...list(options.decades, (d) => `${d}s`)]} onChoose={(v) => set({ decade: v })} />
        <Dropdown label="Year" active={!!value.year} disabled={disabled} value={value.year} choices={[any('Any year'), ...list(options.years)]} onChoose={(v) => set({ year: v })} />
        <Dropdown label="Rating" active={!!value.rating} disabled={disabled} value={value.rating} choices={[any('Any rating'), ...list(options.ratings)]} onChoose={(v) => set({ rating: v })} />
        <Dropdown
          label="B&W"
          active={value.bw !== ''}
          disabled={disabled}
          value={value.bw}
          choices={[any('Any'), { value: 'yes', label: 'Black and white' }, { value: 'no', label: 'Colour' }]}
          onChoose={(v) => set({ bw: v as Organise['bw'] })}
        />
      </div>
      {(chips.length > 0 || search !== '' || scope) && (
        <div class="chips">
          {scope && (
            <span class="chip">
              {scope.label}
              <button type="button" aria-label={`Remove ${scope.label}`} onClick={scope.onClear}>×</button>
            </span>
          )}
          {search !== '' && (
            <span class="chip">
              Search: {search}
              <button type="button" aria-label={`Remove Search: ${search}`} onClick={onClearSearch}>×</button>
            </span>
          )}
          {chips.map((chip) => (
            <span class="chip" key={chip.id}>
              {chip.label}
              <button type="button" aria-label={`Remove ${chip.label}`} onClick={() => onChange(clearChip(value, chip.id as ChipId))}>×</button>
            </span>
          ))}
          <button type="button" class="clear-all" onClick={() => {
            onChange(clearAll(value));
            onClearSearch();
            scope?.onClear();
          }}>Clear All Filters</button>
        </div>
      )}
    </div>
  );
}
