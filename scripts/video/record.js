// Records scripts/video/tour.html into docs/tour.mp4 (+ poster, chapters).
// Usage: node scripts/video/record.js [outDir]   (needs playwright + ffmpeg)
const { chromium } = require('playwright');
const { execFileSync } = require('child_process');
const fs = require('fs'), path = require('path');
const out = path.resolve(process.argv[2] || path.join(__dirname, '../../docs'));
const tmp = fs.mkdtempSync(path.join(require('os').tmpdir(), 'tour-'));
(async () => {
  const b = await chromium.launch();
  const ctx = await b.newContext({ viewport: { width: 1280, height: 720 }, recordVideo: { dir: tmp, size: { width: 1280, height: 720 } } });
  const created = Date.now();
  const p = await ctx.newPage();
  p.on('pageerror', e => console.error('pageerror', e));
  await p.goto('file://' + path.join(__dirname, 'tour.html'));
  await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(500);
  const startOffset = (Date.now() - created) / 1000;
  p.evaluate(() => window.start());
  await p.waitForFunction(() => window.__done === true, null, { timeout: 400000, polling: 500 });
  const chapters = await p.evaluate(() => window.__chapters);
  await p.waitForTimeout(500);
  const vid = await p.video().path();
  await ctx.close(); await b.close();
  fs.writeFileSync(path.join(tmp, 'chapters.json'), JSON.stringify({ startOffset, chapters }, null, 1));
  const mp4 = path.join(out, 'tour.mp4');
  execFileSync('ffmpeg', ['-y', '-ss', String(Math.max(0, startOffset - 0.1)), '-i', vid, '-c:v', 'libx264', '-preset', 'slow', '-crf', '24', '-pix_fmt', 'yuv420p', '-r', '25', '-movflags', '+faststart', '-an', mp4], { stdio: 'inherit' });
  execFileSync('ffmpeg', ['-y', '-ss', '2.2', '-i', mp4, '-frames:v', '1', '-q:v', '4', path.join(out, 'tour-poster.jpg')], { stdio: 'inherit' });
  console.log(JSON.stringify({ startOffset, chapters }, null, 1));
})().catch(e => { console.error(e); process.exit(1); });
