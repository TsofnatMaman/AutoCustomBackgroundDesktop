// Draws Src/icons/install.ico and Src/icons/uninstall.ico, and for the site docs/logo.svg and
// docs/favicon.svg, which have no arrow.
// Usage: node scripts/generate_icons.js   (needs Playwright with Chromium)
//
// The icons of the project's versions are one family: a monitor, slanted gradient strokes
// whose bottom is cut by a mountain range, a sun cut out of them, and an install/uninstall
// arrow at the lower left. Only MARK differs between versions.
const { chromium } = require("playwright");
const fs = require("fs");
const path = require("path");

const FRAME = "#6d3fd6", ARROW = "#e11d74";
// The site shows the logo mostly on dark purple: a lighter frame around a lit screen.
const SITE = { frame: "#9a78f5", screen: "#fbf8ff" };

// The arrow of each icon, for the large and the small drawing.
const INSTALL = ["M216 702l74-78h-46v-52h-56v52h-46z", "M5 29l5-5H7v-2.5H3V24H0z"];
const UNINSTALL = ["M216 572l74 78h-46v52h-56v-52h-46z", "M5 21.5l5 5H7V29H3v-2.5H0z"];

// Slanted strokes, drawn on a 1024 grid: [x1, y1, x2, y2, width, center of the gradient].
// The countdown version: "10", with the sun as the hole of the zero, on a monitor that
// hangs from two rings like a calendar page.
const MARK = {
  strokes: [
    [415, 235, 332, 540, 118, [370, 385]],
    [415, 235, 326, 292, 96, [370, 385]],
    [650, 276, 594, 482, 200, [622, 380]],
  ],
  mountains: "M150 690L336 492 434 607 484 494 590 594 880 690Z",
  sun: [622, 379, 50],
  // "DAYS" climbs the slope between the digits. The letters are drawn 50 high, from their
  // baseline up, so no font is needed.
  word: {
    letters: "M0 0V-50H12C46-50 46 0 12 0ZM52 0L74-50 96 0M61-17H87M102-50L122-24 142-50M122-24V0M186-43C174-54 152-52 153-38 154-22 188-30 187-12 186 3 162 3 151-7",
    place: "translate(406 568) rotate(-36) scale(.74)",
  },
  rings: [232, 792],
  // The same mark on the 32 grid of the small sizes.
  small: {
    strokes: [
      [13, 10, 11, 18, 4, [12, 14]],
      [13, 10, 10, 12, 3, [12, 14]],
      [21, 11.5, 19.8, 16.5, 7.4, [20.5, 14]],
    ],
    mountains: "M4 24L11 18 14 21.5 16 18 19.5 21.5 24 24Z",
    sun: [20.4, 14, 1.8],
    rings: [7, 25],
  },
};

const line = ([x1, y1, x2, y2, width], stroke) =>
  `<path d="M${x1} ${y1}L${x2} ${y2}" stroke="${stroke}" stroke-width="${width}" stroke-linecap="round" fill="none"/>`;

function markSvg(mark, reach) {
  const gradients = mark.strokes.map(([, , , , , [x, y]], i) =>
    `<linearGradient id="g${i}" gradientUnits="userSpaceOnUse" x1="${x - reach}" y1="${y - reach * 0.71}" x2="${x + reach}" y2="${y + reach * 0.71}">
      <stop offset="0" stop-color="#5b21b6"/><stop offset=".5" stop-color="#e11d74"/><stop offset="1" stop-color="#f9a826"/></linearGradient>`);
  const [x, y, r] = mark.sun;
  return `<defs>${gradients.join("")}<mask id="land" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">
      <path d="M0 0h1024v1024H0z" fill="#fff"/><path d="${mark.mountains}"/><circle cx="${x}" cy="${y}" r="${r}"/></mask></defs>
    <g mask="url(#land)">${mark.strokes.map((s, i) => line(s, `url(#g${i})`)).join("")}</g>`;
}

const rect = (x, y, w, h, r = 0) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}"/>`;

// Everything in `holes` is cut out of `body`, so the arrow and rings stand clear of it on
// any background.
const cutOut = (body, holes) =>
  `<mask id="clear" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><path d="M0 0h1024v1024H0z" fill="#fff"/>${holes}</mask><g mask="url(#clear)">${body}</g>`;

