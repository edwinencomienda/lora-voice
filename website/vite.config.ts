import { defineConfig, type PluginOption } from 'vite'
import { tanstackStart } from '@tanstack/react-start/plugin/vite'
import viteReact from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

// Two build targets:
// - Default (`bun run build`): prerenders the page to static HTML in dist/client. Works on any
//   static host (for example Laravel Cloud) and under the Bun runtime.
// - Cloudflare Workers (`bun run deploy` sets CLOUDFLARE=1): adds the Cloudflare plugin. It is
//   imported only for this target because it needs Node's `module.registerHooks`, which Bun
//   doesn't provide, so importing it unconditionally breaks Bun builds.
export default defineConfig(async () => {
  const isCloudflare = process.env.CLOUDFLARE === '1'
  const plugins: PluginOption[] = []

  if (isCloudflare) {
    const { cloudflare } = await import('@cloudflare/vite-plugin')
    plugins.push(cloudflare({ viteEnvironment: { name: 'ssr' } }))
  }

  plugins.push(
    tailwindcss(),
    tanstackStart(isCloudflare ? {} : { prerender: { enabled: true, crawlLinks: true } }),
    viteReact(),
  )

  return {
    resolve: { tsconfigPaths: true },
    plugins,
  }
})
