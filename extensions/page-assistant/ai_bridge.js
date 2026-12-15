// Runs on Gemini / ChatGPT / Claude, but only when that site is embedded in
// this extension's own side panel (location.ancestorOrigins). It
//  - puts text (the current page) into the prompt box and sends it,
//  - attaches images (from the panel or a drop) as real files,
//  - clears a stuck "drop files here" overlay after a cross-view drag,
//  - keeps the prompt box compact when the browser font size is large.
// Messages are accepted only from this extension's origin.
(() => {
  if (window.top === window) return;
  const ownOrigin = new URL(chrome.runtime.getURL('')).origin;
  const ancestors = location.ancestorOrigins ? Array.from(location.ancestorOrigins) : [];
  if (ancestors.length && ancestors[ancestors.length - 1] !== ownOrigin) return;

  const host = location.hostname;
  const SITES = {
    'gemini.google.com': {
      editor: 'rich-textarea .ql-editor[contenteditable="true"], div.ql-editor[contenteditable="true"]',
      send: 'button.send-button, button[data-test-id="send-button"]',
      composer: 'input-area-v2, .input-area-container, rich-textarea',
    },
    'chatgpt.com': {
      editor: '#prompt-textarea, div.ProseMirror[contenteditable="true"]',
      send: 'button[data-testid="send-button"], #composer-submit-button',
      composer: 'form[data-type="unified-composer"], form:has(#prompt-textarea)',
    },
    'claude.ai': {
      editor: 'div.ProseMirror[contenteditable="true"], [contenteditable="true"][role="textbox"]',
      send: 'button[aria-label="Send message"], button[aria-label*="送信"], button[type="submit"]',
      composer: 'fieldset, form:has(div.ProseMirror)',
    },
  };
  const site = SITES[host] || {};
  const generic = '[contenteditable="true"][role="textbox"], textarea';
  const sendGeneric = 'button[aria-label*="Send"], button[aria-label*="送信"]';
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const $ = (sel) => (sel ? document.querySelector(sel) : null);
  const findEditor = () => $(site.editor) || $(generic);
  const findSend = () => $(site.send) || $(sendGeneric);
  const post = (msg) => window.parent.postMessage(msg, ownOrigin);

  // ---- compact prompt box ---------------------------------------------------
  let composerPx = 15;
  const style = document.createElement('style');
  const applyStyle = () => {
    const editor = site.editor || generic;
    style.textContent = `
      ${editor} { font-size: ${composerPx}px !important; line-height: 1.4 !important;
                  max-height: 22vh !important; overflow-y: auto !important; }
      ${site.composer || 'form'} { font-size: ${composerPx}px !important; }
      ${site.composer || 'form'} button, ${site.composer || 'form'} svg { max-height: 2.4em; }`;
  };
  applyStyle();
  (document.head || document.documentElement).appendChild(style);

  // ---- put text in the prompt box -------------------------------------------
  async function insertText(text, send) {
    let editor = null;
    for (let i = 0; i < 40 && !(editor = findEditor()); i++) await sleep(250);
    if (!editor) return 'editor-not-found';
    editor.focus();
    if (editor.tagName === 'TEXTAREA') {
      editor.value = text;
      editor.dispatchEvent(new Event('input', { bubbles: true }));
    } else {
      document.execCommand('selectAll', false);
      document.execCommand('insertText', false, text);
    }
    if (!send) return 'inserted';
    for (let i = 0; i < 24; i++) {
      const button = findSend();
      if (button && !button.disabled && button.getAttribute('aria-disabled') !== 'true') { button.click(); return 'sent'; }
      await sleep(250);
    }
    return 'inserted-not-sent';
  }

  // ---- attach files ------------------------------------------------------------
  function dataUrlToFile(dataUrl, name) {
    const [head, body] = dataUrl.split(',');
    const mime = (head.match(/data:([^;]+)/) || [])[1] || 'application/octet-stream';
    const bytes = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
    return new File([bytes], name || ('image.' + (mime.split('/')[1] || 'png')), { type: mime });
  }

  let synthetic = false;
  async function attachFile(file) {
    let editor = null;
    for (let i = 0; i < 40 && !(editor = findEditor()); i++) await sleep(250);
    if (!editor) return 'editor-not-found';
    editor.focus();
    const dt = new DataTransfer();
    dt.items.add(file);
    synthetic = true;
    try {
      // Paste is what all three sites handle for images; a drop is the fallback.
      const pasted = !editor.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
      if (!pasted) {
        for (const type of ['dragenter', 'dragover', 'drop']) {
          editor.dispatchEvent(new DragEvent(type, { dataTransfer: dt, bubbles: true, cancelable: true }));
        }
      }
    } finally {
      synthetic = false;
    }
    return 'attached';
  }

  // ---- fix drags that come from the page (another view) ------------------------
  let lastDragOver = 0;
  let overlayTimer = null;
  let clearing = false;
  const clearOverlay = () => {
    if (clearing) return;           // our own synthetic events must not recurse
    clearing = true;
    try {
      const target = document.elementFromPoint(1, 1) || document.body || document;
      for (const type of ['dragleave', 'dragend']) {
        target.dispatchEvent(new DragEvent(type, { bubbles: true, cancelable: true }));
      }
    } finally {
      clearing = false;
    }
  };
  const armOverlayTimer = () => {
    clearTimeout(overlayTimer);
    overlayTimer = setTimeout(() => { if (Date.now() - lastDragOver > 600) clearOverlay(); }, 800);
  };
  // Only real (trusted) drag events count; ours are synthetic.
  const onDragActivity = (e) => { if (!e.isTrusted) return; lastDragOver = Date.now(); armOverlayTimer(); };
  window.addEventListener('dragenter', onDragActivity, true);
  window.addEventListener('dragover', onDragActivity, true);
  window.addEventListener('dragend', (e) => { if (e.isTrusted) setTimeout(clearOverlay, 0); }, true);
  window.addEventListener('drop', (event) => {
    if (synthetic || !event.isTrusted) return;
    clearTimeout(overlayTimer);
    const dt = event.dataTransfer;
    if (dt && dt.files && dt.files.length) { setTimeout(clearOverlay, 300); return; }
    // An image dragged from a web page arrives as a URL / HTML, not a file:
    // ask the panel to fetch it and attach it as a file instead.
    let url = '';
    try {
      url = (dt.getData('text/uri-list') || '').split('\n').map((l) => l.trim()).find((l) => l && !l.startsWith('#')) || '';
      if (!url) {
        const m = (dt.getData('text/html') || '').match(/<img[^>]+src=["']([^"']+)["']/i);
        if (m) url = m[1];
      }
    } catch (e) {}
    if (!url) { setTimeout(clearOverlay, 300); return; }  // let the site handle text drops
    event.preventDefault();
    event.stopImmediatePropagation();
    setTimeout(clearOverlay, 50);
    post({ type: 'extensive-fetch-image', url });
  }, true);
  // A tap shortly after a drag also clears a stuck overlay.
  window.addEventListener('pointerdown', (e) => {
    if (e.isTrusted && lastDragOver && Date.now() - lastDragOver < 60000) { lastDragOver = 0; clearOverlay(); }
  }, true);

  // ---- messages from the panel ---------------------------------------------
  window.addEventListener('message', async (event) => {
    const msg = event.data;
    if (event.origin !== ownOrigin || !msg) return;
    const reply = (ok, reason) => event.source.postMessage({ type: 'extensive-result', id: msg.id, ok, reason }, event.origin);
    if (msg.type === 'extensive-insert') {
      const r = await insertText(msg.text, msg.send);
      reply(r !== 'editor-not-found', r);
    } else if (msg.type === 'extensive-attach') {
      const r = await attachFile(dataUrlToFile(msg.dataUrl, msg.name));
      if (msg.text) await insertText(msg.text, msg.send);
      reply(r === 'attached', r);
    } else if (msg.type === 'extensive-style') {
      composerPx = Math.max(10, Math.min(24, Number(msg.composerPx) || 15));
      applyStyle();
    }
  });
  post({ type: 'extensive-bridge-ready', host });
})();
