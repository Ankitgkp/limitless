// Product films for the landing page, drawn on a 2D canvas.
// Every frame is a pure function of time, so render.mjs can step the clock and
// always get the same video. Units on the trackpad are millimetres.
const PAD = { w: 160, h: 110, r: 11, depth: 5 };
const TOP = 12, EDGE = 12; // The app's real hit zones, see Pad.swift.
const FONT = '"Inter Display", Inter, system-ui, sans-serif';
const BLUE = '10,132,255', CYAN = '50,200,255';

const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const ease = t => { t = clamp(t); return t * t * t * (t * (6 * t - 15) + 10); };
const ramp = (t, a, b) => ease((t - a) / (b - a));
const mix = (a, b, k) => a + (b - a) * k;
// Fades in over `f` seconds at `a`, out over `f` seconds ending at `b`.
const pulse = (t, a, b, f = 0.25) => Math.min(ramp(t, a, a + f), 1 - ramp(t, b - f, b));

const LIGHT = { bg: '#f5f5f7', ink: '#1d1d1f', top: ['#ffffff', '#e9eaee', '#cfd1d8'], side: ['#8f9299', '#d6d8de', '#a2a5ac'],
  rim: 'rgba(255,255,255,.95)', zone: 'rgba(29,29,31,.055)', line: 'rgba(29,29,31,.10)', label: 'rgba(29,29,31,.62)', shadow: 'rgba(40,44,60,.34)' };
const DARK = { bg: '#000000', ink: '#f5f5f7', top: ['#3a3b40', '#232428', '#141518'], side: ['#0d0d0f', '#4c4e55', '#111114'],
  rim: 'rgba(255,255,255,.32)', zone: 'rgba(255,255,255,.05)', line: 'rgba(255,255,255,.10)', label: 'rgba(245,245,247,.62)', shadow: 'rgba(0,0,0,0)' };

function rounded(x, y, w, h, r) {
  const p = [];
  for (const [cx, cy, a] of [[x + w - r, y + h - r, 0], [x + r, y + h - r, 1], [x + r, y + r, 2], [x + w - r, y + r, 3]])
    for (let i = 0; i <= 12; i++) { const q = (a + i / 12) * Math.PI / 2; p.push([cx + r * Math.cos(q), cy + r * Math.sin(q)]); }
  return p;
}
function hull(points) {
  const s = [...points].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const cross = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const half = list => { const h = []; for (const p of list) { while (h.length > 1 && cross(h.at(-2), h.at(-1), p) <= 0) h.pop(); h.push(p); } h.pop(); return h; };
  return [...half(s), ...half(s.reverse())];
}

