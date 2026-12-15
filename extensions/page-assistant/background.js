// AIサイドパネル: the toolbar button opens the side panel; context menus send
// the selection, the page or an image to the panel.
const setup = () => {
  chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => {});
  try {
    chrome.contextMenus.removeAll(() => {
      chrome.contextMenus.create({ id: 'ask-ai', title: 'AIに聞く: "%s"', contexts: ['selection'] });
      chrome.contextMenus.create({ id: 'image-ai', title: '画像をAIに送る', contexts: ['image'] });
      chrome.contextMenus.create({ id: 'summarize-ai', title: 'このページをAIで要約', contexts: ['page'] });
    });
  } catch (e) { /* contextMenus unavailable */ }
};
chrome.runtime.onInstalled.addListener(setup);
chrome.runtime.onStartup && chrome.runtime.onStartup.addListener(setup);

chrome.contextMenus && chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  const request = info.menuItemId === 'ask-ai' ? { kind: 'selection', text: info.selectionText || '' }
    : info.menuItemId === 'image-ai' ? { kind: 'image', srcUrl: info.srcUrl || '', pageUrl: info.pageUrl || '' }
    : { kind: 'summarize' };
  request.at = Date.now();
  // Open the panel first: sidePanel.open() needs the user gesture of the click.
  if (tab && chrome.sidePanel.open) {
    try { await chrome.sidePanel.open({ tabId: tab.id }); } catch (e) {}
  }
  const area = chrome.storage.session || chrome.storage.local;
  await area.set({ pendingRequest: request }).catch(() => chrome.storage.local.set({ pendingRequest: request }));
});
