// Draws the README banner (docs/images/banner.png, 1280x640) from banner.html with Playwright's own WebKit.
// Usage: WEB_TOOLS=<folder with node_modules> node web/film/banner.mjs
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { serve } from '../serve.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const { webkit } = createRequire(process.env.WEB_TOOLS ? path.join(process.env.WEB_TOOLS, 'x.js') : import.meta.url)('playwright');
const server = await serve(root), browser = await webkit.launch();
const page = await browser.newPage({ viewport: { width: 1280, height: 640 } });
await page.goto(`http://127.0.0.1:${server.address().port}/web/film/banner.html`, { waitUntil: 'load' });
await page.evaluate(() => Promise.all([...document.images].map((i) => i.decode())));
await page.screenshot({ path: path.join(root, 'docs/images/banner.png') });
await browser.close(); server.close();
