#!/usr/bin/env python3
"""Read saved LightWhisper history as JSON, newest first, for local diagnosis."""
import argparse
import datetime
import json
import plistlib
import sys
from pathlib import Path

PREFERENCES = Path.home() / 'Library/Preferences/com.edwinencomienda.lightwhisper.plist'
FIELDS = ('id', 'transcript', 'rawTranscript', 'modelName', 'postProcessingStatus',
          'audioDurationSeconds', 'transcriptionMilliseconds', 'totalToPasteMilliseconds',
          'diagnostics')


def created_at(value):
    if isinstance(value, (int, float)):
        epoch = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)
        try:
            return (epoch + datetime.timedelta(seconds=value)).isoformat()
        except (OverflowError, ValueError):
            return None
    return value if isinstance(value, str) else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--limit', type=int, default=100, help='maximum entries to show (default: 100)')
    args = parser.parse_args()
    if args.limit < 1:
        parser.error('--limit must be positive')
    try:
        with PREFERENCES.open('rb') as file:
            preferences = plistlib.load(file)
        history = json.loads(preferences.get('transcriptHistory', b'[]'))
        if not isinstance(history, list):
            raise ValueError('history is not a list')
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        print(f'Could not read transcript history: {type(error).__name__}', file=sys.stderr)
        return 1
    entries = []
    for item in history[:args.limit]:
        if not isinstance(item, dict):
            continue
        result = {field: item.get(field) for field in FIELDS}
        result['createdAtUTC'] = created_at(item.get('createdAt'))
        path = item.get('recordingPath')
        result['recordingAvailable'] = isinstance(path, str) and Path(path).is_file()
        entries.append(result)
    print(json.dumps({'entries': entries, 'count': len(entries),
                      'rawTranscriptNote': 'Provider output before local processing; AssemblyAI Dictation may already have rewritten it.'}, ensure_ascii=False, indent=2))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
