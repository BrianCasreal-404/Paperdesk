const { app, BrowserWindow, session, dialog } = require("electron");
app.whenReady().then(() => {
  const win = new BrowserWindow({
    title: "Paperdesk",
    icon: require("node:path").join(__dirname, "icon.png"),
    width: 1120,
    height: 812,
    minWidth: 810,
    minHeight: 500,
    autoHideMenuBar: true,
    webPreferences: {
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  win.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  win.webContents.on("will-navigate", (e) => e.preventDefault());
  session.defaultSession.setPermissionRequestHandler((w, p, cb) => cb(false));
  win.webContents.on("will-prevent-unload", (e) => {
    if (
      dialog.showMessageBoxSync(win, {
        message: "Discard unsaved changes?",
        buttons: ["Keep editing", "Discard"],
        cancelId: 0,
      }) === 1
    )
      e.preventDefault();
  });
  win.loadFile("Paperdesk.html");
});
app.on("window-all-closed", () => app.quit());
