import { defineConfig } from 'vite';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('.', import.meta.url));

export default defineConfig({
  root,
  base: '/swap/',
  build: {
    outDir: '../dist/swap',
    emptyOutDir: true
  }
});