class Stage {
  constructor(canvas) { this.canvas = canvas; this.c = canvas.getContext('2d'); this.soft = document.createElement('canvas'); }
  begin(theme) {
    const { c, canvas } = this; this.W = canvas.width; this.H = canvas.height; this.tall = this.H > this.W; this.theme = theme;
    c.setTransform(1, 0, 0, 1, 0, 0); c.globalAlpha = 1; c.fillStyle = theme.bg; c.fillRect(0, 0, this.W, this.H);
  }
  // Pad origin is its lower-left corner. Pitch 90 degrees looks straight down.
  camera({ yaw = 0, pitch = 60, x = .5, y = .6, size = .6, dist = 420 }) {
    const a = yaw * Math.PI / 180, b = pitch * Math.PI / 180, k = size * this.W * dist / PAD.w;
    const [ca, sa, cb, sb] = [Math.cos(a), Math.sin(a), Math.cos(b), Math.sin(b)];
    this.P = (px, py, pz = 0) => {
      const u = px - PAD.w / 2, v = py - PAD.h / 2, X = u * ca - v * sa, Y = u * sa + v * ca;
      const s = k / (dist + Y * cb - pz * sb);
      return [this.W * x + X * s, this.H * y - (Y * sb + pz * cb) * s, s];
    };
  }
  trace(points, close = true) { const { c } = this; c.beginPath(); points.forEach((p, i) => i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1])); if (close) c.closePath(); }
  shape(x, y, w, h, r, z = 0) { return rounded(x, y, w, h, Math.min(r, w / 2, h / 2)).map(p => this.P(p[0], p[1], z)); }
  span(a, b, stops) { const g = this.c.createLinearGradient(a[0], a[1], b[0], b[1]); stops.forEach(([o, s]) => g.addColorStop(o, s)); return g; }

  slab(glint = .5) {
    const { c, theme, soft, W, H } = this, top = this.shape(0, 0, PAD.w, PAD.h, PAD.r), low = this.shape(0, 0, PAD.w, PAD.h, PAD.r, -PAD.depth);
    if (theme === LIGHT) { // Shadow is blurred at quarter size, then scaled up.
      soft.width = W / 4; soft.height = H / 4; const s = soft.getContext('2d'); s.scale(.25, .25); s.fillStyle = theme.shadow;
      for (const [blur, drop, grow] of [[26, 24, 0], [7, 8, -1]]) {
        s.filter = `blur(${blur * W / 6400}px)`; s.beginPath();
        this.shape(-grow, -drop / 2 - grow, PAD.w + 2 * grow, PAD.h + 2 * grow, PAD.r, -PAD.depth).forEach((p, i) => i ? s.lineTo(p[0], p[1]) : s.moveTo(p[0], p[1])); s.fill();
      }
      c.drawImage(soft, 0, 0, W, H);
    } else {
      const m = this.P(PAD.w / 2, PAD.h / 2), g = c.createRadialGradient(m[0], m[1], 0, m[0], m[1], W * .55);
      g.addColorStop(0, 'rgba(70,84,110,.42)'); g.addColorStop(1, 'rgba(0,0,0,0)'); c.fillStyle = g; c.fillRect(0, 0, W, H);
    }
    const l = this.P(0, 0), r = this.P(PAD.w, 0);
    this.trace(hull([...top, ...low])); c.fillStyle = this.span(l, r, [[0, theme.side[0]], [clamp(glint, .1, .9), theme.side[1]], [1, theme.side[2]]]); c.fill();
    this.trace(top); c.fillStyle = this.span(this.P(PAD.w * .1, PAD.h), this.P(PAD.w * .9, 0), [[0, theme.top[0]], [.5, theme.top[1]], [1, theme.top[2]]]); c.fill();
    c.save(); c.clip();
    const q = mix(-60, PAD.w + 60, glint), a = this.P(q - 50, PAD.h), b = this.P(q + 50, PAD.h * .4), v = theme === LIGHT ? .8 : .1;
    c.fillStyle = this.span(a, b, [[0, 'rgba(255,255,255,0)'], [.5, `rgba(255,255,255,${v})`], [1, 'rgba(255,255,255,0)']]); c.fillRect(0, 0, W, H); c.restore();
    this.trace(top); c.lineWidth = W / 900; c.strokeStyle = theme.rim; c.stroke();
  }
  // Text that lies on the surface, using the local slope of the projection.
  label(text, x, y, size, turn = 0, color = this.theme.label, alpha = 1) {
    if (alpha <= 0) return; const { c } = this, o = this.P(x, y), e = .5, u = this.P(x + e, y), v = this.P(x, y - e), k = 1 / e / 10;
    c.save(); c.globalAlpha = alpha; c.setTransform((u[0] - o[0]) * k, (u[1] - o[1]) * k, (v[0] - o[0]) * k, (v[1] - o[1]) * k, o[0], o[1]); c.rotate(turn);
    c.font = `600 ${size * 10}px ${FONT}`; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = color; c.fillText(text, 0, 0); c.restore();
  }
  zone(x, y, w, h, on = 0, level = null, along = 'y') {
    const { c, theme } = this, s = this.shape(x, y, w, h, 3.2); this.trace(s); c.fillStyle = theme.zone; c.fill();
    if (on > 0) {
      c.save(); this.trace(s); c.clip(); c.globalAlpha = on;
      c.fillStyle = `rgba(${BLUE},${level === null ? .95 : .2})`; c.fillRect(0, 0, this.W, this.H);
      if (level !== null) { this.trace(this.shape(x, y, along === 'y' ? w : w * level, along === 'y' ? h * level : h, .1)); c.fillStyle = `rgb(${BLUE})`; c.fill(); }
      c.restore();
    }
    this.trace(s); c.lineWidth = this.W / 1600; c.strokeStyle = theme.line; c.stroke();
  }
  zones({ left = 0, right = 0, lv = null, rv = null, tap = -1, on = 0, names = ['Previous', 'Play / pause', 'Next'], sides = ['Brightness', 'Volume'], show = 1 }) {
    const { c } = this, g = 2, H = PAD.h, W = PAD.w, white = '#fff'; c.save(); c.globalAlpha = show;
    this.zone(g, 5, EDGE - g, H - TOP - 7, left, lv); this.zone(W - EDGE, 5, EDGE - g, H - TOP - 7, right, rv);
    const w = (W - 2 * g - (names.length - 1) * 1.6 - 6) / names.length;
    names.forEach((n, i) => { const x = g + 3 + i * (w + 1.6), hot = i === tap ? on : 0; this.zone(x, H - TOP, w, TOP - g, hot); this.label(n, x + w / 2, H - TOP / 2 - g / 2, 4.1, 0, hot > .5 ? white : this.theme.label, show); });
    this.label(sides[0], g + (EDGE - g) / 2, (H - TOP) / 2 + 2, 4.1, -Math.PI / 2, left > .5 && (lv ?? 1) > .5 ? white : this.theme.label, show);
    this.label(sides[1], W - EDGE + (EDGE - g) / 2, (H - TOP) / 2 + 2, 4.1, Math.PI / 2, right > .5 && (rv ?? 1) > .5 ? white : this.theme.label, show);
    c.restore();
  }
  finger(x, y, a, press = 0) {
    if (a <= 0) return; const { c, theme } = this, R = mix(8.5, 7, press); c.save(); c.globalAlpha = a;
    const ring = r => this.trace(Array.from({ length: 40 }, (_, i) => this.P(x + r * Math.cos(i * Math.PI / 20), y + r * Math.sin(i * Math.PI / 20))));
    ring(R * 1.75); c.fillStyle = theme === LIGHT ? 'rgba(20,24,40,.07)' : `rgba(${CYAN},.13)`; c.fill();
    ring(R); c.fillStyle = theme === LIGHT ? 'rgba(255,255,255,.94)' : 'rgba(255,255,255,.9)'; c.fill();
    c.lineWidth = this.W / 700; c.strokeStyle = theme === LIGHT ? 'rgba(29,29,31,.28)' : 'rgba(255,255,255,.4)'; c.stroke(); c.restore();
  }
  stroke(points, a = 1) {
    if (points.length < 2 || a <= 0) return; const { c } = this, p = points.map(q => this.P(q[0], q[1])); c.save(); c.lineCap = c.lineJoin = 'round';
    for (const [w, o] of [[9, .10], [5.5, .16], [2.2, 1]]) { c.globalAlpha = a * o; this.trace(p, false); c.lineWidth = w * p[0][2]; c.strokeStyle = `rgb(${CYAN})`; c.stroke(); }
    c.restore();
  }
  box(x, y, w, h, r) { this.c.beginPath(); this.c.roundRect(x, y, w, h, r); }
  text(s, x, y, size, { weight = 600, align = 'center', color = this.theme.ink, alpha = 1, track = -.02 } = {}) {
    if (alpha <= 0) return; const { c } = this; c.save(); c.globalAlpha *= alpha; c.font = `${weight} ${size}px ${FONT}`; c.letterSpacing = `${size * track}px`; c.textAlign = align; c.textBaseline = 'middle'; c.fillStyle = color; c.fillText(s, x, y); c.restore();
  }
  // The app's compact overlay, matching SliderPanel.swift.
  hud(cx, cy, title, value, a) {
    if (a <= 0) return; const { c } = this, u = this.W / (this.tall ? 440 : 900), w = 280 * u, h = 46 * u, x = cx - w / 2, y = cy - h / 2 + (1 - a) * 8 * u;
    c.save(); c.globalAlpha = a; this.box(x, y, w, h, 18 * u); c.fillStyle = this.theme === DARK ? '#1d1e22' : 'rgba(0,0,0,.86)'; c.fill();
    if (value === null) this.text(title, x + w / 2, cy, 15 * u, { color: '#fff', track: 0 });
    else {
      this.text(title, x + 16 * u, cy, 15 * u, { align: 'left', color: '#fff', track: 0 }); this.text(Math.round(value) + '%', x + w - 16 * u, cy, 14 * u, { weight: 500, align: 'right', color: '#fff', track: 0 });
      const bx = x + 84 * u, bw = 130 * u; this.box(bx, cy - 3 * u, bw, 6 * u, 3 * u); c.fillStyle = 'rgba(255,255,255,.22)'; c.fill(); this.box(bx, cy - 3 * u, Math.max(6 * u, bw * value / 100), 6 * u, 3 * u); c.fillStyle = `rgb(${BLUE})`; c.fill();
    }
    c.restore();
  }
}

