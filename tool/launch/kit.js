// Builds a gallery page: crop marks, the running head, screens and their callouts.
const NS = 'http://www.w3.org/2000/svg';
const INK = '#EDEBE6', HOT = '#F2B544';
const crook = (size, ink = INK) =>
  `<svg width="${size}" height="${size}" viewBox="27.5 25 60 60"><path d="M42,80V42a12,12 0,0 1,24 0v2.5q0,6.5 6.5,7.5" fill="none" stroke="${ink}" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/><circle cx="54" cy="44" r="4.6" fill="${HOT}"/></svg>`;

function page(n, of) {
  const b = document.body;
  for (const [x, y, s] of [[64, 64, 'left:64px;top:64px;border-width:2px 0 0 2px'],
    [0, 0, 'right:64px;top:64px;border-width:2px 2px 0 0'],
    [0, 0, 'left:64px;bottom:64px;border-width:0 0 2px 2px'],
    [0, 0, 'right:64px;bottom:64px;border-width:0 2px 2px 0']]) {
    b.insertAdjacentHTML('beforeend', `<div class="mark" style="${s}"></div>`);
  }
  b.insertAdjacentHTML('beforeend',
    `<div class="head"><span class="brand">${crook(34)}PocketDevDesk</span><span>${n} / ${of}</span></div>` +
    `<svg class="lines" xmlns="${NS}"></svg>`);
}

// A screen rendered at 1080 wide, shown `w` wide at (x, y), from rows `top` to `bottom`.
function screen(src, x, y, w, { top = 0, bottom = 2340, status = true } = {}) {
  const k = w / 1080;
  const icons = '<span style="display:flex;gap:8px;align-items:center">' +
    '<svg viewBox="0 0 20 16"><rect x="0" y="11" width="3.5" height="5" rx="1"/><rect x="5.5" y="7.5" width="3.5" height="8.5" rx="1"/><rect x="11" y="4" width="3.5" height="12" rx="1"/><rect x="16.5" y="0" width="3.5" height="16" rx="1"/></svg>' +
    '<svg viewBox="0 0 34 16"><rect x="0.75" y="0.75" width="28" height="14.5" rx="4" fill="none" stroke="currentColor" stroke-width="1.5"/><rect x="3" y="3" width="20" height="10" rx="2"/><rect x="30.5" y="5" width="2.5" height="6" rx="1"/></svg></span>';
  const bar = status && top === 0
    ? `<div class="status" style="height:${110 * k}px"><span>9:41</span>${icons}</div>` : '';
  document.body.insertAdjacentHTML('beforeend',
    `<div class="screen" style="left:${x}px;top:${y}px;width:${w}px;height:${(bottom - top) * k}px">` +
    `<img src="../../docs/images/launch/screens/${src}.png" style="top:${-top * k}px" alt="">${bar}</div>`);
  return { x, y, w, k, top };
}

// Boxes [bx, by, bw, bh] (screen pixels) and labels it at the right, level with the
// box's middle; the leader runs from the screen's edge, so it never crosses the UI.
function callout(s, n, [bx, by, bw, bh], title, text, { hot = false, at, dy = 0, pad = 10 } = {}) {
  const px = v => s.x + v * s.k, py = v => s.y + (v - s.top) * s.k;
  const cy = py(by + bh / 2);
  const svg = document.querySelector('svg.lines');
  const ink = hot ? HOT : INK;
  // Dashed: a mark on the page, never mistaken for the app's own outlines.
  const r = document.createElementNS(NS, 'rect');
  for (const [k, v] of Object.entries({ x: px(bx) - pad, y: py(by) - pad, width: bw * s.k + 2 * pad,
    height: bh * s.k + 2 * pad, rx: 18, fill: 'none', stroke: ink, 'stroke-width': 2.5,
    'stroke-dasharray': '9 7' })) r.setAttribute(k, v);
  svg.append(r);
  const edge = s.x + s.w + 3, nx = at ?? s.x + s.w + 110;
  document.body.insertAdjacentHTML('beforeend',
    `<div class="note${hot ? ' hot' : ''}" style="left:${nx}px;top:${cy - 25 + dy}px;width:${2390 - nx}px">` +
    `<div class="n">${n}</div><div><b>${title}</b>${text ? `<span>${text}</span>` : ''}</div></div>`);
  const l = document.createElementNS(NS, 'path');
  l.setAttribute('d', `M${edge},${cy}H${nx - 30}V${cy + dy}H${nx}`);
  l.setAttribute('fill', 'none'); l.setAttribute('stroke', ink); l.setAttribute('stroke-width', '2.5');
  svg.append(l);
  const c = document.createElementNS(NS, 'circle');
  c.setAttribute('cx', edge); c.setAttribute('cy', cy); c.setAttribute('r', 6); c.setAttribute('fill', ink);
  svg.append(c);
}
