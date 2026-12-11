// A title in the library: a card in the grid, or a row in the list. Where a page passes `onOpen`, the card opens
// the series or issue page (v2.12 Item 4, step 4); without it the card only shows.
import type { FolderEntry, LibraryCard } from '../../../shared/types.ts';
import { Icon } from '../reader/icons.tsx';
import { countWords, folderCountWords, progressPercent, readState } from './organise.ts';

function Stars({ rating }: { rating: number | null }) {
  if (!rating) return null;
  return <span class="stars" role="img" aria-label={`${rating} out of 5 stars`}>{'★'.repeat(rating)}</span>;
}

function Cover({ card, large }: { card: LibraryCard; large?: boolean }) {
  const state = readState(card);
  const progress = progressPercent(card);
  return (
    <div class={`cover${large ? ' large' : ''}`}>
      {card.cover ? <img src={card.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="no-cover">{card.name}</span>}
      {card.favourite && <span class="fav-mark" title="Favourite" aria-label="Favourite">★</span>}
      {state === 'read' && <span class="read-dot done" title="Read" aria-label="Read" />}
      {state === 'unread' && <span class="read-dot" title="Unread" aria-label="Unread" />}
      {state === 'progress' && progress > 0 && progress < 100 && (
        <span class="progress" role="img" aria-label={`${progress}% read`}><span style={{ width: `${progress}%` }} /></span>
      )}
    </div>
  );
}

interface Openable {
  card: LibraryCard;
  /** Opens what the card is: its series or its issue. A card with no way to open is only shown. */
  onOpen?(card: LibraryCard): void;
}

/** Props that make a card a button for the keyboard and the mouse. */
function opening(card: LibraryCard, onOpen?: (card: LibraryCard) => void) {
  if (!onOpen) return {};
  return {
    role: 'button' as const,
    tabIndex: 0,
    onClick: () => onOpen(card),
    onKeyDown: (event: KeyboardEvent) => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        onOpen(card);
      }
    },
  };
}

/** In Folder View's search results, a comic part-read says where it has got to: "12 / 120". */
function partRead(card: LibraryCard): string | null {
  return card.where && card.pageCount && card.currentPage > 0 && readState(card) === 'progress' ? `${card.currentPage} / ${card.pageCount}` : null;
}

export function GridCard({ card, onOpen }: Openable) {
  const ribbon = [card.year, card.genres[0]].filter(Boolean).join(' · ');
  const count = [countWords(card), partRead(card)].filter(Boolean).join(' · ');
  return (
    <div class={`card${onOpen ? ' openable' : ''}`} {...opening(card, onOpen)}>
      <Cover card={card} />
      <div class="card-title" title={card.name}>{card.name}</div>
      {ribbon && <div class="card-meta">{ribbon}</div>}
      <div class="card-count">
        {count && <span>{count}</span>}
        <Stars rating={card.rating} />
      </div>
      {card.where && <div class="card-where" title={card.where}>{card.where}</div>}
    </div>
  );
}

export function ListRow({ card, onOpen }: Openable) {
  const state = readState(card);
  const count = countWords(card);
  const head = [count, card.year].filter(Boolean).join(' · ');
  const credits = [card.publisher, card.writers[0]].filter(Boolean).join(' · ');
  const percent = progressPercent(card);
  return (
    <div {...opening(card, onOpen)} class={`row${state === 'read' ? ' is-read' : ''}${onOpen ? ' openable' : ''}`}>
      <span class={`row-stripe${state === 'read' ? '' : ' live'}`} />
      <Cover card={card} large />
      <div class="row-body">
        <div class="row-title">
          <span title={card.name}>{card.name}</span>
          <Stars rating={card.rating} />
        </div>
        {head && <div class="row-head">{head}</div>}
        {card.summary && <p class="row-summary">{card.summary}</p>}
        {card.genres.length > 0 && <div class="row-genres">{card.genres.join(', ')}</div>}
        {credits && <div class="row-credits">{credits}</div>}
        {card.where && <div class="row-credits" title={card.where}>{card.where}</div>}
        {state === 'progress' && percent > 0 && <div class="row-credits">{partRead(card) ? `${partRead(card)} · ${percent}% read` : `${percent}% read`}</div>}
      </div>
      {card.unreadCount > 0 && state !== 'read' && <span class="unread-pill" title={`${card.unreadCount} unread`}>{card.unreadCount}</span>}
    </div>
  );
}

function FolderIcon({ size }: { size: number }) {
  return (
    <Icon size={size} width={1.4}>
      <path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" />
    </Icon>
  );
}

interface FolderProps {
  folder: FolderEntry;
  onOpen(folder: FolderEntry): void;
}

function openingFolder(folder: FolderEntry, onOpen: (folder: FolderEntry) => void) {
  return {
    role: 'button' as const,
    tabIndex: 0,
    onClick: () => onOpen(folder),
    onKeyDown: (event: KeyboardEvent) => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        onOpen(folder);
      }
    },
  };
}

/** A folder in the grid: a cover from somewhere under it (or a folder mark), its name, its years and how many issues it holds. */
export function FolderCard({ folder, onOpen }: FolderProps) {
  return (
    <div class="card openable folder-card" {...openingFolder(folder, onOpen)}>
      <div class="cover">
        {folder.cover ? <img src={folder.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="folder-mark"><FolderIcon size={56} /></span>}
        {folder.hasFavourite && <span class="fav-mark" title="Has a favourite" aria-label="Has a favourite">★</span>}
      </div>
      <div class="card-title" title={folder.name}>{folder.name}</div>
      <div class="card-meta">{folderCountWords(folder)}</div>
    </div>
  );
}

/** A folder in the list. */
export function FolderRow({ folder, onOpen }: FolderProps) {
  return (
    <div class="row openable folder-row" {...openingFolder(folder, onOpen)}>
      <span class="row-stripe" />
      <div class="cover large">
        {folder.cover ? <img src={folder.cover} alt="" loading="lazy" decoding="async" draggable={false} /> : <span class="folder-mark"><FolderIcon size={28} /></span>}
      </div>
      <div class="row-body">
        <div class="row-title"><span title={folder.name}>{folder.name}</span></div>
        <div class="row-head">{folderCountWords(folder)}</div>
      </div>
    </div>
  );
}