// The volume moves in 6.25-point steps, as the app does, with a short ease per step.
const stepped = v => { const s = 6.25, n = Math.floor(v / s); return (n + ease((v / s - n - .55) / .45)) * s; };

const scenes = {
  // A seamless loop: the camera follows a sine, so the last frame meets the first.
  hero: { length: 12, theme: LIGHT, draw(s, t) {
    const w = Math.sin(t / 12 * 2 * Math.PI), v = Math.cos(t / 12 * 2 * Math.PI);
    s.camera({ yaw: -16 * v, pitch: 47 + 7 * w, x: .5, y: s.tall ? .5 : .49, size: s.tall ? .8 : .56, dist: 330 }); s.slab(.5 - .42 * v);
    const r = ramp(t, .9, 2.6) - ramp(t, 2.9, 3.6) * .35, l = 1 - .62 * ramp(t, 4.6, 5.9), ra = pulse(t, .4, 4), la = pulse(t, 4.1, 6.7);
    const taps = [7.1, 7.9, 8.7], hit = taps.findIndex(a => t >= a - .1 && t < a + .55), hot = hit < 0 ? 0 : pulse(t, taps[hit] - .05, taps[hit] + .55, .14);
    s.zones({ right: ra, rv: .22 + .62 * r, left: la, lv: .92 * l, tap: hit, on: hot });
    s.finger(PAD.w - 7, 5 + (PAD.h - TOP - 7) * (.22 + .62 * r), ra); s.finger(7, 5 + (PAD.h - TOP - 7) * .92 * l, la);
    const x = mix(mix(30, 80, ramp(t, 7.25, 7.8)), 130, ramp(t, 8.05, 8.6)); s.finger(x, PAD.h - 7, pulse(t, 6.8, 9.4), hot);
    const n = ramp(t, 9.7, 10.9), loop = Array.from({ length: 80 }, (_, i) => { const a = Math.PI * (.5 + 2 * i / 79 * .97); return [80 + 25 * Math.cos(a), 47 + 25 * Math.sin(a)]; }).slice(0, 1 + Math.round(79 * n));
    const da = pulse(t, 9.45, 11.7); s.stroke(loop, da); s.finger(...loop.at(-1), Math.min(da, 1 - ramp(t, 11, 11.3)));
  } },
  slide: { length: 8, theme: LIGHT, draw(s, t) {
    const k = ease(t / 8 * 2) - ease(t / 8 * 2 - 1);
    s.camera({ yaw: mix(-26, -20, k), pitch: mix(44, 50, k), x: s.tall ? .47 : .47, y: s.tall ? .62 : .63, size: s.tall ? .88 : .66, dist: 300 }); s.slab(mix(.35, .7, k));
    // Two swipes up and one down, each worth at most half the range at the default gain.
    const a1 = ramp(t, 1, 2.5), a2 = ramp(t, 3.6, 5.1), d = ramp(t, 5.5, 6.8), H = PAD.h - TOP - 7;
    const raw = 31.25 + 31.25 * a1 + 25 * a2 - 56.25 * d, val = stepped(raw), on = pulse(t, .4, 7.6, .3);
    const y1 = mix(.15, .78, a1), y2 = mix(mix(.2, .72, a2), .1, d), y = t < 3.1 ? y1 : y2, fa = Math.max(pulse(t, .5, 3), pulse(t, 3.2, 7.2));
    s.zones({ right: on, rv: val / 100 }); s.finger(PAD.w - 7, 5 + H * y, fa); s.hud(s.W * .5, s.H * (s.tall ? .17 : .16), 'Volume', val, on);
  } },
  tap: { length: 8, theme: LIGHT, draw(s, t) {
    const v = Math.cos(t / 8 * 2 * Math.PI), { c } = s;
    s.camera({ yaw: 5 * v, pitch: 42, x: .5, y: s.tall ? .74 : .77, size: s.tall ? .86 : .6, dist: 340 }); s.slab(.5 - .3 * v);
    const taps = [[1, 1], [3, 2], [4.6, 2], [6.4, 0]], cur = taps.findLast(([a]) => t >= a - .12), hot = cur ? pulse(t, cur[0] - .05, cur[0] + .55, .14) : 0, X = [30, 80, 130];
    s.zones({ tap: cur ? cur[1] : -1, on: hot });
    let x = X[1]; for (let i = 1; i < taps.length; i++) x = mix(x, X[taps[i][1]], ramp(t, taps[i][0] - .75, taps[i][0] - .15));
    s.finger(x, PAD.h - 7, pulse(t, .4, 7.4), hot);
    // Album position: next, next, then previous, and back to the start for the loop.
    const pos = ramp(t, 3.1, 3.7) + ramp(t, 4.7, 5.3) - ramp(t, 6.5, 7.1), play = ramp(t, 1.05, 1.3) * (1 - ramp(t, 7.4, 7.8)), base = 1 - ramp(t, 7.5, 7.95);
    const S = s.tall ? s.W * .4 : s.H * .36, cx = s.W / 2, cy = s.H * (s.tall ? .27 : .24);
    const art = [['#ff6b3d', '#ffc36b', '#7a1f3d'], ['#2b6cff', '#9fd4ff', '#0b1c5c'], ['#f2b8c6', '#fff0dc', '#c2385b']];
    for (let i = 2; i >= 0; i--) { const o = i - pos * base - 0 * i, q = clamp(1 - Math.abs(o) * .5); if (q <= 0) continue; const z = S * mix(.72, 1, clamp(1 - Math.abs(o))), px = cx + o * S * 1.12; cover(s, px - z / 2, cy - z / 2, z, art[i], mix(.25, 1, clamp(1 - Math.abs(o)))); }
    const by = cy + S * .5 + s.W * (s.tall ? .06 : .024), n = 31, bw = S * 1.0 / n;
    for (let i = 0; i < n; i++) { const m = Math.sin(i * .7 + t * 2 * Math.PI) * Math.sin(i * .37 - t * Math.PI * .75) , h = mix(.12, .25 + .75 * Math.abs(m), play) * s.H * .032; c.fillStyle = `rgba(29,29,31,${mix(.25, .85, play)})`; s.box(cx - n * bw / 2 + i * bw + bw * .22, by - h / 2, bw * .56, h, bw * .28); c.fill(); }
  } },
  draw: { length: 8, theme: DARK, draw(s, t) {
    const v = Math.cos(t / 8 * 2 * Math.PI);
    s.camera({ yaw: 12 * v, pitch: 44, x: .5, y: s.tall ? .77 : .75, size: s.tall ? .84 : .56, dist: 330 }); s.slab(.5 - .35 * v); s.zones({ show: .55 });
    const n = ramp(t, 1, 2.5), all = Array.from({ length: 90 }, (_, i) => { const a = Math.PI * (.5 + 2 * i / 89 * .97); return [80 + 29 * Math.cos(a), 48 + 29 * Math.sin(a)]; }), path = all.slice(0, 1 + Math.round(89 * n));
    s.stroke(path, pulse(t, 1, 3.3, .3)); s.finger(...path.at(-1), pulse(t, .6, 2.85));
    windows(s, ramp(t, 2.8, 3.8) - ramp(t, 6.6, 7.6));
    s.hud(s.W / 2, s.H * (s.tall ? .49 : .445), t < 2.75 ? 'Drawing' : 'Mission Control', null, Math.max(pulse(t, 1, 2.7, .2), pulse(t, 2.8, 4.6, .2)));
  } }
};

