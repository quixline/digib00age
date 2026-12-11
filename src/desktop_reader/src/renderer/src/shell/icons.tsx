// The side menu's and top bar's icons, drawn as in the approved mock-up: stroked lines on a 24 px grid.
import { Icon } from '../reader/icons.tsx';

export const HomeIcon = () => <Icon size={18}><path d="M3 11l9-8 9 8v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1z" /></Icon>;
export const GridIcon = () => <Icon size={18}><rect x="3" y="3" width="7" height="7" /><rect x="14" y="3" width="7" height="7" /><rect x="3" y="14" width="7" height="7" /><rect x="14" y="14" width="7" height="7" /></Icon>;
export const BookIcon = () => <Icon size={18}><path d="M4 4h6a3 3 0 0 1 3 3v13a2 2 0 0 0-2-2H4z" /><path d="M20 4h-6a3 3 0 0 0-3 3v13a2 2 0 0 1 2-2h7z" /></Icon>;
export const LayersIcon = () => <Icon size={18}><path d="M12 3l9 5-9 5-9-5z" /><path d="M3 13l9 5 9-5" /></Icon>;
export const SidebarIcon = () => <Icon size={18}><rect x="3" y="4" width="18" height="16" rx="2" /><path d="M9 4v16" /></Icon>;
export const SearchIcon = () => <Icon size={16}><circle cx="11" cy="11" r="7" /><path d="M21 21l-4.3-4.3" /></Icon>;
export const CloseIcon = () => <Icon size={14}><path d="M6 6l12 12M18 6L6 18" /></Icon>;
