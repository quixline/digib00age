// The only things the window can ask for. Nothing else of Electron reaches it.
import { contextBridge, ipcRenderer, webUtils } from 'electron';
import type { LocalChange, OpenComic, ReaderAction, ReaderApi, Settings } from '../shared/types.ts';

// Listens for something the app sends, and returns the way to stop.
function listen<T>(channel: string, callback: (value: T) => void): () => void {
  const listener = (_event: unknown, value: T) => callback(value);
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

const api: ReaderApi = {
  getAppInfo: () => ipcRenderer.invoke('getAppInfo'),
  getMenuShortcuts: () => ipcRenderer.invoke('getMenuShortcuts'),
  openRuntimeLicences: () => ipcRenderer.invoke('openRuntimeLicences'),
  getSettings: () => ipcRenderer.invoke('getSettings'),
  updateSettings: (patch) => ipcRenderer.invoke('updateSettings', patch),
  onSettings: (callback) => listen<Settings>('settings', callback),
  openFile: () => ipcRenderer.invoke('openFile'),
  closeComic: () => ipcRenderer.invoke('closeComic'),
  openIssue: (id) => ipcRenderer.invoke('openIssue', id),
  pageChanged: (page) => ipcRenderer.invoke('pageChanged', page),
  getIssueLabel: (id) => ipcRenderer.invoke('getIssueLabel', id),
  findNextIssue: () => ipcRenderer.invoke('findNextIssue'),
  connectOffered: () => ipcRenderer.invoke('connectOffered'),
  onComicOpened: (callback) => listen<OpenComic>('comicOpened', callback),
  onMenuAction: (callback) => listen<ReaderAction>('menuAction', callback),
  setFullScreen: (on) => ipcRenderer.invoke('setFullScreen', on),
  isFullScreen: () => ipcRenderer.invoke('isFullScreen'),
  onFullScreen: (callback) => listen<boolean>('fullScreen', callback),
  getNavigation: () => ipcRenderer.invoke('getNavigation'),
  getLibrary: (scope) => ipcRenderer.invoke('getLibrary', scope),
  getHomeStrips: () => ipcRenderer.invoke('getHomeStrips'),
  getSeries: (anchorId, scope) => ipcRenderer.invoke('getSeries', anchorId, scope),
  getFolder: (tabId, path) => ipcRenderer.invoke('getFolder', tabId, path),
  getFolderSearch: (tabId, query) => ipcRenderer.invoke('getFolderSearch', tabId, query),
  getIssueDetail: (id) => ipcRenderer.invoke('getIssueDetail', id),
  markRead: (ids, read) => ipcRenderer.invoke('markRead', ids, read),
  setFavourite: (id, favourite) => ipcRenderer.invoke('setFavourite', id, favourite),
  setQueued: (id, queued) => ipcRenderer.invoke('setQueued', id, queued),
  setRating: (id, rating) => ipcRenderer.invoke('setRating', id, rating),
  testConnection: (address) => ipcRenderer.invoke('testConnection', address),
  findLocalServer: () => ipcRenderer.invoke('findLocalServer'),
  onShowSettings: (callback) => listen<undefined>('showSettings', () => callback()),
  rendererReady: () => ipcRenderer.invoke('rendererReady'),
  getLocalFiles: () => ipcRenderer.invoke('getLocalFiles'),
  getLocalFolders: () => ipcRenderer.invoke('getLocalFolders'),
  onLocalChanged: (callback) => listen<LocalChange>('localChanged', callback),
  addFolder: () => ipcRenderer.invoke('addFolder'),
  removeFolder: (tree) => ipcRenderer.invoke('removeFolder', tree),
  scanNow: () => ipcRenderer.invoke('scanNow'),
  addFiles: () => ipcRenderer.invoke('addFiles'),
  readLocalFile: (location) => ipcRenderer.invoke('readLocalFile', location),
  markLocalRead: (location, read) => ipcRenderer.invoke('markLocalRead', location, read),
  showInFolder: (location) => ipcRenderer.invoke('showInFolder', location),
  removeOpened: (location) => ipcRenderer.invoke('removeOpened', location),
  // Only the app's own code can turn a File the window was given into a path; the window itself never has one.
  pathForFile: (file) => {
    try {
      return webUtils.getPathForFile(file);
    } catch {
      return '';
    }
  },
  openDropped: (paths) => ipcRenderer.invoke('openDropped', paths),
  onShowLocalFiles: (callback) => listen<undefined>('showLocalFiles', () => callback()),
  onShowWelcome: (callback) => listen<undefined>('showWelcome', () => callback()),
  onShowGuide: (callback) => listen<undefined>('showGuide', () => callback()),
  onShowManageFolders: (callback) => listen<undefined>('showManageFolders', () => callback()),
};

contextBridge.exposeInMainWorld('reader', api);
