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

The page lives in `src/routes/index.tsx`, and all styling is in `src/styles.css`.
The interactive demo pairs a spoken phrase with its cleaned text in Mail, Messages, or Notes.
Select an app in the dock to switch examples or replay the current one. Edit `PHRASES` to
change the examples. The SVG in `src/VoiceScene.tsx` animates on first load and when an
example is selected. The keyboard bends, keys pop off, and the computer responds to speech.
With reduced motion enabled, the illustration and transcript appear immediately and stay
still. The preview uses no microphone.

The sun and moon switch in the header follows the system appearance until a visitor
chooses a theme. The browser remembers that choice in local storage under `lora-theme`.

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
