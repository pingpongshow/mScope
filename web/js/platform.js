// Host abstraction: where files go and what the shell can do.
//   Electron (Linux/Windows): window.mscopeHost from desktop/preload.js
//   Android:                  window.AndroidHost JavaScript interface
//   Plain browser:            downloads
const E = window.mscopeHost || null;
const A = window.AndroidHost || null;

function toBase64(u8) {
  let s = '';
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
  return btoa(s);
}

export const host = {
  kind: E ? 'electron' : A ? 'android' : 'browser',
  args: E ? E.args : A ? JSON.parse(A.args() || '{}') : Object.fromEntries(new URLSearchParams(location.search)),

  /** Opens a file for random-access writing. Returns { write(pos, u8), close(discard) → label }. */
  async open(name, mime, subfolder = '') {
    if (E) {
      const id = await E.openFile(name, subfolder);
      return { write: (pos, u8) => E.writeAt(id, pos, u8), close: (discard) => E.closeFile(id, !!discard) };
    }
    if (A) {
      const id = A.openFile(name, mime, subfolder);
      if (!id) throw new Error('Cannot create file');
      return {
        write: (pos, u8) => { for (let i = 0; i < u8.length; i += 0x60000) A.writeAt(id, String(pos + i), toBase64(u8.subarray(i, i + 0x60000))); },
        close: async (discard) => A.closeFile(id, !!discard),
      };
    }
    const parts = [];
    return {
      write: (pos, u8) => parts.push([pos, u8.slice()]),
      close: async (discard) => {
        if (discard) return null;
        const size = parts.reduce((m, [p, d]) => Math.max(m, p + d.length), 0), out = new Uint8Array(size);
        for (const [p, d] of parts) out.set(d, p);
        const a = document.createElement('a');
        a.href = URL.createObjectURL(new Blob([out], { type: mime }));
        a.download = name; a.click();
        setTimeout(() => URL.revokeObjectURL(a.href), 10000);
        return name;
      },
    };
  },

  async saveBlob(name, blob, subfolder = '') {
    const sink = await this.open(name, blob.type, subfolder);
    await sink.write(0, new Uint8Array(await blob.arrayBuffer()));
    return sink.close(false);
  },

  folderLabel: async () => (E ? E.getFolder() : A ? A.folderLabel() : 'Browser downloads'),
  canChooseFolder: !!E,
  chooseFolder: async () => (E ? E.chooseFolder() : null),
  openFolder: async () => { if (E) E.openFolder(); else if (A) A.openFolder(); },
  reveal: async (label) => { if (E && label) E.reveal(label); else if (A && label) A.openFolder(); },
  setAlwaysOnTop: (on) => { if (E) E.setAlwaysOnTop(on); },
  canAlwaysOnTop: !!E,
  capturePage: async (name) => (E ? E.capturePage(name) : null),
  quit: (code = 0) => { if (E) E.quit(code); else if (A) A.quit(code); },
  log: (msg) => { if (E) E.log(msg); else if (A) A.log(msg); else console.log(msg); },
};