function cover(s, x, y, z, [a, b, d], alpha) {
  const { c } = s; c.save(); c.globalAlpha = alpha; c.shadowColor = 'rgba(30,30,50,.25)'; c.shadowBlur = z * .12; c.shadowOffsetY = z * .05; s.box(x, y, z, z, z * .07); c.fillStyle = a; c.fill(); c.shadowColor = 'transparent'; c.clip();
  c.fillStyle = b; c.beginPath(); c.arc(x + z * .64, y + z * .4, z * .26, 0, 7); c.fill();
  c.fillStyle = d; c.beginPath(); c.moveTo(x, y + z * .74); c.bezierCurveTo(x + z * .3, y + z * .5, x + z * .5, y + z * .95, x + z, y + z * .62); c.lineTo(x + z, y + z); c.lineTo(x, y + z); c.fill(); c.restore();
}
function windows(s, k) {
  const { c, W, H } = s, u = s.tall ? W / 900 : W / 1600, cx = W / 2, cy = H * (s.tall ? .235 : .215);
  // [stacked x, y, spread x, y, width, height, colour]
  const list = s.tall ? [[-40, -20, -205, -112, 400, 215, '#ff7a45'], [30, 0, 205, -112, 400, 215, '#e9eaee'], [-20, 20, -205, 112, 400, 215, '#2f7bff'], [40, 40, 205, 112, 400, 215, '#ffd166']]
    : [[-70, -28, -480, 0, 330, 215, '#ff7a45'], [-20, -10, -160, 0, 330, 215, '#e9eaee'], [35, 8, 160, 0, 330, 215, '#2f7bff'], [80, 26, 480, 0, 330, 215, '#ffd166']];
  list.forEach(([ax, ay, bx, by, w, h, color], i) => {
    const z = mix(1.12, .92, k), ww = w * u * z, hh = h * u * z, x = cx + mix(ax, bx, k) * u - ww / 2, y = cy + mix(ay, by, k) * u - hh / 2;
    c.save(); c.shadowColor = 'rgba(0,0,0,.6)'; c.shadowBlur = 40 * u; c.shadowOffsetY = 14 * u; s.box(x, y, ww, hh, 13 * u); c.fillStyle = '#f7f7f9'; c.fill(); c.shadowColor = 'transparent'; c.clip();
    c.fillStyle = '#e2e3e8'; c.fillRect(x, y, ww, hh * .12); for (let j = 0; j < 3; j++) { c.fillStyle = '#b4b6be'; c.beginPath(); c.arc(x + (16 + j * 15) * u, y + hh * .06, 4.4 * u, 0, 7); c.fill(); }
    c.fillStyle = color; if (i % 2) c.fillRect(x, y + hh * .12, ww * .28, hh); else { s.box(x + ww * .07, y + hh * .22, ww * .86, hh * .38, 7 * u); c.fill(); }
    c.fillStyle = '#cfd1d8'; const lx = i % 2 ? .36 : .07, ly = i % 2 ? .25 : .7; for (let j = 0; j < (i % 2 ? 5 : 2); j++) { s.box(x + ww * lx, y + hh * (ly + j * .12), ww * [.5, .42, .55, .34, .47][j], hh * .045, 4 * u); c.fill(); }
    c.restore();
  });
}

