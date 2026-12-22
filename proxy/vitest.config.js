import { fileURLToPath } from 'node:url';
import { defineConfig } from "vitest/config";

/**
 * The proxy's behavioural test run (US-AC01).
 *
 * The Worker is a single default export whose `fetch(request, env)` we can drive directly in Node -
 * every global it uses (fetch/Request/Response/URL/TextEncoder/AbortSignal) exists in Node 20, so the
 * suite needs no deployment, no network, and no Wrangler runtime. The one upstream model call
 * is stubbed on `globalThis.fetch`, which lets the tests prove the boundary: a valid request makes
 * exactly one upstream call and returns a reply or typed safety outcome; an oversized/invalid
 * request is rejected *before* that call; nothing is logged or persisted.
 */
// Vite 8 treats a scheme-prefixed specifier as external before aliases apply, so the
// `cloudflare:workers` double has to be resolved by a plugin that runs first.
const cloudflareWorkersDouble = {
  name: 'cloudflare-workers-double',
  enforce: 'pre',
  resolveId(id) {
    return id === 'cloudflare:workers' ? fileURLToPath(new URL('./test/cloudflare-double.js', import.meta.url)) : null;
  },
};

export default defineConfig({
  plugins: [cloudflareWorkersDouble],
  test: {
    alias: {
      'node-fetch': new URL('./src/apple-fetch.js', import.meta.url).pathname,
    },
    include: ["test/**/*.test.js"],
    environment: "node",
  },
});
