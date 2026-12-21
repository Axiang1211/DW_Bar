import { defineConfig } from "vite";
import { resolve } from "node:path";

// The pages: taskbar capsule (index.html), settings, hover card, usage panel, preview, error report,
// desktop cards (card.html, 2.0.3), the AirPods pop-up (pods.html, 2.0.4).
export default defineConfig({
  clearScreen: false,
  server: { port: 1420, strictPort: true },
  build: {
    target: "es2022",
    outDir: "dist",
    emptyOutDir: true,
    rollupOptions: {
      input: {
        capsule: resolve(import.meta.dirname, "index.html"),
        settings: resolve(import.meta.dirname, "settings.html"),
        tip: resolve(import.meta.dirname, "tip.html"),
        panel: resolve(import.meta.dirname, "panel.html"),
        preview: resolve(import.meta.dirname, "preview.html"),
        report: resolve(import.meta.dirname, "report.html"),
        card: resolve(import.meta.dirname, "card.html"),
        pods: resolve(import.meta.dirname, "pods.html"),
      },
    },
  },
});
