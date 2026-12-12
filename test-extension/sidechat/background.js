// Same wiring the major side-chat extensions use: clicking the toolbar
// action opens the side panel; a context-menu entry sends the selection.
chrome.runtime.onInstalled.addListener(() => {
  chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true });
  chrome.contextMenus.create({
    id: "ask",
    title: "Ask side chat about \"%s\"",
    contexts: ["selection"],
  });
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (info.menuItemId !== "ask" || !tab) return;
  await chrome.storage.session.set({ pending: info.selectionText || "" });
  // Must run inside the user gesture: sidePanel.open() requires one.
  await chrome.sidePanel.open({ tabId: tab.id });
});

chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
  if (msg?.type !== "page") return;
  (async () => {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!tab) return reply({ error: "no active tab" });
    try {
      const [{ result }] = await chrome.scripting.executeScript({
        target: { tabId: tab.id },
        func: () => ({
          title: document.title,
          selection: String(getSelection()),
          text: document.body?.innerText?.slice(0, 2000) ?? "",
        }),
      });
      reply({ url: tab.url, ...result });
    } catch (e) {
      reply({ url: tab.url, error: String(e) });
    }
  })();
  return true; // async reply
});
