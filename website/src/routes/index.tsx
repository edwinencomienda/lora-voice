import { createFileRoute } from '@tanstack/react-router'
import { useCallback, useEffect, useRef, useState } from 'react'

export const Route = createFileRoute('/')({ component: Home })

const REPO_URL = 'https://github.com/edwinencomienda/lora-voice'
/** Always the newest release's DMG (GitHub redirects /releases/latest/download/<asset>). */
const DOWNLOAD_URL = `${REPO_URL}/releases/latest/download/LoraVoice.dmg`
const SETUP_URL = `${REPO_URL}#install`

/**
 * What someone says (shown live in the floating pill, ums and all) and the clean sentence
 * Lora Voice pastes at their cursor.
 */
const PHRASES = [
  {
    spoken: 'um so the new build is ready for review',
    written: 'The new build is ready for review.',
  },
  {
    spoken: 'can you uh test it on tuesday no wait wednesday',
    written: 'Can you test it on Wednesday?',
  },
  {
    spoken: 'remind me to call Priya at three actually make it four',
    written: 'Remind me to call Priya at four.',
  },
]

type Phase = 'idle' | 'listening' | 'transcribing' | 'pasted'

const WORD_MS = 200

function Home() {
  const [index, setIndex] = useState(0)
  const [phase, setPhase] = useState<Phase>('idle')
  const [heard, setHeard] = useState(0)
  const [result, setResult] = useState<string | null>(null)
  const timers = useRef<number[]>([])

  const clearTimers = () => {
    timers.current.forEach((id) => window.clearTimeout(id))
    timers.current = []
  }
  const after = (ms: number, fn: () => void) => {
    timers.current.push(window.setTimeout(fn, ms))
  }

  /** Dictates phrase `i`, then the next, looping through the list for as long as the page is open. */
  const dictateFrom = useCallback((i: number) => {
    const words = PHRASES[i].spoken.split(' ')
    setIndex(i)
    setHeard(0)
    setPhase('listening')
    words.forEach((_, w) => after(250 + w * WORD_MS, () => setHeard(w + 1)))
    const stop = 250 + words.length * WORD_MS + 300
    after(stop, () => setPhase('transcribing'))
    after(stop + 650, () => {
      setResult(PHRASES[i].written)
      setPhase('pasted')
    })
    after(stop + 650 + 1600, () => {
      dictateFrom((i + 1) % PHRASES.length)
    })
  }, [])

  const play = useCallback(() => {
    clearTimers()
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      setResult(PHRASES[0].written)
      setPhase('idle')
      return
    }
    setPhase('idle')
    after(600, () => dictateFrom(0))
  }, [dictateFrom])

  useEffect(() => {
    play()
    return clearTimers
  }, [play])

  const spoken = PHRASES[index].spoken.split(' ').slice(0, heard).slice(-8).join(' ')
  const showResult = result !== null && phase !== 'listening' && phase !== 'transcribing'

  return (
    <div className="page">
      <header className="top">
        <a className="wordmark" href="/">
          <img src="/favicon.png" alt="" width={22} height={22} />
          Lora Voice
        </a>
        <nav aria-label="Main">
          <a href={SETUP_URL}>Setup guide</a>
          <a href={REPO_URL}>
            <GitHubMark />
            GitHub
          </a>
        </nav>
      </header>

      <main className="stage">
        <img className="app-icon" src="/app-icon.png" alt="" width={72} height={72} />
        <h1>Lora Voice</h1>
        <p className="tagline">
          Dictation for your Mac. Speak in any app, and clean, punctuated text lands at your cursor.
        </p>

        <figure className="demo" aria-label="A dictation demo">
          <div className={`pill ${phase}`} aria-hidden="true">
            <PillContent phase={phase} spoken={spoken} />
          </div>
          <p className={`result${showResult ? ' shown' : ''}`} aria-hidden="true">
            <span key={result ?? ''} className="result-text">
              {result}
            </span>
            <span className="caret" />
          </p>
          <figcaption className="sr-only">
            Someone says “can you uh test it on Tuesday, no wait, Wednesday” and Lora Voice
            pastes “Can you test it on Wednesday?” at the cursor.
          </figcaption>
        </figure>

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
        <p className="fineprint">
          Free and open source. Powered by AssemblyAI. macOS 14 or later, Apple silicon and Intel.
        </p>
      </main>
    </div>
  )
}

/** The pill's contents, as Lora Voice's recording indicator draws them. */
function PillContent({ phase, spoken }: { phase: Phase; spoken: string }) {
  if (phase === 'transcribing') {
    return (
      <>
        <span className="spinner" />
        <span className="live">Transcribing…</span>
      </>
    )
  }
  if (phase === 'pasted') {
    return (
      <>
        <CheckIcon />
        <span className="live">Pasted</span>
      </>
    )
  }
  return (
    <>
      <span className={`bars${phase === 'listening' ? ' moving' : ''}`}>
        {Array.from({ length: 6 }, (_, i) => (
          <i key={i} style={{ animationDelay: `${(i * 157) % 520}ms` }} />
        ))}
      </span>
      <span className={`live${spoken ? '' : ' hint'}`}>{spoken || (phase === 'idle' ? 'Press ⌥ Space and talk' : 'Listening…')}</span>
    </>
  )
}

function CheckIcon() {
  return (
    <svg className="check" viewBox="0 0 14 14" aria-hidden="true">
      <circle cx="7" cy="7" r="7" fill="#34c759" />
      <path d="M4 7.2l2 2 4-4.4" stroke="#fff" strokeWidth="1.6" fill="none" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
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
