import { resolve } from 'node:path';
import { defineConfig } from 'vite';

export default defineConfig({
  build: {
    rollupOptions: {
      input: {
        main: resolve(__dirname, 'index.html'),
        privacy: resolve(__dirname, 'privacy.html'),
        license: resolve(__dirname, 'license.html'),
        support: resolve(__dirname, 'support.html')
      }
    }
  }
});
