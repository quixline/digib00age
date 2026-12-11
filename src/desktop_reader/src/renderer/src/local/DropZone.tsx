// Dropping comics anywhere in the window opens the first and lists them all (board 28). The overlay shows only while
// files are being dragged over the window. The window only learns each file's path from the app (the browser hides it),
// and the app checks every path again before using it.
import { useEffect, useRef, useState } from 'preact/hooks';
import { Icon } from '../reader/icons.tsx';
import { dropMessage, plainError } from './folders.ts';
import './local.css';

const MESSAGE_MS = 7000;

const carriesFiles = (event: DragEvent): boolean => Array.from(event.dataTransfer?.types ?? []).includes('Files');

export function DropZone() {
  const [over, setOver] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const say = (text: string | null) => {
    if (timer.current) clearTimeout(timer.current);
    setMessage(text);
    if (text) timer.current = setTimeout(() => setMessage(null), MESSAGE_MS);
  };

  useEffect(() => {
    // Dragging over the window's children fires enter and leave on each; counting them says when it has really left.
    let depth = 0;
    const onEnter = (event: DragEvent) => {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      depth++;
      setOver(true);
    };
    const onOver = (event: DragEvent) => {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      if (event.dataTransfer) event.dataTransfer.dropEffect = 'copy';
    };
    const onLeave = (event: DragEvent) => {
      if (!carriesFiles(event)) return;
      depth = Math.max(0, depth - 1);
      if (depth === 0) setOver(false);
    };
    const onDrop = (event: DragEvent) => {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      depth = 0;
      setOver(false);
      const paths = Array.from(event.dataTransfer?.files ?? [])
        .map((file) => window.reader.pathForFile(file))
        .filter((path) => path !== '');
      window.reader.openDropped(paths).then(
        (result) => say(dropMessage(result)),
        (error) => say(plainError(error)),
      );
    };
    window.addEventListener('dragenter', onEnter);
    window.addEventListener('dragover', onOver);
    window.addEventListener('dragleave', onLeave);
    window.addEventListener('drop', onDrop);
    return () => {
      window.removeEventListener('dragenter', onEnter);
      window.removeEventListener('dragover', onOver);
      window.removeEventListener('dragleave', onLeave);
      window.removeEventListener('drop', onDrop);
      if (timer.current) clearTimeout(timer.current);
    };
  }, []);

  return (
    <>
      {over && (
        <div class="drop-overlay" aria-hidden="true">
          <div class="drop-box">
            <Icon size={40}><path d="M12 4v11M7 11l5 5 5-5M5 20h14" /></Icon>
            <div class="drop-title">Drop to read</div>
            <div class="drop-text">Drop a .cbz comic anywhere in the window to open it. Several files: the first opens, and all are added to Recent files.</div>
          </div>
        </div>
      )}
      {message && (
        <div class="drop-message" role="status">
          {message}
        </div>
      )}
    </>
  );
}
