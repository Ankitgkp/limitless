{
  const $ = (q, el = document) => el.querySelector(q), $$ = (q, el = document) => [...el.querySelectorAll(q)];
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

  // Films: play while on screen, stop when off, and respect a visitor's pause.
  const icon = playing => `<svg viewBox="0 0 16 16" aria-hidden="true"><path d="${playing ? 'M3 2h4v12H3zM9 2h4v12H9z' : 'M4 2l10 6-10 6z'}"/></svg>`;
  const narrow = matchMedia('(max-width: 640px)');
  const watcher = new IntersectionObserver(list => list.forEach(({ target, isIntersecting }) => {
    if (!isIntersecting) target.pause(); else if (!target.held) target.play().catch(() => {});
  }), { threshold: .2 });
  // Each still image loads shortly before its film scrolls into view, in the right shape for the screen.
  const poster = figure => { $('video', figure).poster = `media/${figure.dataset.film}${narrow.matches ? '-tall' : ''}.jpg`; };
  const approach = new IntersectionObserver(list => list.forEach(e => { if (e.isIntersecting) { poster(e.target); approach.unobserve(e.target); } }), { rootMargin: '800px' });
  $$('.film').forEach(figure => {
    const video = $('video', figure), button = document.createElement('button');
    figure.dataset.film === 'hero' ? poster(figure) : approach.observe(figure);
    video.held = still;
    button.type = 'button'; button.className = 'toggle'; figure.append(button);
    const sync = () => { button.innerHTML = icon(!video.paused); button.setAttribute('aria-label', video.paused ? 'Play animation' : 'Pause animation'); };
    button.onclick = () => { video.held = !video.paused; video.paused ? video.play().catch(() => {}) : video.pause(); };
    video.onplay = video.onpause = sync; sync(); watcher.observe(video);
  });
  narrow.addEventListener('change', () => $$('.film').forEach(f => {
    const v = $('video', f), playing = !v.paused; if (v.poster) poster(f); v.load(); if (playing) v.play().catch(() => {});
  }));
  const theater = $('#theater'), feature = $('video', theater);
  $('#watch').onclick = () => { theater.showModal(); feature.currentTime = 0; feature.play().catch(() => {}); };
  theater.addEventListener('close', () => feature.pause());
  theater.addEventListener('click', e => { if (e.target === theater) theater.close(); });

  $('#copy').onclick = async e => {
    try { await navigator.clipboard.writeText($('#cmd').textContent); e.target.textContent = 'Copied'; }
    catch { getSelection().selectAllChildren($('#cmd')); e.target.textContent = 'Selected'; }
    setTimeout(() => e.target.textContent = 'Copy', 1800);
  };

  // Offer a download only when a published release has one, so the button never leads nowhere.
  // GitHub leaves out drafts. If this request fails, the build instructions simply stay as they are.
  const repo = 'Ankitgkp/limitless';
  fetch(`https://api.github.com/repos/${repo}/releases/latest`, { headers: { Accept: 'application/vnd.github+json' } }).then(r => r.ok ? r.json() : null).then(release => {
    const zip = release?.assets?.find(a => a.name.endsWith('.zip') && a.browser_download_url.startsWith(`https://github.com/${repo}/releases/download/`));
    if (!zip) return;
    $('#download').href = zip.browser_download_url; $('#download').textContent = `Download ${release.tag_name.replace(/^v/, '')} for Mac`;
    $('#size').textContent = zip.size < 1e6 ? `${Math.ceil(zip.size / 1e3)} KB. ` : `${(zip.size / 1e6).toFixed(1)} MB. `;
    $('#release').hidden = false; $('#none').hidden = $('#named').hidden = true; $('#source').textContent = 'Or build it yourself.';
  }).catch(() => {});

  // The trackpad demo. Layouts mirror Layout.preset in Sources/TrackpadProbe/Pad.swift.
  const presets = {
    Media: ['Brightness', 'Volume', 'Previous', 'Play / pause', 'Next'],
    System: ['Brightness', 'Volume', 'Mission Control', 'Show desktop', 'Spotlight', 'Screenshot'],
    Browsing: ['Undo / redo', 'Scroll', 'Back', 'Forward', 'New tab', 'Reload', 'Close tab'],
    Finder: ['Undo / redo', 'Scroll', 'Back', 'Forward', 'New folder', 'Copy', 'Paste', 'Quick Look'],
    Notes: ['Undo / redo', 'Scroll', 'New note', 'Checklist', 'Title', 'Heading', 'Body', 'Find']
  };
  const START = 3 / 110, GAIN = 50, STEP = 6.25; // 3 mm to start; 50 points per full swipe.
  const hud = $('.hud'), demo = $('.demo'), row = $('.row'), values = { Brightness: 75, Volume: 50 };
  const say = (title, value) => {
    hud.classList.toggle('plain', value === undefined); $('b', hud).textContent = title;
    if (value !== undefined) { $('u', hud).style.width = value + '%'; $('span', hud).textContent = Math.round(value) + '%'; }
  };
  const levels = ['Brightness', 'Volume'];
  const nudge = (side, ticks) => {
    const mode = side.mode, v = Math.min(100, Math.max(0, (values[mode] ?? 50) + ticks * STEP)); values[mode] = v;
    side.style.setProperty('--v', v + '%'); side.setAttribute('aria-valuenow', Math.round(v));
    if (mode === 'Brightness') demo.style.setProperty('--lit', .55 + v / 100 * .6);
    if (levels.includes(mode)) say(mode, v);
    else say(mode === 'Scroll' ? (ticks < 0 ? 'Scroll down' : 'Scroll up') : ticks < 0 ? 'Undo' : 'Redo');
  };
  $$('.side').forEach(side => {
    side.tabIndex = 0; side.setAttribute('role', 'slider'); side.setAttribute('aria-orientation', 'vertical'); side.append(document.createElement('span'));
    let from = null, done = 0, live = false;
    side.onpointerdown = e => { side.setPointerCapture(e.pointerId); from = e.clientY; done = 0; live = false; side.classList.add('on'); levels.includes(side.mode) ? say(side.mode, values[side.mode]) : say(side.mode); };
    side.onpointermove = e => {
      if (from === null) return; const h = $('.pad').clientHeight; let d = (from - e.clientY) / h;
      if (!live) { if (Math.abs(d) < START) return; live = true; from = e.clientY; d = 0; }
      const ticks = Math.trunc(d * GAIN / STEP); if (ticks !== done) { nudge(side, ticks - done); done = ticks; }
    };
    side.onpointerup = side.onpointercancel = () => { from = null; side.classList.remove('on'); };
    side.onkeydown = e => { const k = { ArrowUp: 1, ArrowRight: 1, ArrowDown: -1, ArrowLeft: -1 }[e.key]; if (k) { e.preventDefault(); nudge(side, k); } };
    side.onfocus = () => side.matches(':focus-visible') && side.classList.add('on'); side.onblur = () => side.classList.remove('on');
  });
  const choose = name => {
    const [left, right, ...buttons] = presets[name];
    [['.left', left], ['.right', right]].forEach(([q, mode]) => { const s = $(q); s.mode = mode; values[mode] ??= 50; $('span', s).textContent = mode; s.setAttribute('aria-label', mode); s.setAttribute('aria-valuemin', 0); s.setAttribute('aria-valuemax', 100); s.setAttribute('aria-valuenow', values[mode]); s.style.setProperty('--v', levels.includes(mode) ? values[mode] + '%' : '100%'); });
    row.replaceChildren(...buttons.map(label => { const b = document.createElement('button'); b.type = 'button'; b.textContent = label; b.onclick = () => { say(label); b.classList.add('on'); setTimeout(() => b.classList.remove('on'), 260); }; return b; }));
    $$('.presets button').forEach(b => b.setAttribute('aria-pressed', b.textContent === name)); say(name + ' layout');
  };
  $('.presets').append(...Object.keys(presets).map(name => { const b = document.createElement('button'); b.type = 'button'; b.textContent = name; b.onclick = () => choose(name); return b; }));
  choose('Media');

  const ink = $('.pad canvas'), pen = ink.getContext('2d'); let path = null, fade = 0;
  const spot = e => { const r = ink.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  const paint = alpha => {
    const k = devicePixelRatio || 1; if (ink.width !== Math.round(ink.clientWidth * k)) { ink.width = Math.round(ink.clientWidth * k); ink.height = Math.round(ink.clientHeight * k); }
    pen.setTransform(k, 0, 0, k, 0, 0); pen.clearRect(0, 0, ink.clientWidth, ink.clientHeight); if (!path || path.length < 2) return;
    pen.globalAlpha = alpha; pen.lineCap = pen.lineJoin = 'round'; pen.lineWidth = 6; pen.strokeStyle = '#17a8ef'; pen.beginPath(); path.forEach(p => pen.lineTo(...p)); pen.stroke();
  };
  ink.onpointerdown = e => { ink.setPointerCapture(e.pointerId); cancelAnimationFrame(fade); path = [spot(e)]; ink.live = true; say('Drawing'); paint(1); };
  ink.onpointermove = e => { if (ink.live) { path.push(spot(e)); paint(1); } };
  ink.onpointercancel = () => { ink.live = false; path = null; paint(0); };
  ink.onpointerup = () => {
    ink.live = false; const xs = path.map(p => p[0]), ys = path.map(p => p[1]), w = Math.max(...xs) - Math.min(...xs), h = Math.max(...ys) - Math.min(...ys), size = Math.max(w, h);
    // Good enough for a demo: round, and nearly closed. The app compares against your own samples.
    const a = path[0], b = path.at(-1), round = Math.min(w, h) > size * .5 && Math.hypot(a[0] - b[0], a[1] - b[1]) < size * .4;
    say(size < 30 ? 'Draw a circle here' : round ? 'Mission Control' : 'No match. Try a circle');
    const t0 = performance.now(), step = t => { const o = 1 - (t - t0) / 700; paint(Math.max(0, o)); if (o > 0) fade = requestAnimationFrame(step); else path = null; }; fade = requestAnimationFrame(step);
  };
}
