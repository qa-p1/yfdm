if (typeof importScripts === 'function') importScripts('send.js');
else {
  // Firefox runs this as a plain background page.
  const s = document.createElement('script');
  s.src = 'send.js';
  document.head.append(s);
}

const menus = [
  { id: 'link', title: 'Download link with yfdm', contexts: ['link'] },
  { id: 'media', title: 'Download with yfdm', contexts: ['video', 'audio', 'image'] },
  { id: 'selection', title: 'Download links in the selection with yfdm', contexts: ['selection'] },
  { id: 'page', title: 'Download from this page with yfdm', contexts: ['page'] },
];

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => menus.forEach((m) => chrome.contextMenus.create(m)));
});

chrome.contextMenus.onClicked.addListener(async (info, tab) => {
  if (!tab) return;
  if (info.menuItemId === 'link') return sendToYfdm(tab.id, yfdmLink(info.linkUrl));
  if (info.menuItemId === 'media') {
    // A player that builds its picture in memory has no address of its own;
    // the page it is on does.
    const direct = /^https?:/.test(info.srcUrl || '');
    return sendToYfdm(tab.id, direct && info.mediaType !== 'image' ? yfdmLink(info.srcUrl, tab.url, tab.title) : yfdmLink(direct ? info.srcUrl : tab.url));
  }
  if (info.menuItemId === 'selection') {
    const [r] = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => {
        const sel = getSelection();
        const links = [...document.links].filter((a) => sel.containsNode(a, true)).map((a) => a.href);
        return links.length ? links : (String(sel).match(/https?:\/\/\S+/g) || []);
      },
    });
    const links = [...new Set(r?.result || [])].filter((u) => /^https?:/.test(u)).slice(0, 200);
    if (links.length) return sendToYfdm(tab.id, yfdmLink(links));
  }
  return sendToYfdm(tab.id, yfdmLink(tab.url));
});

chrome.commands.onCommand.addListener(async (command) => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (command === 'send-page' && tab) sendToYfdm(tab.id, yfdmLink(tab.url));
});
