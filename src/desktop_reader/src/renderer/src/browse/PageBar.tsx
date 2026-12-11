import { ChevronLeft, ChevronRight } from '../reader/icons.tsx';
import { pageWindow } from './organise.ts';

interface Props {
  page: number;
  pages: number;
  onPage(page: number): void;
}

/** ‹ 1 2 3 … 7 ›, under the cards. Nothing at all when there is only one page. */
export function PageBar({ page, pages, onPage }: Props) {
  if (pages <= 1) return null;
  const shown = pageWindow(page, pages);
  return (
    <nav class="page-bar" aria-label="Pages">
      <button type="button" class="page-step" aria-label="Previous page" disabled={page <= 1} onClick={() => onPage(page - 1)}>
        <ChevronLeft size={16} />
      </button>
      {shown.map((n, i) => (
        <>
          {i > 0 && n - shown[i - 1] > 1 && <span class="page-gap" aria-hidden="true">…</span>}
          <button type="button" class={`page-num${n === page ? ' current' : ''}`} aria-current={n === page ? 'page' : undefined} onClick={() => onPage(n)}>
            {n}
          </button>
        </>
      ))}
      <button type="button" class="page-step" aria-label="Next page" disabled={page >= pages} onClick={() => onPage(page + 1)}>
        <ChevronRight size={16} />
      </button>
    </nav>
  );
}
