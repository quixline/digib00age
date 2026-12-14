// The reader's icons, drawn as in the approved mock-up: stroked lines, 24 px grid.
import type { ComponentChildren } from 'preact';

export function Icon({ size, children, width = 1.8, fill = false }: { size: number; children: ComponentChildren; width?: number; fill?: boolean }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill={fill ? 'currentColor' : 'none'} stroke="currentColor" stroke-width={width} stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      {children}
    </svg>
  );
}

// tokens:icons-reader
export const ChevronLeft = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M15 5l-7 7 7 7" /></Icon>;
export const ChevronRight = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M9 5l7 7-7 7" /></Icon>;
export const ChevronDown = ({ size = 14 }: { size?: number }) => <Icon size={size}><path d="M6 9l6 6 6-6" /></Icon>;
export const ArrowLeft = ({ size = 16 }: { size?: number }) => <Icon size={size}><path d="M19 12H5" /><path d="M12 5l-7 7 7 7" /></Icon>;
export const Minus = ({ size = 16 }: { size?: number }) => <Icon size={size}><path d="M5 12h14" /></Icon>;
export const Plus = ({ size = 16 }: { size?: number }) => <Icon size={size}><path d="M12 5v14M5 12h14" /></Icon>;
export const Check = ({ size = 15 }: { size?: number }) => <Icon size={size} width={2.2}><path d="M5 12l5 5 9-10" /></Icon>;
export const FullScreen = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5" /></Icon>;
export const ScrollMode = ({ size = 15 }: { size?: number }) => <Icon size={size}><path d="M12 4v16M8 8l4-4 4 4M8 16l4 4 4-4" /></Icon>;
export const PageMode = ({ size = 15 }: { size?: number }) => <Icon size={size}><rect x="6" y="3" width="12" height="18" rx="1.5" /></Icon>;
// end tokens
