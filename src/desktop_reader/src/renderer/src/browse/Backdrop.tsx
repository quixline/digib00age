/** The cover, blurred and faded into the page behind a series or issue header. [issue] draws it as an issue page's. */
export function Backdrop({ cover, height, issue }: { cover: string | null; height: number; issue?: boolean }) {
  if (!cover) return null;
  return (
    <div class={`backdrop${issue ? ' issue' : ''}`} style={{ height: `${height}px` }} aria-hidden="true">
      <img src={cover} alt="" draggable={false} />
      <div class="backdrop-fade" />
    </div>
  );
}
