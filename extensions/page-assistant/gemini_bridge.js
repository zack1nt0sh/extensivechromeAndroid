// Runs on gemini.google.com. Only when Gemini is embedded in this extension's
// side panel: receives "put this text in the prompt (and send it)" from the
// panel. Messages from any other origin are ignored.
(() => {
  if (window.top === window) return;
  const ownOrigin = new URL(chrome.runtime.getURL('')).origin;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const findEditor = () => document.querySelector(
    'rich-textarea .ql-editor[contenteditable="true"], div.ql-editor[contenteditable="true"], ' +
    '[contenteditable="true"][role="textbox"], textarea[aria-label]');
  const findSend = () => document.querySelector(
    'button.send-button, button[data-test-id="send-button"], button[aria-label*="送信"], button[aria-label*="Send"]');

  window.addEventListener('message', async (event) => {
    const msg = event.data;
    if (event.origin !== ownOrigin || !msg || msg.type !== 'extensive-insert') return;
    const reply = (ok, reason) => event.source.postMessage({ type: 'extensive-insert-result', id: msg.id, ok, reason }, event.origin);
    let editor = null;
    for (let i = 0; i < 40 && !(editor = findEditor()); i++) await sleep(250);
    if (!editor) return reply(false, 'editor-not-found');
    editor.focus();
    if (editor.tagName === 'TEXTAREA') {
      editor.value = msg.text;
      editor.dispatchEvent(new Event('input', { bubbles: true }));
    } else {
      document.execCommand('selectAll', false);
      document.execCommand('insertText', false, msg.text);
    }
    if (!msg.send) return reply(true, 'inserted');
    for (let i = 0; i < 24; i++) {
      const button = findSend();
      if (button && !button.disabled && button.getAttribute('aria-disabled') !== 'true') {
        button.click();
        return reply(true, 'sent');
      }
      await sleep(250);
    }
    reply(true, 'inserted-not-sent');
  });
  try { window.parent.postMessage({ type: 'extensive-bridge-ready' }, ownOrigin); } catch (e) {}
})();
