// Shared drawing for the launch and README images. Include at the end of <body>.
const INK = '#EDEBE6', HOT = '#F2B544';
const crook = (size, ink = INK) =>
  `<svg width="${size}" height="${size}" viewBox="27.5 25 60 60"><path d="M42,80V42a12,12 0,0 1,24 0v2.5q0,6.5 6.5,7.5" fill="none" stroke="${ink}" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/><circle cx="54" cy="44" r="4.6" fill="${HOT}"/></svg>`;

const statusIcons = '<span style="display:flex;gap:8px;align-items:center">' +
  '<svg viewBox="0 0 20 16"><rect x="0" y="11" width="3.5" height="5" rx="1"/><rect x="5.5" y="7.5" width="3.5" height="8.5" rx="1"/><rect x="11" y="4" width="3.5" height="12" rx="1"/><rect x="16.5" y="0" width="3.5" height="16" rx="1"/></svg>' +
  '<svg viewBox="0 0 34 16"><rect x="0.75" y="0.75" width="28" height="14.5" rx="4" fill="none" stroke="currentColor" stroke-width="1.5"/><rect x="3" y="3" width="20" height="10" rx="2"/><rect x="30.5" y="5" width="2.5" height="6" rx="1"/></svg></span>';

// Captures are 1080 x 2340. `launch` holds the Product Hunt set, `readme` the theme set.
const dirs = { launch: '../../docs/images/launch/screens', readme: '../../docs/images/screens' };

// A whole screen in a phone `w` wide (bezel included) at (x, y).
function phone(src, x, y, w, { dir = 'launch', dark = false, scale = 1 } = {}) {
  const inner = w - 28, k = inner / 1080, h = inner * 2340 / 1080 + 28;
  const s = scale;
  document.body.insertAdjacentHTML('beforeend',
    `<div class="phone" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px;border-radius:${76 * s}px;padding:${14 * s}px">` +
    `<div class="screen" style="border-radius:${62 * s}px"><img src="${dirs[dir]}/${src}.png" style="top:0" alt="">` +
    `<div class="status${dark ? ' dark' : ''}" style="height:${110 * k}px;font-size:${Math.round(48 * k)}px">` +
    `<span>9:41</span><span class="cam" style="width:${40 * k}px;height:${40 * k}px;margin:${-20 * k}px 0 0 ${-20 * k}px"></span>${statusIcons.replaceAll('<svg ', `<svg style="height:${Math.round(38 * k)}px" `)}</div></div></div>`);
  return h;
}

// The capture's rectangle (sx, sy, sw, sh) shown `w` wide at (x, y).
function zoom(src, [sx, sy, sw, sh], x, y, w, { dir = 'launch' } = {}) {
  const k = w / sw;
  document.body.insertAdjacentHTML('beforeend',
    `<div class="zoom" style="left:${x}px;top:${y}px;width:${w}px;height:${sh * k}px">` +
    `<img src="${dirs[dir]}/${src}.png" style="width:${1080 * k}px;left:${-sx * k}px;top:${-sy * k}px" alt=""></div>`);
  return sh * k;
}

