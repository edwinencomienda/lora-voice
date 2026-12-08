<!-- intent-skills:start -->
## Skill Loading

Before editing files for a substantial task:
- Run `bunx @tanstack/intent@latest list` from the workspace root to see available local skills.
- If a listed skill matches the task, run `bunx @tanstack/intent@latest load <package>#<skill>` before changing files.
- Use the loaded `SKILL.md` guidance while making the change.
- Monorepos: when working across packages, run the skill check from the workspace root and prefer the local skill for the package being changed.
- Multiple matches: prefer the most specific local skill for the package or concern you are changing; load additional skills only when the task spans multiple packages or concerns.
<!-- intent-skills:end -->

## Project Context

One-screen landing page for LightWhisper, the free, open-source macOS dictation app powered by
AssemblyAI. Lives in `website/` inside the main Swift app repo.

### Stack

- TanStack Start (React 19) + TanStack Router, file-based routes in `src/routes/`
- Tailwind CSS v4 is installed, but the page is styled with plain CSS tokens in `src/styles.css`
- Cloudflare Workers deployment via `@cloudflare/vite-plugin` + `wrangler.jsonc` (worker name: `lightwhisper-website`)
- Package manager: bun

### Commands

- `bun run dev`: dev server on port 3000
- `bun run build`: production build
- `bun run deploy`: build + `wrangler deploy` (requires `wrangler login` or `CLOUDFLARE_API_TOKEN`)
- `bun run generate-routes`: regenerate `src/routeTree.gen.ts` after adding/removing routes

### Design decisions

- One centered column: app icon, name, tagline, the demo, GitHub button. It fits one screen
  from 720×620 up; smaller screens scroll instead of clipping.
- The demo is LightWhisper's own floating recording pill, large and centered. It shows the
  raw speech (ums included), then "Transcribing…", then "Pasted", and the clean sentence lands
  below it at a blinking caret. Edit `PHRASES` to change it. It loops on its own (no replay
  button, so GitHub is the only call to action) and never uses the microphone. With reduced
  motion it shows one finished example instead.
- The only background pattern is a faint CSS dot grid (`.page::before`, colored by `--dot`)
  that fades out toward the edges. Keep it quiet; busier patterns (animated lines, rings
  around the pill) were tried and read as messy.
- Apple system fonts only (SF Pro). Don't add web fonts.
- Light/dark follows `prefers-color-scheme`; there's no theme toggle.
- The app icon comes from `../Sources/LightWhisper/Resources/AppIcon.icns`
  (`public/app-icon.png`, `favicon.png`, `apple-touch-icon.png`).
- There's no GitHub release yet, so the main button opens the repo and "Setup guide" links to
  the README's install steps. Point the button at the release once one exists.
- `wrangler.jsonc` `main` points at `@tanstack/react-start/server-entry`; don't change it.
