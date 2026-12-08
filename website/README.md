# LightWhisper website

The one-screen landing page for [LightWhisper](../README.md), built with TanStack Start and
deployed to Cloudflare Workers.

```sh
bun install
bun run dev      # http://localhost:3000
bun run build
bun run deploy   # build + wrangler deploy (needs `wrangler login` or CLOUDFLARE_API_TOKEN)
```

The page lives in `src/routes/index.tsx`, and all styling is in `src/styles.css`. To change the dictation
demo, edit `PHRASES`: `spoken` is what the person says (shown live in the recording pill) and
`written` is the clean sentence LightWhisper pastes.
