export function VoiceScene() {
  return (
    <svg className="voice-scene" role="img" aria-label="A frustrated typist bends a keyboard, then speaks to a smiling computer."
      viewBox="0 0 700 440" fill="none" stroke="#201b30" strokeWidth="6" strokeLinecap="round" strokeLinejoin="round">
      <defs>
        <pattern id="dots" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(24)">
          <circle cx="2" cy="2" r="1.4" stroke="none" fill="#201b30"/>
        </pattern>
        <g id="keys" strokeWidth="3.2" fill="#fffdf7">
          <rect width="17" height="15" rx="3"/>
          <rect x="22" width="17" height="15" rx="3"/>
          <rect x="44" width="17" height="15" rx="3"/>
          <rect x="66" width="17" height="15" rx="3"/>
          <rect x="88" width="17" height="15" rx="3"/>
        </g>
        <g id="cap" strokeWidth="4">
          <rect y="5" width="24" height="21" rx="4" fill="#ac9bff"/>
          <rect width="24" height="21" rx="4" fill="#fffdf7"/>
        </g>
        <path id="glint" d="M0-26Q3-3 20 0 3 3 0 26-3 3-20 0-3-3 0-26Z" fill="#ffcf46" strokeWidth="4"/>
      </defs>
      {/* Sound travelling toward the screen */}
      <path className="sound" d="M334 150q18 12 1 29m15-48q37 27 5 63" strokeWidth="7"/>
      <g className="speech">
        <path d="M390 120c-43-12-37-88 14-88h131c65 0 65 91 0 91H434l-53 28Z" fill="#201b30"/>
        <path d="M384 114c-43-12-37-88 14-88h131c65 0 65 91 0 91H428l-53 28Z" fill="#ac9bff"/>
        {[6, 24, 47, 20, 8, 38, 65, 34, 10, 31, 13, 5].map((height, i) => (
          <path key={i} className="wave-bar" strokeWidth="7"
            d={`M${391 + i * 14} ${73 - height / 2}v${height}`}
            style={{ animationDelay: `${480 + (i * 137) % 290}ms` }} />
        ))}
      </g>
      <g className="spark">
        <use href="#glint" x="624" y="77"/>
      </g>
      <g className="spark small">
        <use href="#glint" transform="translate(654 112) scale(.58)"/>
      </g>
      {/* Desk and the listening computer */}
      <path d="M31 409h647m-87 14h42m-212 0h145" strokeWidth="5"/>
      <path d="M533 393c27-32 115-12 126 12H433Z" fill="url(#dots)" stroke="none"/>
      <path d="M475 379v20l14 9h131l28-16v-25Z" fill="#201b30"/>
      <path d="M439 173q0-21 19-21h134q8 0 20 6l44 25q10 6 10 21v164q0 18-16 21l-44 10Z" fill="#8972da"/>
      <path d="M607 178l59 30v160q0 17-16 21l-44 10Z" fill="url(#dots)" stroke="none"/>
      <path d="M625 226v68m12-62v68m12-62v68" strokeWidth="5"/>
      <rect x="433" y="152" width="181" height="246" rx="21" fill="#b9aaff"/>
      <path d="M441 174q0-14 16-14h127" stroke="#e3dcff" strokeWidth="5"/>
      <rect x="450" y="174" width="147" height="145" rx="23" fill="#201b30"/>
      <rect x="454" y="180" width="139" height="138" rx="20" fill="#a5edd8" strokeWidth="4"/>
      <path d="M466 209v-7q0-10 11-10h17m10 0h7" stroke="#fffdf7" strokeWidth="5"/>
      <g className="reaction">
        <path className="blink" d="M488 231v20m49-20v20" strokeWidth="13"/>
        <path d="M492 270q20 27 43 0" strokeWidth="7"/>
        <path d="M471 261h9m66 0h9" stroke="#ff8e71" strokeWidth="7"/>
      </g>
      <rect x="514" y="351" width="77" height="8" rx="4" fill="#201b30" strokeWidth="3"/>
      <circle cx="464" cy="355" r="12" fill="#ffcf46" strokeWidth="4"/>
      <path d="M462 343v14h14" strokeWidth="3"/>
      <path d="M462 397h124" strokeWidth="5"/>
      {/* Torso, neck and rolled sleeves */}
      <path d="M46 407c-2-94 13-154 110-173 74-14 145 15 168 94l-13 79Z" fill="#ffcf46"/>
      <path d="M49 406q-4-98 46-135-28 35-14 92l53 43Z" fill="url(#dots)" stroke="none"/>
      <path d="M126 246q6 51 103 26l-7-33-74-12Z" fill="#fffdf7"/>
      <path d="M152 179q11 38-12 65 23 24 75 16l4-62Z" fill="#ffac83"/>
      <path d="M160 187q13 57 57 60l1-41Z" fill="#201b30" stroke="none"/>
      <path d="M94 278q-44 21-37 80l67 11 22-57" fill="#ffcf46"/>
      <path d="M56 340q40-2 76 22l-9 29-74-15Z" fill="#fffdf7"/>
      {/* Profile */}
      <g className="profile">
        <path d="M154 177c-28-55 0-119 61-119 45 0 70 24 79 63l20 15q12 14-18 17l3 38q-1 42-43 42c-45-1-76-21-85-43" fill="#ffac83"/>
        <path d="M154 184c-25 18-53 0-50-22-35-2-47-44-17-61-28-42 11-73 45-58 6-28 53-42 74-14 23-32 70-17 71 8 45-13 54 35 21 48-18 7-44-4-58-15-3 24-33 34-57 25 10 23 2 39-12 53l-2 26Z" fill="#201b30"/>
        <path d="M103 82q-6-25 28-21m16-6q8-22 30-20" stroke="#756499" strokeWidth="5"/>
        <path d="M177 151c-17-26-51-5-34 23 7 12 20 17 32 10" fill="#ffac83"/>
        <path d="M154 162q8-8 14 8m17 19q6 18 28 26" strokeWidth="4"/>
        <path d="M227 103q15 1 31 10m12-8 16-9" strokeWidth="7"/>
        <ellipse className="blink" cx="252" cy="133" rx="7" ry="14" fill="#201b30" stroke="none"/>
        <ellipse className="blink" cx="284" cy="126" rx="5" ry="11" fill="#201b30" stroke="none"/>
        <g className="mouth">
          <path d="M256 169q12-8 40-5l2 30q-28 0-42-25Z" fill="#201b30"/>
          <path d="M264 177q9-6 20 11-12 0-20-11Z" fill="#fb746b" stroke="none"/>
        </g>
        <path d="M232 160l-5 9m-6-11-5 9m-6-12-4 8" strokeWidth="3"/>
      </g>
      <path className="emphasis" d="M63 48 40 28m14 41-34-4m38 24-18 9" strokeWidth="5"/>
      {/* A buckling keyboard, with keys coming loose */}
      <path d="M286 402q-5-57 45-78l53 10q44 34 16 71Z" fill="#ffac83"/>
      <path d="M45 365q-9 45 36 43h98l-24-64Z" fill="#ffac83"/>
      <g className="keyboard left">
        <g transform="translate(245 285) rotate(-17)">
          <path d="M-145 0H-5L7 21-4 35 9 46 0 79h-145q-10 0-10-10V10q0-10 10-10Z" fill="#ac9bff"/>
          <path d="M-154 65H0" strokeWidth="4"/>
          <use href="#keys" x="-132" y="8"/>
          <use href="#keys" x="-139" y="28"/>
          <rect x="-110" y="49" width="84" height="10" rx="3" fill="#fffdf7" strokeWidth="3"/>
        </g>
      </g>
      <g className="keyboard right">
        <g transform="translate(245 285) rotate(17)">
          <path d="M0 0h144q10 0 10 10v59q0 10-10 10H1l6-19-12-10 11-17-10-14Z" fill="#ac9bff"/>
          <path d="M9 65h144" strokeWidth="4"/>
          <use href="#keys" x="18" y="8"/>
          <use href="#keys" x="28" y="28"/>
          <rect x="26" y="49" width="84" height="10" rx="3" fill="#fffdf7" strokeWidth="3"/>
        </g>
      </g>
      <path className="impact" d="M235 275l-7-15m21 9 5-19m9 25 14-12" strokeWidth="4"/>
      <g className="keycap">
        <use href="#cap" transform="translate(312 234) rotate(-22)"/>
      </g>
      <g className="keycap second">
        <use href="#cap" transform="translate(385 239) rotate(24) scale(.82)"/>
      </g>
      <path className="impact" d="m285 289 18-28m47 28 28-20" strokeWidth="4"/>
      {/* Hands gripping the two ends */}
      <g fill="#ffac83">
        <path d="M76 385c-10-30 11-67 35-75l37-13c22-8 27 14 13 21l-22 10c18-2 24 11 14 22 14 0 16 16 5 22 15 2 12 22-4 27l-39 9H82Q58 404 55 382"/>
        <path d="m139 328-24 10m38 12-30 11m35 11-29 11" strokeWidth="4"/>
        <path d="M400 395q23-40-8-79l-36-16c-18-8-26 13-12 21l17 8c-15-4-23 12-13 21-12 1-17 15-5 23-17 5-10 22 5 27l34 8h15"/>
        <path d="m361 329 15 6m-28 15 22 9m-27 14 21 9" strokeWidth="4"/>
      </g>
      <path d="M47 409h367"/>
    </svg>
  )
}
