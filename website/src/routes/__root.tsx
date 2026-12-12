import { HeadContent, Scripts, createRootRoute } from '@tanstack/react-router'
import type { ReactNode } from 'react'

import appCss from '../styles.css?url'

/** The live site. Social previews need absolute URLs. */
const SITE_URL = 'https://lora-voice.laravel.cloud'
const title = 'Lora Voice: dictation for Mac'
const description =
  'A free, open-source menu bar app for macOS. Press a shortcut, speak, and clean text is pasted at your cursor. Powered by AssemblyAI.'

export const Route = createRootRoute({
  head: () => ({
    meta: [
      { charSet: 'utf-8' },
      { name: 'viewport', content: 'width=device-width, initial-scale=1, viewport-fit=cover' },
      { title },
      { name: 'description', content: description },
      { name: 'color-scheme', content: 'light dark' },
      { property: 'og:title', content: title },
      { property: 'og:description', content: description },
      { property: 'og:type', content: 'website' },
      { property: 'og:url', content: `${SITE_URL}/` },
      { property: 'og:image', content: `${SITE_URL}/app-icon.png` },
    ],
    links: [
      { rel: 'stylesheet', href: appCss },
      { rel: 'canonical', href: `${SITE_URL}/` },
      { rel: 'icon', type: 'image/png', href: '/favicon.png' },
      { rel: 'apple-touch-icon', href: '/apple-touch-icon.png' },
    ],
  }),
  shellComponent: RootDocument,
})

function RootDocument({ children }: { children: ReactNode }) {
  return (
    <html lang="en" suppressHydrationWarning>
      <head>
        <HeadContent />
        {/* Apply the saved scheme before the prerendered body paints. */}
        <script dangerouslySetInnerHTML={{ __html: `
          try {
            const theme = localStorage.getItem('lora-theme')
            if (theme === 'light' || theme === 'dark') document.documentElement.dataset.theme = theme
          } catch {}
        ` }} />
      </head>
      <body>
        {children}
        <Scripts />
      </body>
    </html>
  )
}