// Line icons on a 24-unit grid, one stroke weight.
const icons = {
  phone: 'M7 2h10q2 0 2 2v16q0 2-2 2H7q-2 0-2-2V4q0-2 2-2M11 18h2',
  terminal: 'M4 3h16q2 0 2 2v14q0 2-2 2H4q-2 0-2-2V5q0-2 2-2M6 8l4 4-4 4m7 0h4',
  cloud: 'M6 19a5 5 0 0 1-1-10 7 7 0 0 1 13.5 1A4.5 4.5 0 0 1 18 19Z',
  chat: 'M6 18H4a2 2 0 0 1-2-2V5q0-2 2-2h16q2 0 2 2v11q0 2-2 2h-9l-5 4ZM7 9h10M7 13h6',
  diff: 'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M9 12h6M12 9v6M9 18h6',
  clip: 'M9 14l7-7a2 2 0 0 1 3 3l-9 9a4 4 0 0 1-6-6L14 3a5 5 0 0 1 7 7L10 21',
  disk: 'M2 14l3-9h14l3 9v5H2zM2 14h20M6 16.5h.1m3 0h.1',
  branch: 'M6 3a2 2 0 1 0 .1 0M6 7v10m0 0a2 2 0 1 0 .1 0M18 3a2 2 0 1 0 .1 0M18 7q0 6-6 6t-6 4',
  pulse: 'M2 12h5l3-9 4 18 3-9h5',
  gauge: 'M3 19a10 10 0 1 1 18 0ZM12 15l5-6M6 11l1 1M12 7v1',
  lock: 'M5 10h14v11H5zM8 10V7a4 4 0 0 1 8 0v3M12 14v3',
  bell: 'M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9M10.3 21a1.94 1.94 0 0 0 3.4 0',
  check: 'M20 6 9 17l-5-5',
  checkCircle: 'M22 11.1V12a10 10 0 1 1-5.9-9.1M22 4 12 14l-3-3',
  shield: 'M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10ZM9 12l2 2 4-4',
  eye: 'M2 12s3-7 10-7 10 7 10 7-3 7-10 7S2 12 2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0',
  eyeOff: 'M9.9 9.9a3 3 0 1 0 4.2 4.2M10.7 5.1A10 10 0 0 1 12 5c7 0 10 7 10 7a13 13 0 0 1-1.7 2.7M6.6 6.6A13.5 13.5 0 0 0 2 12s3 7 10 7a9.7 9.7 0 0 0 5.4-1.6M2 2l20 20',
  sparkle: 'M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9ZM19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8Z',
  grid: 'M5 3h4a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2M15 3h4a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2h-4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2M5 13h4a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2M15 13h4a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2h-4a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2',
  blocks: 'M10 22V8a1 1 0 0 0-1-1H4a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-5a1 1 0 0 0-1-1H2M15 2h5a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-5a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2',
  palette: 'M12 22a10 10 0 1 1 10-10c0 2.2-1.8 3-3.5 3H16a2 2 0 0 0-1.5 3.3A2 2 0 0 1 12 22ZM7.5 11.5h.01M9.5 7h.01M14.5 7h.01',
  note: 'M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M8 13h8M8 17h5',
  cpu: 'M7 5h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2M9.5 9.5h5v5h-5zM9 2v3M15 2v3M9 19v3M15 19v3M2 9h3M2 15h3M19 9h3M19 15h3',
  server: 'M4 3h16a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1M4 14h16a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1M7 6.5h.01M7 17.5h.01',
  globe: 'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M2 12h20M12 2a15 15 0 0 1 0 20 15 15 0 0 1 0-20',
  stop: 'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M9.5 9.5h5v5h-5z',
  swap: 'M16 3l4 4-4 4M20 7H4M8 21l-4-4 4-4M4 17h16',
  arrow: 'M5 12h14M13 6l6 6-6 6',
  key: 'M12 15.5a4.5 4.5 0 1 1-9 0 4.5 4.5 0 1 1 9 0M10.7 12.3 21 2M17 6l3 3M14.5 8.5l2 2',
  noUser: 'M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M13 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0M17 8l5 5M22 8l-5 5',
  question: 'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M9.1 9a3 3 0 0 1 5.8 1c0 2-3 3-3 3M12 17h.01',
  rings: 'M12 3a9 9 0 1 0 9 9M12 8a4 4 0 1 0 4 4',
  stat: 'M4 9h16M4 15h16M10 3 8 21M16 3l-2 18',
  list: 'M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01',
  meters: 'M3 6h18M3 12h12M3 18h7',
  strip: 'M4 9h16a2 2 0 0 1 2 2v2a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-2a2 2 0 0 1 2-2',
  tab: 'M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2M3 16h18M12 16v5',
  download: 'M12 3v12M7 10l5 5 5-5M5 21h14',
  folder: 'M3 7a2 2 0 0 1 2-2h4l2 3h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z',
  type: 'M4 7V4h16v3M9 20h6M12 4v16',
  warn: 'M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0ZM12 9v4M12 17h.01',
  plus: 'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20M12 8v8M8 12h8',
  hold: 'M12 2a10 10 0 1 0 0 20M12 6a6 6 0 1 0 6 6M12 10a2 2 0 1 0 2 2',
  code: 'M16 18l6-6-6-6M8 6l-6 6 6 6',
};

for (const el of document.querySelectorAll('i[data-icon]')) {
  el.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="${icons[el.dataset.icon]}"/></svg>`;
}
for (const el of document.querySelectorAll('i[data-logo]')) {
  el.innerHTML = `<img src="../../app/assets/logos/${el.dataset.logo}.svg" alt="">`;
}
for (const el of document.querySelectorAll('[data-mark]')) {
  el.innerHTML = `${crook(52)}PocketDevDesk`;
}
