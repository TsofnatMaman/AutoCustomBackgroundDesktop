// Tests docs/index.html in a real browser, and fails if any of its code did not run:
//
//   node --test Tests/page.test.js        (needs playwright and its Chromium)
const { test, before, after, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { chromium } = require('playwright');

const PAGE = pathToFileURL(path.join(__dirname, '../docs/index.html')).href;
const FIXTURE = path.join(__dirname, 'fixtures/wpe1-sample.enc');   // see Crypto.Tests.ps1
const KEY = 'correct horse battery staple';
const PICTURE = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', 'base64');
const TOO_BIG = 50 * 1024 * 1024;

let browser, page;
const covered = [];   // what ran, of each page

before(async () => { browser = await chromium.launch(); });

async function open(hash = '', options = {}) {
  page = await browser.newPage({ acceptDownloads: true, ...options });
  page.failures = [];
  page.on('pageerror', (error) => page.failures.push(error));
  await page.clock.install();
  await page.coverage.startJSCoverage();
  await page.goto(PAGE + hash);
}

afterEach(async () => {
  covered.push(...await page.coverage.stopJSCoverage());
  assert.deepEqual(page.failures, []);
  await page.close();
});

const status = (id, text) => page.waitForFunction(([id, text]) => document.getElementById(id).textContent.includes(text), [id, text]);
const message = (name) => page.evaluate((name) => et(name), name);
const file = (name, buffer = PICTURE) => ({ name, mimeType: 'application/octet-stream', buffer });

// Files dropped on the page's box, given by their names and sizes. A size of null is a file
// that cannot be read.
const drop = (files) => page.evaluate((files) => {
  const event = new Event('drop', { cancelable: true });
  event.dataTransfer = { files: files.map(([name, size]) => {
    const made = new File([new Uint8Array(size ?? 1)], name);
    if (size === null) made.arrayBuffer = () => Promise.reject(new Error('unreadable'));
    return made;
  }) };
  document.getElementById('drop').dispatchEvent(event);
}, files);

test('the home page counts down, changes its language and follows the pointer', async () => {
  await open();
  assert.equal(await page.locator('html').getAttribute('dir'), 'rtl');
  await page.click('#lang');
  assert.equal(await page.locator('html').getAttribute('dir'), 'ltr');
  await page.click('#lang');
  assert.equal(await page.locator('html').getAttribute('dir'), 'rtl');
  assert.equal(await page.evaluate(() => t('no such text')), 'no such text');

  // The number on the wallpaper, and the one drawn on the logo's screen.
  const drawn = (id, number) => page.evaluate(([id, number]) => {
    const shapes = document.createElementNS('http://www.w3.org/2000/svg', 'g');
    shapes.innerHTML = TEN;
    const paths = (within) => [...within.querySelectorAll('path')].map((path) => path.getAttribute('d')).join();
    return paths($(id)) === (number === 10 ? paths(shapes) : DIGITS[number]);
  }, [id, number]);
  const shows = async (number) => {
    assert.equal(await page.textContent('.tick'), String(number));
    assert.equal(await drawn('page', number), true, `the logo shows ${number}`);
  };
  for (const number of [10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 10]) {
    await shows(number);
    await page.clock.runFor(1700);
  }

  // From here the days change only when the test moves the clock, however long the pointer takes.
  await page.clock.pauseAt(await page.evaluate(() => Date.now()) + 500);
  // Under the pointer the days change by turning the page, at once and then with every change.
  const turned = async (number) => {
    assert.equal(await drawn('leaf-page', number), true, `the page of ${number} is turned`);
    await page.waitForFunction(() => $('leaf').hidden);
  };
  await shows(9);
  await page.hover('#stagebox', { position: { x: 5, y: 5 } });
  await shows(8);
  await turned(9);
  await page.clock.runFor(1700);
  await shows(7);
  await turned(8);
  assert.notEqual(await page.evaluate(() => $('logo3d').style.getPropertyValue('--ry')), '');
  await page.locator('.tile').first().hover();
  assert.notEqual(await page.evaluate(() => document.querySelector('.tile').style.getPropertyValue('--mx')), '');
  assert.equal(await page.evaluate(() => $('logo3d').style.getPropertyValue('--ry')), '0deg');
  await page.clock.runFor(1700);
  await shows(6);
  assert.equal(await drawn('leaf-page', 8), true, 'no page is turned once the pointer leaves');
});

test('a chapter button moves the video there and is marked', async () => {
  await open('', { reducedMotion: 'reduce' });
  await page.evaluate(() => {
    // The browser of the tests may not have the video's codec.
    Object.defineProperty(vid, 'currentTime', { value: 0, writable: true });
    vid.play = () => Promise.reject(new Error('no codec'));
  });
  await page.locator('#chips button').nth(2).click();
  await page.evaluate(() => vid.dispatchEvent(new Event('timeupdate')));
  assert.equal(await page.locator('#chips [aria-current=true]').getAttribute('data-sec'), '40.6');
});

test('the address chooses the screen', async () => {
  await open('#encrypt');
  assert.equal(await page.locator('#nav-enc').getAttribute('aria-current'), 'page');
  const title = await page.title();
  const go = async (hash) => {
    await page.evaluate((hash) => { location.hash = hash; }, hash);
    await page.waitForFunction((enc) => document.documentElement.classList.contains('is-enc') === enc, hash === '#encrypt');
  };
  await go('#' + await page.evaluate(() => document.querySelector('section[id]').id));
  assert.notEqual(await page.title(), title);
  assert.equal(await page.locator('#nav-enc').getAttribute('aria-current'), null);
  await go('#encrypt');
  assert.equal(await page.title(), title);
  await go('');
  await page.evaluate(() => { location.hash = '#no-such-place'; });
  await page.waitForFunction(() => location.hash === '#no-such-place');
});

test('the key is rated, shown, made and copied', async () => {
  await open('#encrypt', { permissions: ['clipboard-read', 'clipboard-write'] });
  await page.click('#copy');   // nothing to copy yet
  for (const [key, level] of [['short', 'short'], ['twelve chars', 'ok'], ['a key of twenty chars', 'strong']]) {
    await page.fill('#key', key);
    assert.equal(await page.locator('#meter').getAttribute('data-level'), level);
  }
  await page.click('#toggle');
  assert.equal(await page.locator('#key').getAttribute('type'), 'text');
  await page.click('#toggle');
  assert.equal(await page.locator('#key').getAttribute('type'), 'password');

  await page.click('#gen');
  const key = await page.inputValue('#key');
  assert.match(key, /^([A-HJ-NP-Z2-9]{5}-){3}[A-HJ-NP-Z2-9]{5}$/);
  await page.click('#copy');
  await status('copy', await message('btn_copied'));
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), key);
  await page.clock.runFor(1800);
  assert.equal(await page.textContent('#copy'), await message('btn_copy'));

  await page.evaluate(() => { navigator.clipboard.writeText = () => Promise.reject(new Error('refused')); });
  await page.click('#copy');
  await status('enc-status', await message('st_copy_fail'));
});

