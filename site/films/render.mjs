// Renders the landing page films. Needs Node, Playwright with Chromium, ffmpeg and the Inter font.
//   node render.mjs            every film
//   node render.mjs hero tap   only these
//   node render.mjs --still hero 2.5 out.jpg [tall]
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT ?? 'playwright');

const here = fileURLToPath(new URL('.', import.meta.url)), media = here + '../media/', FPS = 60;
const sizes = { wide: [1920, 1080], tall: [900, 1100] };
const grab = (page, name, t, q) => page.evaluate(([name, t, q]) => {
  const c = document.querySelector('canvas'); Films.frame(c, name, t); return c.toDataURL('image/jpeg', q).slice(23);
}, [name, t, q]).then(s => Buffer.from(s, 'base64'));

const browser = await chromium.launch();
async function open(shape) {
  const page = await browser.newPage(); page.on('pageerror', e => { console.error(e); process.exit(1); });
  await page.goto('file://' + here + 'index.html');
  await page.evaluate(([w, h]) => Object.assign(document.querySelector('canvas'), { width: w, height: h }), sizes[shape]);
  return page;
}
async function film(name, shape) {
  const page = await open(shape), file = `${media}${name}${shape === 'tall' ? '-tall' : ''}`, length = await page.evaluate(n => Films.scenes[n].length, name);
  const ff = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-c:v', 'mjpeg', '-framerate', FPS, '-i', '-', '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '20', '-threads', '2', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-movflags', '+faststart', file + '.mp4'], { stdio: ['pipe', 'inherit', 'inherit'] });
  for (let i = 0; i < length * FPS; i++) if (!ff.stdin.write(await grab(page, name, i / FPS, .95))) await once(ff.stdin, 'drain');
  ff.stdin.end(); const [code] = await once(ff, 'close'); if (code) throw new Error(`ffmpeg failed on ${name}`);
  await writeFile(file + '.jpg', await grab(page, name, { hero: 2.2, slide: 4.9, tap: 3, draw: 4.2, film: 1.8 }[name], .88)); await page.close(); console.log(file);
}

const args = process.argv.slice(2);
if (args[0] === '--still') { const page = await open(args[4] ?? 'wide'); await writeFile(args[3], await grab(page, args[1], +args[2], .9)); }
else {
  const names = args.length ? args : ['hero', 'slide', 'tap', 'draw', 'film'];
  const jobs = names.flatMap(n => n === 'film' ? [[n, 'wide']] : [[n, 'wide'], [n, 'tall']]);
  await Promise.all([0, 1, 2].map(async () => { for (let j; (j = jobs.shift());) await film(...j); }));
}
await browser.close();
