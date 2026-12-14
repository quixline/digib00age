// Home's strips (GET /api/home/strips): rows of covers, each cover one issue. Read field by field, like the library,
// so an old server or one bad card never blanks Home.
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { HomeCard, HomeStrip } from '../../shared/types.ts';
import { getJson } from './api.ts';
import { coverAddress, parseFieldScope } from './library.ts';

const TIMEOUT_MS = 30_000;

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;
const text = (value: unknown): string | null => (typeof value === 'string' && value.trim() !== '' ? value : null);
const whole = (value: unknown): number | null => (typeof value === 'number' && Number.isSafeInteger(value) ? value : null);

export function toHomeCard(raw: unknown): HomeCard | null {
  if (!isObject(raw)) return null;
  const id = whole(raw.id);
  const name = text(raw.series);
  if (id === null || id <= 0 || name === null) return null;
  const status = raw.read_status;
  const current = whole(raw.current_page);
  const rating = whole(raw.personal_rating);
  return {
    id,
    name,
    number: text(raw.number),
    year: whole(raw.year),
    genres: Array.isArray(raw.genres) ? raw.genres.filter((g): g is string => typeof g === 'string' && g !== '') : [],
    formatGroup: text(raw.format_group) ?? 'Series',
    cover: coverAddress(raw.cover_path),
    readStatus: status === 'read' || status === 'reading' ? status : 'unread',
    pageCount: whole(raw.page_count),
    currentPage: current !== null && current > 0 ? current : 0,
    favourite: raw.favorites === true,
    flagged: raw.flagged_for_review === true,
    rating: rating !== null && rating >= 1 && rating <= 5 ? rating : null,
  };
}

/** The strips in an answer, or null if it isn't one. A strip with no usable covers is left out, as the web does. */
export function parseStrips(data: unknown): HomeStrip[] | null {
  if (!isObject(data) || !Array.isArray(data.strips)) return null;
  return data.strips.flatMap((raw): HomeStrip[] => {
    if (!isObject(raw)) return [];
    const id = whole(raw.id);
    const title = text(raw.title);
    if (id === null || title === null || !Array.isArray(raw.items)) return [];
    const items = raw.items.flatMap((item) => {
      const card = toHomeCard(item);
      return card ? [card] : [];
    });
    // A strip the admin added from a field or a folder opens its full list from its heading.
    const scope =
      raw.basis_type === 'field'
        ? parseFieldScope(raw.field_name, raw.field_value, raw.field_value_label)
        : raw.basis_type === 'folder'
          ? parseFieldScope('folder', raw.folder_path)
          : null;
    return items.length > 0 ? [{ id, title, items, scope }] : [];
  });
}

export async function fetchHomeStrips(server: string): Promise<HomeStrip[]> {
  const data = await getJson(server, '/api/home/strips', { timeoutMs: TIMEOUT_MS, notFound: "The server couldn't find its Home page." });
  const strips = parseStrips(data);
  if (!strips) throw new ShownError(`The server at ${server} gave an answer this app can't read.`);
  return strips;
}
