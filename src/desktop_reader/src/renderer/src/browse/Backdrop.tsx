/** The cover, blurred and faded into the page behind a series or issue header. */
export function Backdrop({ cover, height }: { cover: string | null; height: number }) {
  if (!cover) return null;
  return (
    <div class="backdrop" style={{ height: `${height}px` }} aria-hidden="true">
      <img src={cover} alt="" draggable={false} />
      <div class="backdrop-fade" />
    </div>
  );
}