test('pictures are encrypted, downloaded and open again with the key only', async () => {
  await open('#encrypt');
  await page.fill('#key', KEY);
  await page.evaluate(() => { $('files').click = () => { window.opened = (window.opened ?? 0) + 1; }; });
  await page.click('#drop');
  await page.press('#drop', 'Enter');
  await page.press('#drop', 'a');
  assert.equal(await page.evaluate(() => window.opened), 2);

  await page.setInputFiles('#files', [file('1.jpg'), file('2.png'), file('notes.txt')]);
  await status('enc-status', await page.evaluate(() => et('st_done', { n: 2 })));
  const downloads = [];
  page.on('download', (download) => downloads.push(download));
  await page.click('#dl-all');
  while (downloads.length < 2) { await page.clock.runFor(300); await new Promise((done) => setTimeout(done, 50)); }
  await page.clock.runFor(300);
  assert.deepEqual(downloads.map((download) => download.suggestedFilename()), ['1.jpg.enc', '2.png.enc']);
  await page.click('#lang');   // draws the list again
  assert.equal(await page.locator('#step3').getAttribute('data-done'), 'true');

  const encrypted = fs.readFileSync(await downloads[0].path());
  for (const name of ['1.jpg.enc', '2.png.enc', '3.bmp.enc']) {
    await page.setInputFiles('#decfile', file(name, encrypted));
    await status('dec-status', await message('dec_ok'));
    await page.waitForFunction(() => !$('preview').hidden && $('preview').naturalWidth === 1);
    await page.setInputFiles('#decfile', []);
    await status('dec-status', '');
  }
  // New pictures replace the list, and are still to be downloaded.
  await page.setInputFiles('#files', file('a&b.jpg'));
  await status('enc-status', await message('st_done_one'));
  assert.equal(await page.textContent('#config-note code:last-of-type'), 'backgrounds/a&b.jpg.enc');
  assert.equal(await page.locator('#step3').getAttribute('data-done'), 'false');

  // The language can change while a message is shown.
  await page.setInputFiles('#decfile', FIXTURE);
  await status('dec-status', await message('dec_ok'));
  await page.click('#lang');
  await status('dec-status', await message('dec_ok'));

  await page.fill('#key', 'another long key');
  await page.setInputFiles('#decfile', file('1.jpg.enc', encrypted));
  await status('dec-status', await message('dec_bad'));
  for (const wrong of [Buffer.alloc(10), Buffer.alloc(100)]) {
    await page.setInputFiles('#decfile', []);
    await page.setInputFiles('#decfile', file('1.jpg.enc', wrong));
    await status('dec-status', await message('dec_format'));
  }
});