const wordSvg = ({ letters, place }, color, width) =>
  `<path d="${letters}" transform="${place}" stroke="${color}" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round" fill="none"/>`;

function largeIcon({ arrow, size = 256, frame = FRAME, screen }) {
  const word = size >= 128 && MARK.word; // unreadable below that
  const frameWidth = Math.max(20, 1000 / size); // at least 1.3 pixels
  const body = `<rect x="153" y="141" width="718" height="499" rx="36" fill="none" stroke="${frame}" stroke-width="${frameWidth}"/>
    <g fill="${frame}">${rect(474, 640, 76, 56)}${rect(394, 690, 236, 28, 14)}</g>${markSvg(MARK, 122)}`;
  const holes = (arrow ? rect(96, 548, 220, 220, 16) : "") +
    MARK.rings.map(x => rect(x - 36, 66, 72, 142, 36)).join("") +
    (word ? wordSvg(word, "#000", 38) : "");
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="126 39 772 772">${screen ? `<g fill="${screen}">${rect(153, 141, 718, 499, 36)}</g>` : ""}${cutOut(body, holes)}
    <g fill="${frame}">${MARK.rings.map(x => rect(x - 18, 84, 36, 106, 18)).join("")}</g>
    ${word ? wordSvg(word, FRAME, 13) : ""}
    ${arrow ? `<g fill="${ARROW}"><path d="${arrow[0]}"/>${rect(142, 718, 148, 24, 6)}</g>` : ""}</svg>`;
}

// 16 to 24 pixels: the same idea without the stand, with an arrow large enough to read.
// Even coordinates fall on whole pixels at 16.
function smallIcon({ arrow, frame = FRAME, screen }) {
  const mark = MARK.small;
  const body = `<rect x="1" y="5" width="30" height="20" rx="2" fill="none" stroke="${frame}" stroke-width="2"/>${markSvg(mark, 6)}`;
  const holes = (arrow ? rect(0, 20, 12, 12) : "") + mark.rings.map(x => rect(x - 2, 0, 4, 9)).join("");
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">${screen ? `<g fill="${screen}">${rect(1, 5, 30, 20, 2)}</g>` : ""}${cutOut(body, holes)}
    <g fill="${frame}">${mark.rings.map(x => rect(x - 1, 2, 2, 6)).join("")}</g>
    ${arrow ? `<g fill="${ARROW}"><path d="${arrow[1]}"/>${rect(0, 30, 10, 2)}</g>` : ""}</svg>`;
}

// An ICO file: a directory of PNG images.
function ico(images) {
  const header = Buffer.alloc(6 + 16 * images.length);
  header.writeUInt16LE(1, 2);
  header.writeUInt16LE(images.length, 4);
  let offset = header.length;
  images.forEach(({ size, png }, i) => {
    const entry = 6 + 16 * i;
    header.writeUInt8(size % 256, entry);
    header.writeUInt8(size % 256, entry + 1);
    header.writeUInt16LE(1, entry + 4);
    header.writeUInt16LE(32, entry + 6);
    header.writeUInt32LE(png.length, entry + 8);
    header.writeUInt32LE(offset, entry + 12);
    offset += png.length;
  });
  return Buffer.concat([header, ...images.map(i => i.png)]);
}

(async () => {
  const root = path.join(__dirname, "..");
  const browser = await chromium.launch();
  const page = await browser.newPage();
  for (const [name, arrow] of [["install", INSTALL], ["uninstall", UNINSTALL]]) {
    const images = [];
    for (const size of [16, 20, 24, 32, 48, 64, 128, 256]) {
      const svg = size < 32 ? smallIcon({ arrow }) : largeIcon({ arrow, size });
      await page.setViewportSize({ width: size, height: size });
      await page.setContent(`<style>body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
      images.push({ size, png: await page.screenshot({ omitBackground: true }) });
    }
    fs.writeFileSync(path.join(root, "Src", "icons", `${name}.ico`), ico(images));
  }
  await browser.close();
  fs.writeFileSync(path.join(root, "docs", "logo.svg"), largeIcon(SITE) + "\n");
  fs.writeFileSync(path.join(root, "docs", "favicon.svg"), smallIcon(SITE) + "\n");
})();
