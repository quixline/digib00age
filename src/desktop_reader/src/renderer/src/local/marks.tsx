// The small pictures for what the server said about a comic: the heart of a favourite, the stars of a rating and the server
// itself (board 31).
import { Icon } from '../reader/icons.tsx';

const HEART = 'M12 21s-7.5-4.6-9.5-9.6A5.5 5.5 0 0 1 12 6.4a5.5 5.5 0 0 1 9.5 5C19.5 16.4 12 21 12 21z';
const STAR = 'M12 3l2.7 5.8 6.3.8-4.6 4.3 1.2 6.3L12 17l-5.6 3.2 1.2-6.3L3 9.6l6.3-.8z';

export function Heart({ size }: { size: number }) {
  return (
    <svg class="heart" width={size} height={size} viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <path d={HEART} />
    </svg>
  );
}

/** Five stars, [rating] of them lit. */
export function Stars({ rating }: { rating: number }) {
  return (
    <span class="star-row" role="img" aria-label={`${rating} out of 5`}>
      {[0, 1, 2, 3, 4].map((i) => (
        <svg key={i} class={i < rating ? 'on' : 'off'} width="15" height="15" viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round" aria-hidden="true">
          <path d={STAR} />
        </svg>
      ))}
    </span>
  );
}

export function ServerIcon() {
  return (
    <Icon size={14}>
      <rect x="3" y="4" width="18" height="6" rx="1.5" />
      <rect x="3" y="14" width="18" height="6" rx="1.5" />
      <path d="M7 7h.01M7 17h.01" />
    </Icon>
  );
}
