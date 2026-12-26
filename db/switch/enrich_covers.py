#!/usr/bin/env python3
"""Fill entries.boxart_url from libretro-thumbnails Named_Boxarts.

Part of the romgi-ns catalog build (called from build_switch_catalog.py).
For every platform with a libretro-thumbnails repo, list Named_Boxarts via
the GitHub git-trees API (one request per repo, cached), normalise the
file names (drop region/language/rev tags), and for catalog entries whose
boxart_url is empty set it to the raw.githubusercontent.com URL.

Usage (standalone): python3 enrich_covers.py [db_path]
"""
import json
import os
import re
import sqlite3
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE_DIR = os.path.join(HERE, 'covers_cache')

UA = {'User-Agent': 'romgi-ns-catalog-build'}

# romgi platform id -> libretro-thumbnails repo name
PLATFORM_REPOS = {
    'ps1': 'Sony_-_PlayStation',
    'ps2': 'Sony_-_PlayStation_2',
    'psp': 'Sony_-_PlayStation_Portable',
    'psv': 'Sony_-_PlayStation_Vita',
    'ps3': 'Sony_-_PlayStation_3',
    '3ds': 'Nintendo_-_Nintendo_3DS',
    'n3ds': 'Nintendo_-_Nintendo_3DS',
    'nds': 'Nintendo_-_Nintendo_DS',
    'dsi': 'Nintendo_-_Nintendo_DS',
    'n64': 'Nintendo_-_Nintendo_64',
    'gc': 'Nintendo_-_GameCube',
    'wii': 'Nintendo_-_Wii',
    'wiiu': 'Nintendo_-_Wii_U',
    'gb': 'Nintendo_-_Game_Boy',
    'gbc': 'Nintendo_-_Game_Boy_Color',
    'gba': 'Nintendo_-_Game_Boy_Advance',
    'nes': 'Nintendo_-_Nintendo_Entertainment_System',
    'snes': 'Nintendo_-_Super_Nintendo_Entertainment_System',
    'xbox': 'Microsoft_-_Xbox',
    'x360': 'Microsoft_-_Xbox_360',
    'dc': 'Sega_-_Dreamcast',
    'sat': 'Sega_-_Saturn',
    'smd': 'Sega_-_Mega_Drive_-_Genesis',
    'sms': 'Sega_-_Master_System_-_Mark_III',
    'gg': 'Sega_-_Game_Gear',
    'scd': 'Sega_-_Mega-CD_-_Sega_CD',
    'tg16': 'NEC_-_PC_Engine_-_TurboGrafx_16',
    '32x': 'Sega_-_32X',
    'a26': 'Atari_-_2600',
    'lynx': 'Atari_-_Lynx',
}

RAW_BASE = 'https://raw.githubusercontent.com/libretro-thumbnails/{repo}/master/'
API_TREE = ('https://api.github.com/repos/libretro-thumbnails/{repo}/'
            'git/trees/master?recursive=1')

# trailing groups like "(USA)", "(Europe) (En,Fr,De)", "(Rev 1)", "(1998)"
TAG_RE = re.compile(r'\s*\([^()]*\)\s*$')
BRACKET_RE = re.compile(r'\s*\[[^\[\]]*\]\s*$')


def norm(s):
    """Loose title key: punctuation/case-insensitive, region tags removed."""
    s = (s or '').replace('\u2122', ' ').replace('\u00ae', ' ').replace('\u00a9', ' ')
    # No-Intro style "Legend of Zelda, The - ..." -> "The Legend of Zelda - ..."
    m = re.match(r'^(.*?),\s*(The|A|An)\b(.*)$', s, flags=re.IGNORECASE)
    if m:
        s = f'{m.group(2)} {m.group(1)}{m.group(3)}'
    s = unicodedata.normalize('NFKD', s).encode('ascii', 'ignore').decode()
    s = s.lower().replace('&', ' and ')
    s = re.sub(r'[^a-z0-9]+', ' ', s)
    s = re.sub(r'\s+', ' ', s).strip()
    return re.sub(r'^(the|a|an) ', '', s)


def strip_tags(name):
    cur = name.strip()
    prev = None
    while cur != prev:
        prev = cur
        cur = TAG_RE.sub('', cur).strip()
        cur = BRACKET_RE.sub('', cur).strip()
    return cur


def region_rank(name):
    """Lower is better: USA < World < Europe < (no tag) < Japan < other."""
    low = name.lower()
    if '(usa' in low:
        return 1
    if '(world' in low:
        return 2
    if '(europe' in low:
        return 3
    if '(japan' not in low:
        return 4
    if '(japan' in low:
        return 5
    return 6


def fetch_tree(repo):
    os.makedirs(CACHE_DIR, exist_ok=True)
    cache = os.path.join(CACHE_DIR, repo + '.json')
    if os.path.exists(cache) and os.path.getsize(cache) > 100:
        try:
            return json.load(open(cache, encoding='utf-8'))
        except Exception:  # noqa: BLE001
            pass
    url = API_TREE.format(repo=repo)
    last = None
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                data = json.load(r)
            if data.get('truncated'):
                print(f'covers: {repo} tree truncated')
            json.dump(data, open(cache, 'w', encoding='utf-8'))
            return data
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(2 + attempt * 3)
    print(f'covers: {repo} failed: {last}')
    return None


def build_index(repo):
    """norm title -> best raw URL (preferred region wins)."""
    tree = fetch_tree(repo)
    if not tree:
        return {}
    base = RAW_BASE.format(repo=repo)
    best = {}
    for item in tree.get('tree', []):
        path = item.get('path', '')
        if not path.startswith('Named_Boxarts/') or not path.lower().endswith('.png'):
            continue
        fname = path[len('Named_Boxarts/'):]
        stem = fname[:-4]
        key = norm(strip_tags(stem))
        if not key:
            continue
        rank = region_rank(stem)
        prev = best.get(key)
        if prev is None or rank < prev[0]:
            best[key] = (rank, base + urllib.parse.quote(path))
    return {k: v[1] for k, v in best.items()}


def enrich(con, only_platforms=None):
    cur = con.cursor()
    total = 0
    for plat, repo in PLATFORM_REPOS.items():
        if only_platforms and plat not in only_platforms:
            continue
        index = build_index(repo)
        if not index:
            continue
        rows = cur.execute(
            "SELECT slug, title FROM entries WHERE platform=? "
            "AND (boxart_url IS NULL OR boxart_url = '')", (plat,)
        ).fetchall()
        updates = []
        for slug, title in rows:
            url = index.get(norm(title))
            if url:
                updates.append((url, slug))
        if updates:
            cur.executemany('UPDATE entries SET boxart_url=? WHERE slug=?', updates)
            con.commit()
        total += len(updates)
        print(f'covers: {plat}: {len(updates)}/{len(rows)} filled ({len(index)} thumbs)')
    return total


if __name__ == '__main__':
    db = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'out', 'romdb.db')
    con = sqlite3.connect(db)
    print('covers filled:', enrich(con))
    con.close()
