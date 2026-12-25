const { contextBridge, ipcRenderer } = require('electron')
contextBridge.exposeInMainWorld('check', {
  request: mode => ipcRenderer.send('check', mode),
  onResponse: fn => ipcRenderer.on('result', (_event, result) => fn(result))
})
