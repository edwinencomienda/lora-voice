# Lora Voice website

The one-screen landing page for [Lora Voice](../README.md), live at
**[lora-voice.laravel.cloud](https://lora-voice.laravel.cloud)**, built with TanStack Start. It builds
to a static site by default (for example on Laravel Cloud), and can also deploy to Cloudflare Workers.

```sh
bun install
bun run dev      # http://localhost:3000
bun run build    # static site in dist/client (prerendered HTML)
bun run start    # serve dist/client on PORT (default 3000)
bun run deploy   # Cloudflare Workers build + wrangler deploy (needs `wrangler login` or CLOUDFLARE_API_TOKEN)
```

The page lives in `src/routes/index.tsx`, and all styling is in `src/styles.css`. To change the dictation
demo, edit `PHRASES`: `spoken` is what the person says (shown live in the recording pill) and
`written` is the clean sentence Lora Voice pastes.

## Deploying to Laravel Cloud

`bun run build` prerenders the page into `dist/client`, a plain static site. Laravel Cloud can
serve it either way:

- **Dynamic app (Bun):** build command `bun install --frozen-lockfile && bun run build`, start
  command `bun run start`. `server.ts` serves `dist/client` on `PORT` (default 3000), listening on
  `::` so Laravel Cloud's IPv6 health checks reach it. It only serves files inside `dist/client`.
- **Static site:** same build command, with the site root set to `dist/client`.

Either way, set the application's root directory to `website`.

The Cloudflare plugin is only loaded when `CLOUDFLARE=1` (which `bun run deploy` sets), because
it needs Node's `module.registerHooks`, which Bun 1.4 doesn't provide.
