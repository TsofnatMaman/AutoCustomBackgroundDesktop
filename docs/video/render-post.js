// Renders docs/video/post-teaser.html into a vertical (1080x1350) MP4 for social posts.
// Usage: node docs/video/render-post.js [out.mp4]            -> full video
//        node docs/video/render-post.js --stills outDir 1 3 7.5  -> PNG stills at those seconds
// Needs playwright + ffmpeg. Deterministic: every frame is render(t), no real-time recording.
const { chromium } = require('playwright');
const { spawn } = require('child_process');
const path = require('path');
const fs = require('fs');

const FPS = 30;
(async () => {
  const args = process.argv.slice(2);
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1080, height: 1350 }, deviceScaleFactor: 1 })).newPage();
  page.on('pageerror', e => { console.error('pageerror', e); process.exit(1); });
  await page.goto('file://' + path.join(__dirname, 'post-teaser.html'));
  await page.evaluate(() => document.fonts.ready);
  await page.evaluate(() => Promise.all([...document.images].map(i => i.decode())));

  if (args[0] === '--stills') {
    const dir = args[1]; fs.mkdirSync(dir, { recursive: true });
    for (const s of args.slice(2)) {
      await page.evaluate(t => window.render(t), +s);
      await page.screenshot({ path: path.join(dir, `t${s}.png`) });
    }
    await browser.close(); return;
  }

  const out = path.resolve(args[0] || path.join(__dirname, '..', 'post-teaser.mp4'));
  const dur = await page.evaluate(() => window.DURATION);
  const total = Math.round(dur * FPS);
  const ff = spawn('ffmpeg', ['-y', '-f', 'image2pipe', '-framerate', String(FPS), '-i', '-',
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '18', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', '-an', out],
    { stdio: ['pipe', 'inherit', 'inherit'] });
  for (let i = 0; i < total; i++) {
    await page.evaluate(t => window.render(t), i / FPS);
    const buf = await page.screenshot({ type: 'png' });
    if (!ff.stdin.write(buf)) await new Promise(r => ff.stdin.once('drain', r));
  }
  ff.stdin.end();
  await new Promise(r => ff.on('close', r));
  await browser.close();
  console.log('wrote', out, total, 'frames');
})().catch(e => { console.error(e); process.exit(1); });
