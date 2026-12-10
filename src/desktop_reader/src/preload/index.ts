// The only things the window can ask for. Nothing else of Electron reaches it.
import { contextBridge, ipcRenderer } from 'electron';
import type { ReaderApi, Settings } from '../shared/types.ts';

const api: ReaderApi = {
  getAppInfo: () => ipcRenderer.invoke('getAppInfo'),
  openRuntimeLicences: () => ipcRenderer.invoke('openRuntimeLicences'),
  getSettings: () => ipcRenderer.invoke('getSettings'),
  updateSettings: (patch) => ipcRenderer.invoke('updateSettings', patch),
  onSettings(callback) {
    const listener = (_event: unknown, settings: Settings) => callback(settings);
    ipcRenderer.on('settings', listener);
    return () => ipcRenderer.removeListener('settings', listener);
  },
};

contextBridge.exposeInMainWorld('reader', api);
