// Standalone, offline test fixture. No browser profiles, accounts or servers.
const { app, BrowserWindow, ipcMain } = require('electron')
const path = require('node:path')
const lines = require('node:readline').createInterface({ input: process.stdin })
const { pathToFileURL } = require('node:url')
const file = path.join(__dirname, 'editor.html')
const allowed = new Set(['phrase', 'speech', 'multiline', 'scratch', 'undo', 'paragraph', 'comma', 'delay'])
let win
app.whenReady().then(() => {
  win = new BrowserWindow({
    width: 680, height: 515, title: 'Dictator • disposable composer',
    webPreferences: {
      partition: 'dictator-fixture', sandbox: true, nodeIntegration: false,
      contextIsolation: true, spellcheck: false, devTools: false,
      preload: path.join(__dirname, 'preload.js')
    }
  })
  const wc = win.webContents
  wc.session.webRequest.onBeforeRequest((req, done) => {
    done({ cancel: !req.url.startsWith(pathToFileURL(__dirname).href + '/') })
  })
  wc.session.setPermissionRequestHandler((wc, permission, done) => done(false))
  wc.setWindowOpenHandler(() => ({ action: 'deny' }))
  wc.on('will-navigate', event => event.preventDefault())
  ipcMain.on('check', (e, mode) => {
    if (e.sender === wc && e.senderFrame === wc.mainFrame && e.senderFrame.url === pathToFileURL(file).href &&
        win.isFocused() && allowed.has(mode)) process.stdout.write('dictator-check ' + mode + '\n')
  })
  lines.on('line', line => { if (!wc.isDestroyed()) wc.send('result', line) })
  lines.on('close', () => app.quit())
  win.loadFile(file)
})
app.on('window-all-closed', () => app.quit())
