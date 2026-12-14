// What sits on a cover (dev/docs/STYLE_SPEC.md): the favourite star, the review flag and the progress bar. The styles
// are the ones the web shares, design/components.css.
import { FlagIcon, StarIcon } from '../shell/icons.tsx';

interface CoverMarksProps {
  favourite?: boolean;
  favouriteLabel?: string;
  flagged?: boolean;
  /** How full the bar is, 0 to 100; null or left out for no bar. */
  percent?: number | null;
}

export function CoverMarks({ favourite, favouriteLabel = 'Favourite', flagged, percent = null }: CoverMarksProps) {
  const progress = percent === 100 ? 'Read' : `${percent}% read`;
  return (
    <>
      {favourite && <span class="dg-mark dg-fav" title={favouriteLabel} role="img" aria-label={favouriteLabel}><StarIcon /></span>}
      {flagged && <span class="dg-mark dg-flag" title="Flagged for review" role="img" aria-label="Flagged for review"><FlagIcon /></span>}
      {percent !== null && <span class="dg-bar" role="img" aria-label={progress}><span style={{ width: `${percent}%` }} /></span>}
    </>
  );
}