// The full film: title cards between the scenes, with short fades through the background.
const cards = [
  { length: 3.2, theme: LIGHT, lines: ['Your trackpad has edges.', 'Put them to work.'] },
  { length: 2.2, theme: LIGHT, lines: ['Slide a side.'] }, { scene: 'slide' },
  { length: 2.2, theme: LIGHT, lines: ['Tap the top.'] }, { scene: 'tap' },
  { length: 2.2, theme: DARK, lines: ['Draw in the middle.'] }, { scene: 'draw' },
  { length: 3.6, theme: DARK, lines: ['Limitless', 'For Mac'] }
];
const span = k => k.length ?? scenes[k.scene].length;
scenes.film = { length: cards.reduce((n, k) => n + span(k), 0), theme: LIGHT, draw(s, t) {
  let i = 0; while (i < cards.length - 1 && t >= span(cards[i])) t -= span(cards[i++]);
  const k = cards[i], theme = k.theme ?? scenes[k.scene].theme, a = pulse(t, 0, span(k), .4); s.begin(theme);
  if (k.scene) scenes[k.scene].draw(s, t);
  else k.lines.forEach((line, j) => s.text(line, s.W / 2, s.H * (.5 + (j - (k.lines.length - 1) / 2) * .11), s.H * .085, { alpha: ramp(t, .2 + j * .6, .9 + j * .6), color: j ? (theme === DARK ? '#a1a1a6' : '#6e6e73') : undefined }));
  s.c.globalAlpha = 1 - a; s.c.fillStyle = theme.bg; s.c.fillRect(0, 0, s.W, s.H); s.c.globalAlpha = 1;
} };

window.Films = { scenes, frame(canvas, name, t) { const s = canvas.stage ??= new Stage(canvas); s.begin(scenes[name].theme); scenes[name].draw(s, t); } };
