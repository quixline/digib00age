// The side menu's and top bar's icons, drawn as in the approved mock-up: stroked lines on a 24 px grid.
import { Icon } from '../reader/icons.tsx';

// tokens:icons-shell
export const HomeIcon = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M3 11l9-8 9 8v10a1 1 0 0 1-1 1h-5v-7H9v7H4a1 1 0 0 1-1-1z" /></Icon>;
export const GridIcon = ({ size = 18 }: { size?: number }) => <Icon size={size}><rect x="3" y="3" width="7" height="7" /><rect x="14" y="3" width="7" height="7" /><rect x="3" y="14" width="7" height="7" /><rect x="14" y="14" width="7" height="7" /></Icon>;
export const BookIcon = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M4 4h6a3 3 0 0 1 3 3v13a2 2 0 0 0-2-2H4z" /><path d="M20 4h-6a3 3 0 0 0-3 3v13a2 2 0 0 1 2-2h7z" /></Icon>;
export const LayersIcon = ({ size = 18 }: { size?: number }) => <Icon size={size}><path d="M12 3l9 5-9 5-9-5z" /><path d="M3 13l9 5 9-5" /></Icon>;
export const SidebarIcon = ({ size = 18 }: { size?: number }) => <Icon size={size}><rect x="3" y="4" width="18" height="16" rx="2" /><path d="M9 4v16" /></Icon>;
export const SearchIcon = ({ size = 16 }: { size?: number }) => <Icon size={size}><circle cx="11" cy="11" r="7" /><path d="M21 21l-4.3-4.3" /></Icon>;
export const CloseIcon = ({ size = 14 }: { size?: number }) => <Icon size={size}><path d="M6 6l12 12M18 6L6 18" /></Icon>;
export const FileIcon = ({ size = 20 }: { size?: number }) => <Icon size={size}><path d="M6 3h8l5 5v13H6z" /><path d="M14 3v5h5" /></Icon>;
export const FolderIcon = ({ size = 20 }: { size?: number }) => <Icon size={size}><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" /></Icon>;
export const ServerIcon = ({ size = 20 }: { size?: number }) => <Icon size={size}><rect x="3" y="4" width="18" height="7" rx="1.5" /><rect x="3" y="13" width="18" height="7" rx="1.5" /><path d="M7 7.5h.01M7 16.5h.01" /></Icon>;
export const GearIcon = ({ size = 20 }: { size?: number }) => <Icon size={size}><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06A1.65 1.65 0 0 0 4.68 15a1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06A1.65 1.65 0 0 0 9 4.68a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06A1.65 1.65 0 0 0 19.4 9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" /></Icon>;
export const StarIcon = ({ size = 13 }: { size?: number }) => <Icon size={size} fill><g transform="matrix(1.06 0 0 1.06 -0.72 -1.25)"><path d="M12 3l2.7 5.8 6.3.8-4.6 4.3 1.2 6.3L12 17l-5.6 3.2 1.2-6.3L3 9.6l6.3-.8z" /></g></Icon>;
export const FlagIcon = ({ size = 13 }: { size?: number }) => <Icon size={size} width={2} fill><g transform="matrix(0.8 0 0 0.8 2.4 2.4)"><path d="M4 15s1-1 4-1 5 2 8 2 4-1 4-1V3s-1 1-4 1-5-2-8-2-4 1-4 1z" /><line x1="4" y1="22" x2="4" y2="15" /></g></Icon>;
// end tokens
