// Serves the prerendered site in dist/client (built by `bun run build`) for hosts that run a
// server process, such as Laravel Cloud's dynamic apps. Run it with `bun run start`.
//
// - Listens on PORT (default 3000) on "::", which accepts IPv6 and IPv4. Laravel Cloud's health
//   checks connect over IPv6, so binding to 0.0.0.0 or localhost would fail them.
// - Only serves files inside dist/client: paths are normalized and checked against the root, so
//   "../" tricks and encoded traversal can't read anything else.
import { resolve, sep, normalize } from 'node:path'

const root = resolve(import.meta.dir, 'dist/client')
const port = Number(process.env.PORT) || 3000

const securityHeaders = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'X-Frame-Options': 'DENY',
}

function resolveFile(pathname: string): string | null {
  let decoded: string
  try {
    decoded = decodeURIComponent(pathname)
  } catch {
    return null
  }
  if (decoded.includes('\0')) return null
  const relative = normalize(decoded).replace(/^[/\\]+/, '')
  const full = resolve(root, relative)
  if (full !== root && !full.startsWith(root + sep)) return null
  return full
}

async function fileResponse(path: string, status = 200): Promise<Response | null> {
  const file = Bun.file(path)
  if (!(await file.exists())) return null
  const immutable = path.startsWith(resolve(root, 'assets') + sep)
  return new Response(file, {
    status,
    headers: {
      ...securityHeaders,
      'Cache-Control': immutable ? 'public, max-age=31536000, immutable' : 'public, max-age=300',
    },
  })
}

const server = Bun.serve({
  port,
  hostname: '::',
  async fetch(request) {
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return new Response('Method Not Allowed', { status: 405, headers: { ...securityHeaders, Allow: 'GET, HEAD' } })
    }
    const path = resolveFile(new URL(request.url).pathname)
    if (path) {
      const response =
        (await fileResponse(path)) ?? (await fileResponse(resolve(path, 'index.html')))
      if (response) return response
    }
    return new Response('Not Found', { status: 404, headers: securityHeaders })
  },
})

console.log(`Serving ${root} on http://[::]:${server.port}`)
