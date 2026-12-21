import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// npm run dev: the screens reload as they are edited, talking to an ATS that is running.
export default defineConfig({
  plugins: [react()],
  server: { port: 5281, proxy: { '/api': { target: 'http://localhost:5280', changeOrigin: true, headers: { origin: 'http://localhost:5280' } } } },
});
