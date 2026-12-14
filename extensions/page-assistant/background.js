// ページAIアシスタント: toolbar button opens the side panel; context menu
// "AIに聞く" sends the selected text to the panel.
const setup = () => {
  chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => {});
  try {
    chrome.contextMenus.removeAll(() => {
      chrome.contextMenus.create({ id: 'ask-ai', title: 'AIアシスタントに聞く: "%s"', contexts: ['selection'] });
      chrome.contextMenus.create({ id: 'summarize-ai', title: 'このページをAIで要約', contexts: ['page'] });
    });
  } catch (e) { /* contextMenus unavailable */ }
};
chrome.runtime.onInstalled.addListener(setup);
chrome.runtime.onStartup && chrome.runtime.onStartup.addListener(setup);

chrome.contextMenus && chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  const request = info.menuItemId === 'ask-ai'
    ? { kind: 'selection', text: info.selectionText || '' }
    : { kind: 'summarize' };
  const area = chrome.storage.session || chrome.storage.local;
  await area.set({ pendingRequest: request }).catch(() => chrome.storage.local.set({ pendingRequest: request }));
  if (tab && chrome.sidePanel.open) {
    try { await chrome.sidePanel.open({ tabId: tab.id }); } catch (e) {}
  }
});
