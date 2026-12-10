// A phone with a status bar over a screen rendered with the status bar inset.
function phone(src, style, dark) {
  const icons = '<span style="display:flex;gap:8px;align-items:center">' +
    '<svg viewBox="0 0 20 16"><rect x="0" y="11" width="3.5" height="5" rx="1"/><rect x="5.5" y="7.5" width="3.5" height="8.5" rx="1"/><rect x="11" y="4" width="3.5" height="12" rx="1"/><rect x="16.5" y="0" width="3.5" height="16" rx="1"/></svg>' +
    '<svg viewBox="0 0 34 16"><rect x="0.75" y="0.75" width="28" height="14.5" rx="4" fill="none" stroke="currentColor" stroke-width="1.5"/><rect x="3" y="3" width="20" height="10" rx="2"/><rect x="30.5" y="5" width="2.5" height="6" rx="1"/></svg></span>';
  document.write(`<div class="phone" style="${style}"><div class="screen"><img src="../../docs/images/screens/${src}.png" alt="">` +
    `<div class="status${dark ? ' dark' : ''}"><span>9:41</span><span class="cam"></span>${icons}</div></div></div>`);
}
