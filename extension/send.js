// Shared by the menu and the popup. Nothing leaves this computer: the link is
// handed to yfdm through its own yfdm:// address.
function yfdmLink(urls, page, title) {
  const q = new URLSearchParams({ url: [].concat(urls).join('\n') });
  if (page) q.set('page', page);
  if (title) q.set('title', title);
  // Dart's reader takes "+" as a space only in some places; %20 always works.
  return 'yfdm://add?' + q.toString().replace(/\+/g, '%20');
}

async function sendToYfdm(tabId, link) {
  try {
    // From the page itself, so the browser can offer "Always allow".
    await chrome.scripting.executeScript({ target: { tabId }, func: (u) => { location.href = u; }, args: [link] });
  } catch (_) {
    // Browser pages and stores don't let extensions in.
    await chrome.tabs.update(tabId, { url: link });
  }
}
