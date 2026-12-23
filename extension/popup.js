// The same look yfdm's own browser takes at a page.
function look() {
  const out = [];
  const add = (u) => { if (u && /^https?:/.test(u) && !out.includes(u)) out.push(u); };
  document.querySelectorAll('video, audio, video source, audio source').forEach((e) => add(e.currentSrc || e.src));
  performance.getEntriesByType('resource').forEach((e) => {
    if (/\.(m3u8|mp4|webm|mov|m4a|mp3|ogg|opus|flac|wav)(\?|$)/i.test(e.name)) add(e.name);
  });
  const streams = out.filter((u) => u.includes('.m3u8')).slice(0, 3);
  return [...streams, ...out.filter((u) => !u.includes('.m3u8'))].slice(0, 12);
}

(async () => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const page = document.getElementById('page');
  if (!tab || !/^https?:/.test(tab.url || '')) {
    page.disabled = true;
    page.style.opacity = .5;
    document.getElementById('note').textContent = 'Open a web page first.';
    return;
  }
  const send = async (link) => {
    await sendToYfdm(tab.id, link);
    window.close();
  };
  page.onclick = () => send(yfdmLink(tab.url));
  page.focus();
  const [r] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: look }).catch(() => []);
  const found = r?.result || [];
  if (!found.length) return;
  const section = document.getElementById('found');
  section.hidden = false;
  for (const u of found) {
    const url = new URL(u);
    const li = document.createElement('li');
    const b = document.createElement('button');
    const name = document.createElement('b');
    const host = document.createElement('span');
    name.textContent = decodeURIComponent(url.pathname.split('/').pop() || url.host);
    host.textContent = url.host;
    b.append(name, host);
    b.onclick = () => send(yfdmLink(u, tab.url, tab.title));
    li.append(b);
    section.querySelector('ul').append(li);
  }
})();
