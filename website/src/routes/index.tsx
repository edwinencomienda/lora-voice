import { createFileRoute } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { VoiceScene } from '../VoiceScene'

export const Route = createFileRoute('/')({ component: Home })

const REPO_URL = 'https://github.com/edwinencomienda/lora-voice'
/** Always the newest release's DMG (GitHub redirects /releases/latest/download/<asset>). */
const DOWNLOAD_URL = `${REPO_URL}/releases/latest/download/LoraVoice.dmg`
const SETUP_URL = `${REPO_URL}#install`

const PHRASES = [
  { app: 'Mail', spoken: 'let’s meet Tuesday, no wait, Wednesday at ten AM', written: 'Let’s meet Wednesday at 10 AM.' },
  { app: 'Messages', spoken: 'um can you send me the photos from yesterday', written: 'Can you send me the photos from yesterday?' },
  { app: 'Notes', spoken: 'call Priya at three, actually make it four', written: 'Call Priya at four' },
]

function Demo() {
  const [index, setIndex] = useState(0)
  const [take, setTake] = useState(0)
  const { app, spoken, written } = PHRASES[index]

  return (
    <section className="demo" aria-label="Interactive dictation examples">
      <VoiceScene key={take} />
      <div className="paper">
        <div className="spoken" key={take}>
          <span className="bars" aria-hidden="true">
            {[10, 19, 26, 15, 21, 9].map((height, i) => (
              <i key={i} style={{ height, animationDelay: `${-i * 0.17}s` }} />
            ))}
          </span>
          <span><span className="sr-only">You say </span>{spoken}</span>
        </div>
        <p aria-live="polite"><span className="sr-only">{app} pastes </span>
          <span className="paste" key={take}>{written}</span>
        </p>
      </div>

      <div className="dock" role="group" aria-label="Choose an app to preview">
        {PHRASES.map((item, i) => (
          <button key={item.app} aria-pressed={index === i}
            onClick={() => { setIndex(i); setTake(t => t + 1) }}>
            {item.app}
          </button>
        ))}
      </div>
    </section>
  )
}

function ThemeSwitch() {
  const [dark, setDark] = useState(false)

  useEffect(() => {
    const system = window.matchMedia('(prefers-color-scheme: dark)')
    function sync() {
      const theme = document.documentElement.dataset.theme
      setDark(theme ? theme === 'dark' : system.matches)
    }
    sync()
    system.addEventListener('change', sync)
    return () => system.removeEventListener('change', sync)
  }, [])

  function toggle() {
    const theme = dark ? 'light' : 'dark'
    document.documentElement.dataset.theme = theme
    setDark(!dark)
    try {
      localStorage.setItem('lora-theme', theme)
    } catch {
      // Keep the in-page choice even when storage is disabled.
    }
  }

  return (
    <button className="theme-switch" type="button" role="switch" aria-label="Dark mode"
      aria-checked={dark} title={dark ? 'Switch to light mode' : 'Switch to dark mode'} onClick={toggle}>
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <circle cx="12" cy="12" r="4" />
        <path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5" />
      </svg>
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <path d="M21 13A9 9 0 0 1 11 3a9 9 0 1 0 10 10Z" />
      </svg>
    </button>
  )
}

function Home() {
  return (
    <div className="page">
      <header className="top">
        <a className="wordmark" href="/">
          <img src="/favicon.png" alt="" width={32} height={32} />
          Lora Voice
        </a>
        <nav aria-label="Main">
          <a href={SETUP_URL}>Setup guide</a>
          <a href={REPO_URL}>
            <GitHubMark />
            GitHub ↗
          </a>
          <ThemeSwitch />
        </nav>
      </header>

      <main className="stage">
        <div className="intro">
          <h1>Type with <br />your voice.</h1>
          <p className="tagline">
            Press <kbd>⌥</kbd> <kbd>Space</kbd> and speak in any Mac app.
            Lora Voice cleans up your words and pastes them at your cursor.
          </p>

          <div className="actions">
            <a className="button primary" href={DOWNLOAD_URL}>
              <DownloadIcon />
              Download for Mac
            </a>
            <a className="button secondary" href={REPO_URL}>
              <GitHubMark />
              View on GitHub
            </a>
          </div>
          <p className="fineprint">macOS 14 or later · Apple silicon and Intel</p>
        </div>
        <Demo />
      </main>
      <footer>
        <span>Free and open source</span>
        <span>Requires an AssemblyAI API key</span>
      </footer>
    </div>
  )
}

function DownloadIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
      <path
        d="M8 2v8.5M4.5 7 8 10.5 11.5 7M3 13.5h10"
        stroke="currentColor"
        strokeWidth="1.6"
        fill="none"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  )
}

function GitHubMark() {
  return (
    <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
      <path
        fill="currentColor"
        d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"
      />
    </svg>
  )
}
