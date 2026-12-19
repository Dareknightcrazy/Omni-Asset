import { cp, mkdir } from 'node:fs/promises';

await mkdir('dist', { recursive: true });
const files = [
  'index.html',
  'go.html',
  'Links.js',
  'app.js',
  'style.css',
  'robots.txt',
  'sitemap.xml',
  'googlec7240ba4951e4448.html',
  'lifi.html',
  'lifi-config.js'
];
for (const file of files) {
  try { await cp(file, `dist/${file}`); }
  catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
}
