// Keep source bytes separate so each stroke only updates the edit record.
let database;
function db() {
  if (!database)
    database = new Promise((resolve, reject) => {
      const request = indexedDB.open("paperdesk-recovery", 1);
      request.onupgradeneeded = () => {
        for (const name of ["sources", "drafts"])
          request.result.createObjectStore(name);
      };
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
  return database;
}
async function transact(fn, write = false) {
  const tx = (await db()).transaction(
    ["sources", "drafts"],
    write ? "readwrite" : "readonly",
  );
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve(result?.result);
    tx.onabort = () => reject(tx.error);
    const result = fn(tx.objectStore("drafts"), tx.objectStore("sources"));
  });
}
export function createAutosave({ capture, restore, confirmDelete, notify }) {
  const $ = (id) => document.getElementById(id);
  let enabled = true,
    timer,
    session,
    queue = Promise.resolve(),
    state = "",
    warning = false;
  try {
    enabled = localStorage.getItem("paperdesk.auto") !== "off";
  } catch {}
  $("enabled").checked = enabled;
  function status(s, w = false) {
    state = s;
    warning = w;
    for (const id of ["autoBadge", "textAuto"]) {
      const b = $(id);
      b.textContent = s;
      b.classList.toggle("warn", w);
      b.title = s + " · Autosave settings";
    }
  }
  function reset(id) {
    clearTimeout(timer);
    session = {
      id:
        id || Array.from(crypto.getRandomValues(new Uint32Array(4))).join("-"),
      rev: 0,
      saved: 0,
      source: null,
      link: null,
    };
    status(enabled ? "Autosave on" : "Autosave off");
  }
  function schedule() {
    if (!session) return;
    if (!enabled && !session.link) {
      session.rev++;
      status("Autosave off");
      return;
    }
    session.rev++;
    status("Saving…");
    clearTimeout(timer);
    timer = setTimeout(flush, session.link ? 850 : 400);
  }
  async function write(link, snap) {
    const data = await snap.exportFile();
    if (session.link !== link) return;
    const f = await link.handle.getFile();
    if (f.lastModified !== link.time || f.size !== link.size)
      throw Error("The file changed outside Paperdesk.");
    const stream = await link.handle.createWritable();
    try {
      await stream.write(data);
      if (session.link !== link) {
        await stream.abort();
        return;
      }
      await stream.close();
    } catch (error) {
      try {
        await stream.abort();
      } catch {}
      throw error;
    }
    const written = await link.handle.getFile();
    link.time = written.lastModified;
    link.size = written.size;
  }
  function flush() {
    clearTimeout(timer);
    const current = session;
    if (
      !current ||
      current.rev === current.saved ||
      current.queued === current.rev
    )
      return queue;
    const snap = capture();
    if (!snap) return queue;
    const { id, rev, link } = current,
      local = enabled;
    current.queued = rev;
    queue = queue
      .then(async () => {
        let localOK = false,
          fileOK = false,
          problem = "";
        if (local) {
          try {
            await transact((drafts, sources) => {
              if (snap.source && snap.source !== current.source)
                sources.put(snap.source, id);
              drafts.put({ ...snap.record, id, time: Date.now() }, id);
            }, true);
            current.source = snap.source;
            localOK = true;
          } catch {
            problem = "Local draft unavailable. Check storage space.";
          }
        }
        if (
          link &&
          current.link === link &&
          session === current &&
          !snap.record.pending
        ) {
          try {
            await write(link, snap);
            fileOK = current.link === link;
          } catch (error) {
            if (current.link === link) current.link = null;
            problem = "File autosave paused. " + error.message;
          }
        }
        if (localOK || fileOK) current.saved = rev;
        current.queued = 0;
        if (current !== session || current.rev !== rev) return;
        if (problem) {
          status(
            fileOK
              ? "File saved · Check draft"
              : localOK
                ? "Local only · Check file"
                : "Save failed",
            true,
          );
          notify(problem);
        } else
          status(
            fileOK
              ? "File saved"
              : localOK
                ? "Saved locally"
                : "Finish editing",
          );
      })
      .catch(() => {
        current.queued = 0;
        status("Save failed", true);
      });
    return queue;
  }
  async function recent() {
    await queue;
    const list = $("localList");
    try {
      // Only keep draft summaries on the welcome screen. Release full histories
      // between cursor steps and read the selected record again when opened.
      const items = [];
      await transact((d) => {
        const cursor = d.openCursor();
        cursor.onsuccess = () => {
          const row = cursor.result;
          if (!row) return;
          const { id, time, name, edits } = row.value;
          items.push({
            id,
            time,
            name,
            undo: edits?.undo.length,
            redo: edits?.redo.length,
          });
          row.continue();
        };
      });
      list.replaceChildren();
      $("recovery").hidden = !items.length;
      for (const item of items.sort((a, b) => b.time - a.time)) {
        const row = document.createElement("div");
        row.className = "entry";
        const button = document.createElement("button");
        button.className = "resume";
        button.textContent = item.name;
        const small = document.createElement("small");
        small.textContent =
          new Date(item.time).toLocaleString() +
          (item.undo != null
            ? " · " + item.undo + " undo · " + item.redo + " redo"
            : "");
        button.append(small);
        button.onclick = async () => {
          try {
            let draft, source;
            await transact((d, s) => {
              draft = d.get(item.id);
              source = s.get(item.id);
            });
            if (!draft.result) throw Error("This draft was removed.");
            await restore(draft.result, source.result);
          } catch (e) {
            notify("Could not restore this draft. " + e.message);
          }
        };
        const remove = document.createElement("button");
        remove.textContent = "×";
        remove.title = "Remove saved draft of " + item.name;
        remove.onclick = async () => {
          if (await confirmDelete(item.name)) {
            await transact((d, s) => {
              d.delete(item.id);
              s.delete(item.id);
            }, true);
            await recent();
          }
        };
        row.append(button, remove);
        list.append(row);
      }
    } catch {
      $("recovery").hidden = true;
    }
  }
  function settings() {
    const snap = capture();
    if (!snap) return;
    $("linkFile").hidden = !window.showSaveFilePicker || !!session.link;
    $("unlink").hidden = !session.link;
    $("targetInfo").textContent = session.link
      ? "Saving to " + session.link.handle.name
      : "showSaveFilePicker" in window
        ? "Choose a file once to automatically write your changes to it. Choose a new filename to keep the original. PDF exports fix markup onto the page."
        : "Your browser allows local drafts. Use Save to download a copy.";
    if (!$("autosave").open) $("autosave").showModal();
  }
  $("enabled").onchange = (e) => {
    enabled = e.target.checked;
    try {
      localStorage.setItem("paperdesk.auto", enabled ? "on" : "off");
    } catch {}
    if (enabled || session.link) schedule();
    else {
      clearTimeout(timer);
      session.rev++;
      status("Autosave off");
    }
  };
  $("linkFile").onclick = async () => {
    const current = session,
      snap = capture();
    try {
      const handle = await window.showSaveFilePicker({
        suggestedName: snap.filename,
        types: [
          {
            description: snap.ext.toUpperCase() + " document",
            accept: { [snap.mime]: ["." + snap.ext] },
          },
        ],
        excludeAcceptAllOption: true,
      });
      if (current !== session) return;
      const f = await handle.getFile();
      if (!f.name.toLowerCase().endsWith("." + snap.ext))
        throw Error("Choose a ." + snap.ext + " file.");
      current.link = { handle, time: f.lastModified, size: f.size };
      $("autosave").close();
      schedule();
      await flush();
    } catch (e) {
      if (e.name !== "AbortError") $("targetInfo").textContent = e.message;
    }
  };
  $("unlink").onclick = () => {
    session.link = null;
    status(enabled ? "Local drafts on" : "Autosave off");
    settings();
  };
  $("autoSettings").onclick =
    $("autoBadge").onclick =
    $("textAuto").onclick =
      settings;
  $("autoClose").onclick = () => $("autosave").close();
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) flush();
  });
  window.addEventListener("pagehide", flush);
  reset();
  recent();
  return {
    reset,
    schedule,
    flush,
    recent,
    get safe() {
      return (
        !!session.rev &&
        session.rev === session.saved &&
        !warning &&
        (enabled || !!session.link)
      );
    },
    get session() {
      return session;
    },
  };
}
