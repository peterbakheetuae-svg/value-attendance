// The web app's PDF viewer / print and the upload with progress, in a real browser under the production CSP.
// Run from api/:  node --import tsx --test ../app/web_tools/test/
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { createServer } from 'node:http';
import { serve } from '../../web_editor/test/serve.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const HOST = `<!DOCTYPE html><html><head><meta charset="utf-8"><script src="tools/va-tools.js"></script></head>
<body style="margin:0"><div id="host" style="width:900px;height:700px"></div></body></html>`;

/** a real PDF of n Letter pages, each with its number on it */
function pdfOf(n: number): number[] {
  const objs = ['<</Type/Catalog/Pages 2 0 R>>', `<</Type/Pages/Count ${n}/Kids[${Array.from({ length: n }, (_, i) => `${4 + i * 2} 0 R`).join(' ')}]>>`,
    '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>'];
  for (let i = 0; i < n; i++) {
    const s = `BT /F 60 Tf 72 600 Td (Page ${i + 1}) Tj ET`;
    objs.push(`<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources<</Font<</F 3 0 R>>>>/Contents ${5 + i * 2} 0 R>>`, `<</Length ${s.length}>>stream\n${s}\nendstream`);
  }
  let out = '%PDF-1.4\n'; const at: number[] = [];
  objs.forEach((o, i) => { at.push(out.length); out += `${i + 1} 0 obj${o}endobj\n`; });
  const x = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n${at.map((a) => `${String(a).padStart(10, '0')} 00000 n \n`).join('')}trailer<</Size ${objs.length + 1}/Root 1 0 R>>\nstartxref\n${x}\n%%EOF`;
  return [...Buffer.from(out, 'latin1')];
}

let srv: any; let browser: any; let page: any; const problems: string[] = [];
before(async () => {
  srv = await serve({ '/valunivo/': HOST });
  browser = await chromium.launch();
  page = await browser.newPage({ viewport: { width: 1000, height: 800 } });
  page.on('console', (m: any) => { if (m.type() === 'error' || /Refused to|Content Security Policy/.test(m.text())) problems.push(m.text()); });
  page.on('pageerror', (e: any) => problems.push('pageerror: ' + e.message));
  await page.goto(srv.base + '/valunivo/');
});
after(async () => { await browser?.close(); srv?.server.close(); });
const inked = () => page.evaluate(() => [...document.querySelectorAll('.va-pdf-page canvas')].map((c: any) => {
  const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data; let n = 0;
  for (let i = 0; i < d.length; i += 4) if (d[i + 3] && d[i] < 100) n++;
  return n;
}));

test('a PDF opens in the page: every page has its place, the ones on screen are drawn, zoom redraws', async () => {
  const n = await page.evaluate((b: number[]) => (window as any).VaTools.pdf(document.getElementById('host'), new Uint8Array(b)), pdfOf(12));
  assert.equal(n, 12);
  assert.equal(await page.locator('.va-pdf-page').count(), 12);
  await page.waitForSelector('.va-pdf-page canvas');
  assert.ok((await inked()).every((x: number) => x > 200), 'the drawn pages have ink');
  assert.ok(await page.locator('.va-pdf-page canvas').count() < 12, 'pages far below are not drawn yet');
  await page.evaluate(() => { const b = document.querySelector('.va-pdf')!; b.scrollTop = b.scrollHeight; });
  await page.waitForFunction(() => document.querySelectorAll('.va-pdf-page')[11].querySelector('canvas'));
  const w = await page.evaluate(() => (document.querySelector('.va-pdf-page') as any).offsetWidth);
  await page.click('button[aria-label="تكبير"]');
  assert.ok(await page.evaluate(() => (document.querySelector('.va-pdf-page') as any).offsetWidth) > w);
  assert.deepEqual(problems, [], 'nothing refused by the CSP');
});

test('print: the document\'s pages, at its own size, in a frame of this origin', async () => {
  await page.evaluate(() => {
    const add = document.body.appendChild.bind(document.body);
    (document.body as any).appendChild = (f: any) => { const r = add(f);
      if (f.tagName === 'IFRAME') { const on = f.onload; f.onload = async () => { f.contentWindow.print = () => { (window as any).printed = { imgs: [...f.contentDocument.images].map((i: any) => [i.complete, i.naturalWidth]), css: f.contentDocument.querySelector('style').textContent }; }; on(); }; }
      return r; };
  });
  assert.equal(await page.evaluate((b: number[]) => (window as any).VaTools.printPdf(new Uint8Array(b)), pdfOf(3)), 3);
  const p = await page.evaluate(() => (window as any).printed);
  assert.deepEqual(p.imgs, [[true, 1700], [true, 1700], [true, 1700]]);
  assert.match(p.css, /size:612pt 792pt/);
  assert.deepEqual(problems, []);
});

test('a file that is not a PDF is an error, not an endless spinner', async () => {
  assert.equal(await page.evaluate(() => (window as any).VaTools.pdf(document.getElementById('host'), new Uint8Array([1, 2, 3])).then(() => 'ok', () => 'error')), 'error');
});

test('upload: progress up to the whole size, headers sent, the answer returned', async () => {
  let got: any = null;
  const api = createServer((req, res) => { let n = 0; req.on('data', (d) => { n += d.length; }); req.on('end', () => { got = { n, auth: req.headers.authorization }; res.writeHead(201); res.end('{"ok":true}'); }); });
  await new Promise<void>((r) => api.listen(0, '127.0.0.1', r));
  await page.route('**/upload-here', (route: any) => route.continue({ url: `http://127.0.0.1:${(api.address() as any).port}/` }));
  const r = await page.evaluate(async (u: string) => { const seen: number[][] = [];
    const a = await (window as any).VaTools.upload(u, '{"Authorization":"Bearer t"}', 'x'.repeat(2_000_000), (s: number, t: number) => seen.push([s, t]));
    return { a, last: seen.at(-1) }; }, srv.base + '/upload-here');
  api.close();
  assert.deepEqual(r, { a: { status: 201, body: '{"ok":true}' }, last: [2_000_000, 2_000_000] });
  assert.deepEqual(got, { n: 2_000_000, auth: 'Bearer t' });
});
