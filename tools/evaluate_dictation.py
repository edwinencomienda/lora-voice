#!/usr/bin/env python3
"""Compare AssemblyAI Dictation prompts using generated speech; API key from stdin."""
import argparse
import concurrent.futures
import json
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = 'Sources/LightWhisper/Transcription/AssemblyAIDictationTranscriber.swift'
CASES = [
    ('filler', "So yeah, let's work on this project.", ["let's work on this project"], ['so yeah'], False),
    ('question', 'All right, so how am I supposed to test it out?', ['how am i supposed to test it out'], ['all right'], True),
    ('correction', 'Send it Tuesday, no wait, Wednesday.', ['wednesday'], ['tuesday', 'no wait'], False),
    ('correction_imean', 'I think this is pretty nice right now. I mean, pretty good.', ['pretty good', 'right now'], ['pretty nice', 'i mean'], False),
    ('meaningful_imean', 'I mean this is okay.', ['i mean', 'okay'], [], False),
    ('greeting', 'Good morning. I have one task for the team.', ['good morning', 'one task'], [], False),
    ('acknowledgment', 'Thank you, sir.', ['thank you'], [], False),
    ('meaningful', 'Actually, that works for me.', ['actually', 'works for me'], [], False),
]

def prompt(source):
    match = re.search(r'private static let llmInstruction = """\n(.*?)\n\s*"""', source, re.S)
    if not match:
        raise ValueError('Could not find dictation instruction')
    return '\n'.join(line.strip() for line in match.group(1).splitlines())

def request(key, instruction, audio):
    boundary = 'LightWhisperEvaluationBoundary'
    config = json.dumps({'llm_instruction': instruction, 'rewrite_mode': 'fast'}).encode()
    body = (f'--{boundary}\r\nContent-Disposition: form-data; name="config"\r\nContent-Type: application/json\r\n\r\n'.encode() + config +
            f'\r\n--{boundary}\r\nContent-Disposition: form-data; name="audio"; filename="audio.wav"\r\nContent-Type: audio/wav\r\n\r\n'.encode() + audio + f'\r\n--{boundary}--\r\n'.encode())
    req = urllib.request.Request('https://dictation.us.assemblyai.com/v1/transcribe/live', data=body, headers={'Authorization': key, 'Content-Type': f'multipart/form-data; boundary={boundary}'})
    start = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=90) as response:
            result = json.load(response)
    except (urllib.error.URLError, ValueError) as exc:
        return None, f'request failed ({type(exc).__name__})', time.monotonic() - start
    if result.get('llm_error') or not result.get('llm_response'):
        return None, 'rewrite unavailable', time.monotonic() - start
    return result['llm_response'], None, time.monotonic() - start

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline-ref', help='Git ref containing the instruction to compare')
    args = parser.parse_args()
    key = input().strip()
    if not key:
        raise SystemExit('Missing API key on stdin')
    prompts = {'current': prompt((ROOT / SOURCE).read_text())}
    if args.baseline_ref:
        source = subprocess.check_output(['git', 'show', f'{args.baseline_ref}:{SOURCE}'], cwd=ROOT, text=True)
        prompts['baseline'] = prompt(source)
    with tempfile.TemporaryDirectory() as directory:
        audio = {}
        for name, spoken, *_ in CASES:
            aiff, wav = Path(directory) / f'{name}.aiff', Path(directory) / f'{name}.wav'
            subprocess.run(['say', '-o', str(aiff), '--', spoken], check=True)
            subprocess.run(['afconvert', '-f', 'WAVE', '-d', 'LEI16@16000', '-c', '1', str(aiff), str(wav)], check=True)
            audio[name] = wav.read_bytes()
        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
            jobs = {(label, case[0]): pool.submit(request, key, instruction, audio[case[0]]) for label, instruction in prompts.items() for case in CASES}
            for label in prompts:
                passed = 0
                for name, _, required, forbidden, question in CASES:
                    text, error, elapsed = jobs[label, name].result()
                    normalized = (text or '').lower().replace('’', "'")
                    ok = error is None and all(word in normalized for word in required) and not any(word in normalized for word in forbidden) and (not question or '?' in normalized)
                    passed += int(ok)
                    print(f'{label} {name}: {"PASS" if ok else "FAIL"} ({elapsed:.1f}s): {text or error}')
                print(f'{label}: {passed}/{len(CASES)} passed')

if __name__ == '__main__':
    main()
