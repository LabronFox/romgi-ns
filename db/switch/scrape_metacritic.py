#!/usr/bin/env python3
"""Scrape Metacritic's best-games browse lists (sorted by Metascore) for the
platforms the romgi catalog carries. Output: db/switch/metacritic_top.json

Usage: python3 scrape_metacritic.py [pages_per_platform=6]
The site's browse pages are server-rendered; each page holds 50 games. We
keep the top `pages` pages per platform, which is all a "best of" tab needs.
"""
import json
import os
import re
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'metacritic_top.json')
UA = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                  'AppleWebKit/537.36 Chrome/124 Safari/537.36'
}

# romgi platform id -> metacritic browse slug (only slugs the site accepts;
# anything else silently falls back to an all-platform list, so it is left out)
PLATFORMS = {
    'switch': 'nintendo-switch',
    'ps1': 'ps1',
    'ps2': 'ps2',
    'ps3': 'ps3',
    'psp': 'psp',
    '3ds': '3ds',
    'nds': 'nintendo-ds',
    'n64': 'nintendo-64',
    'gc': 'gamecube',
    'wii': 'wii',
    'wiiu': 'wii-u',
    'gba': 'game-boy-advance',
    'xbox': 'xbox',
    'x360': 'xbox-360',
    'dc': 'dreamcast',
}

DATE_RE = re.compile(r'<span>([A-Z][a-z]{2} \d{1,2}, \d{4})</span>')
SCORE_RE = re.compile(r'Metascore (\d+) out of 100')
USER_RE = re.compile(r'User score ([\d.]+) out of 10')
GAME_RE = re.compile(r'href="/game/([^"/]+)/')


def url(slug, page):
    base = f'https://www.metacritic.com/browse/game/{slug}/all/all-time/metascore/'
    return base if page == 1 else f'{base}?page={page}'


def fetch(u):
    req = urllib.request.Request(u, headers=UA)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode('utf-8', 'ignore')


def parse_page(h):
    parts = h.split('data-title="')
    out = []
    for chunk in parts[1:]:
        title = chunk.split('"', 1)[0]
        if not title:
            continue
        raw = chunk[:6000]
        sm = SCORE_RE.search(raw)
        if not sm:
            continue
        dm = DATE_RE.search(raw)
        um = USER_RE.search(raw)
        gm = GAME_RE.search(chunk[:2000])
        out.append({
            'title': title,
            'metascore': int(sm.group(1)),
            'date': dm.group(1) if dm else None,
            'user': float(um.group(1)) if um else None,
            'slug': gm.group(1) if gm else None,
        })
    return out


def main():
    pages = int(sys.argv[1]) if len(sys.argv) > 1 else 6
    result = {}
    for plat, slug in PLATFORMS.items():
        seen = set()
        games = []
        for page in range(1, pages + 1):
            try:
                h = fetch(url(slug, page))
            except Exception as e:  # noqa: BLE001
                print(f'{plat} page {page}: {e}')
                break
            rows = parse_page(h)
            if not rows:
                break
            fresh = 0
            for g in rows:
                key = (g['title'], g['metascore'])
                if key in seen:
                    continue
                seen.add(key)
                games.append(g)
                fresh += 1
            print(f'{plat} page {page}: {len(rows)} games ({fresh} new)', flush=True)
            if fresh == 0:
                break
            time.sleep(0.6)
        result[plat] = games
        print(f'{plat}: {len(games)} games total', flush=True)

    json.dump(result, open(OUT, 'w'), indent=1)
    print('wrote', OUT, sum(len(v) for v in result.values()), 'games')


if __name__ == '__main__':
    main()
