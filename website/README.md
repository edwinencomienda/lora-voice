# Lora Voice website

The one-screen landing page for [Lora Voice](../README.md), built with TanStack Start. It builds
to a static site by default (for example on Laravel Cloud), and can also deploy to Cloudflare Workers.

```sh
bun install
bun run dev      # http://localhost:3000
bun run build    # static site in dist/client (prerendered HTML)
bun run deploy   # Cloudflare Workers build + wrangler deploy (needs `wrangler login` or CLOUDFLARE_API_TOKEN)
```

The page lives in `src/routes/index.tsx`, and all styling is in `src/styles.css`. To change the dictation
demo, edit `PHRASES`: `spoken` is what the person says (shown live in the recording pill) and
`written` is the clean sentence Lora Voice pastes.

## Deploying to a static host (Laravel Cloud)

`bun run build` prerenders the page into `dist/client`, a plain static site with no server.
On Laravel Cloud, use these settings:

- **Root directory:** `website`
- **Build command:** `bun install --frozen-lockfile && bun run build`
- **Site root (static serving):** `dist/client`

The Cloudflare plugin is only loaded when `CLOUDFLARE=1` (which `bun run deploy` sets), because
it needs Node's `module.registerHooks`, which Bun 1.4 doesn't provide.
