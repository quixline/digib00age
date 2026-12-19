// The only things the window can ask for. Nothing else of Electron reaches it.
import { contextBridge, ipcRenderer } from 'electron';
import type { ReaderApi, Status } from '../shared/types.ts';

const api: ReaderApi = {
  getState: () => ipcRenderer.invoke('getState'),
  chooseReader: () => ipcRenderer.invoke('chooseReader'),
  clearReader: () => ipcRenderer.invoke('clearReader'),
  addServer: (text) => ipcRenderer.invoke('addServer', text),
  removeServer: (origin) => ipcRenderer.invoke('removeServer', origin),
  testServer: (origin) => ipcRenderer.invoke('testServer', origin),
  copyReport: () => ipcRenderer.invoke('copyReport'),
  reportProblem: () => ipcRenderer.invoke('reportProblem'),
  showLogs: () => ipcRenderer.invoke('showLogs'),
  onStatus(callback) {
    const listener = (_event: unknown, status: Status) => callback(status);
    ipcRenderer.on('status', listener);
    return () => ipcRenderer.removeListener('status', listener);
  },
};

contextBridge.exposeInMainWorld('reader', api);