test('what cannot be encrypted or checked is explained', async () => {
  await open('#encrypt', { reducedMotion: 'reduce' });
  await drop([['1.jpg', 1]]);   // ignored without a key
  await page.setInputFiles('#files', file('1.jpg'));
  await status('enc-status', await message('st_need_key'));
  await page.setInputFiles('#decfile', file('1.jpg.enc'));
  await status('dec-status', await message('dec_need_key'));

  await page.fill('#key', KEY);
  await page.evaluate(() => $('drop').dispatchEvent(new Event('dragover', { cancelable: true })));
  assert.equal(await page.evaluate(() => $('drop').classList.contains('over')), true);
  await drop([['notes.txt', 1]]);
  assert.equal(await page.evaluate(() => $('drop').classList.contains('over')), false);
  await status('enc-status', await message('st_no_images'));
  await drop([['big.jpg', TOO_BIG], ['broken.png', null]]);
  await status('enc-status', await page.evaluate(() => et('st_skipped', { names: 'big.jpg, broken.png' })));
  await drop([['large.bmp', 2 * 1024 * 1024], ['broken.png', null]]);
  await status('enc-status', await page.evaluate(() => et('st_done_one') + '\n' + et('st_skipped', { names: 'broken.png' })));
  assert.equal(await page.textContent('#enc-out .size'), '2.0 MB');

  await page.evaluate((size) => {
    const files = [new File([new Uint8Array(size)], '1.jpg.enc')];
    Object.defineProperty($('decfile'), 'files', { value: files });
    $('decfile').dispatchEvent(new Event('change'));
  }, TOO_BIG);
  await status('dec-status', await message('dec_big'));
});

after(async () => {
  await browser.close();
  // The parts of each script that ran in none of the pages. In a page, the smallest range
  // around a character tells how many times it ran.
  const scripts = new Map();
  for (const { source, functions } of covered) {
    const counts = new Int32Array(source.length);
    const ranges = functions.flatMap((each) => each.ranges).sort((a, b) => (b.endOffset - b.startOffset) - (a.endOffset - a.startOffset));
    for (const { startOffset, endOffset, count } of ranges) counts.fill(count, startOffset, endOffset);
    const ran = scripts.get(source) ?? new Uint8Array(source.length);
    counts.forEach((count, i) => { if (count) ran[i] = 1; });
    scripts.set(source, ran);
  }
  const missed = [];
  for (const [source, ran] of scripts) {
    for (let i = 0; i < ran.length; i++) {
      const from = i;
      while (i < ran.length && !ran[i]) i++;
      const text = source.slice(from, i).trim();
      if (/\w/.test(text)) missed.push(text);
    }
  }
  assert.equal(scripts.size, 2, 'both scripts of the page were measured');
  assert.deepEqual(missed, [], 'code of the page that no test runs');
});
