#!/usr/bin/env python3
"""Build romgi catalog DB with a Nintendo Switch source (Langegen catalog).

Takes the upstream romgi romdb.db, adds:
  - platform 'switch' (Nintendo Switch)
  - source 'langegen' (Langegen switch-game-collection EN_catalog.json)
  - one entry + torrent-backed link per catalog item (7k+ rutracker magnets)
and writes out/romdb.db, out/romdb.db.gz, out/version.json.
"""
import gzip
import json
import os
import re
import shutil
import sqlite3
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, 'out')
CATALOG_JSON = os.path.join(HERE, 'EN_catalog.json')
BASE_DB = os.path.join(HERE, 'base_romdb.db')
UPSTREAM_VERSION = os.path.join(HERE, 'base_version.json')
WORK_DB = os.path.join(OUT, 'romdb.db')

UPSTREAM_DB_URL = 'https://raw.githubusercontent.com/caprado/romgi/main/db/romdb.db.gz'
UPSTREAM_VERSION_URL = 'https://raw.githubusercontent.com/caprado/romgi/main/db/version.json'
CATALOG_URL = 'https://raw.githubusercontent.com/Langegen/switch-game-collection/main/EN_catalog.json'

PLATFORM_ID = 'switch'
SOURCE_ID = 'langegen'
SOURCE_NAME = 'Langegen Switch Catalog'
SOURCE_HOMEPAGE = 'https://github.com/Langegen/switch-game-collection'

TAG_RE = re.compile(r'\s*(?:\[[^\[\]]*\]|\([^()]*\))\s*$')
BTIH_RE = re.compile(r'btih:([0-9A-Fa-f]{40}|[A-Z2-7a-z2-7]{32})')
SIZE_RE = re.compile(r'([\d]+(?:[.,]\d+)?)\s*([KMGT]i?B|[KMGT])\b', re.I)


def fetch(url, dest, gz_in=False):
    tmp = dest + '.part'
    with urllib.request.urlopen(url, timeout=120) as r, open(tmp, 'wb') as f:
        shutil.copyfileobj(r, f)
    if gz_in:
        with gzip.open(tmp, 'rb') as src, open(dest, 'wb') as dst:
            shutil.copyfileobj(src, dst)
        os.remove(tmp)
    else:
        os.replace(tmp, dest)


def clean_title(title):
    cur = title.strip()
    prev = None
    while cur != prev:
        prev = cur
        cur = TAG_RE.sub('', cur).strip()
    return cur or title.strip()


def slugify(text):
    text = unicodedata.normalize('NFKD', text)
    text = text.encode('ascii', 'ignore').decode('ascii').lower()
    text = re.sub(r'[^a-z0-9]+', '-', text).strip('-')
    return text or 'game'


def search_key(text):
    text = unicodedata.normalize('NFKD', text)
    text = text.encode('ascii', 'ignore').decode('ascii').lower()
    return re.sub(r'[^a-z0-9]', '', text)


def parse_size(s):
    if not s:
        return 0
    m = SIZE_RE.search(s)
    if not m:
        return 0
    val = float(m.group(1).replace(',', '.'))
    unit = m.group(2).upper().rstrip('IB')
    mult = {'K': 1024, 'M': 1024 ** 2, 'G': 1024 ** 3, 'T': 1024 ** 4}.get(unit, 0)
    return int(val * mult)


def detect_format(image_format, title):
    if image_format:
        m = re.search(r'\.?(NSZ|NSP|XCI|XCZ|NRO)\b', image_format, re.I)
        if m:
            return m.group(1).lower()
    m = re.search(r'\[(NSZ|NSP|XCI|XCZ|NRO)(?:[\]\s,])', title, re.I)
    if m:
        return m.group(1).lower()
    return 'nsp'


def infohash_of(magnet):
    m = BTIH_RE.search(magnet or '')
    if not m:
        return None
    raw = m.group(1)
    if len(raw) == 40:
        return raw.lower()
    # base32 → hex
    import base64
    return base64.b32decode(raw.upper()).hex()


def trackers_of(magnet):
    out = []
    for k, v in urllib.parse.parse_qsl(magnet.split('?', 1)[1], keep_blank_values=False):
        if k.lower() == 'tr' and v and v not in out:
            out.append(v)
    return out


def region_of(title):
    t = title.lower()
    if 'usa' in t:
        return 'us'
    if 'eur' in t or 'europe' in t:
        return 'eu'
    if 'jpn' in t or 'japan' in t:
        return 'jp'
    return 'other'


def ensure_inputs():
    os.makedirs(OUT, exist_ok=True)
    if not os.path.exists(BASE_DB):
        print('fetching upstream db...')
        fetch(UPSTREAM_DB_URL, BASE_DB, gz_in=True)
    if not os.path.exists(UPSTREAM_VERSION):
        fetch(UPSTREAM_VERSION_URL, UPSTREAM_VERSION)
    if not os.path.exists(CATALOG_JSON):
        fetch(CATALOG_URL, CATALOG_JSON)


def build():
    ensure_inputs()
    items = json.load(open(CATALOG_JSON, encoding='utf-8'))
    print(f'catalog items: {len(items)}')

    shutil.copyfile(BASE_DB, WORK_DB)
    con = sqlite3.connect(WORK_DB)
    cur = con.cursor()

    # 1) platform
    cur.execute(
        'INSERT OR REPLACE INTO platforms(id, brand, name) VALUES (?,?,?)',
        (PLATFORM_ID, 'Nintendo', 'Nintendo Switch'),
    )

    # 2) wipe any previous run of this source
    cur.execute(
        'DELETE FROM links WHERE source_id = ? OR entry IN '
        '(SELECT slug FROM entries WHERE platform = ?)',
        (SOURCE_ID, PLATFORM_ID),
    )
    cur.execute("DELETE FROM torrents WHERE source_id = ?", (SOURCE_ID,))
    cur.execute("DELETE FROM entries WHERE platform = ?", (PLATFORM_ID,))
    cur.execute(
        "DELETE FROM regions_entries WHERE entry NOT IN (SELECT slug FROM entries)"
    )

    # 3) source + health
    manifest = {
        'auth': {'required': False},
        'capabilities': ['torrent_distribution', 'selective_file_download', 'filename_listing'],
        'delivery': 'torrent',
        'homepage': SOURCE_HOMEPAGE,
        'id': SOURCE_ID,
        'kind': 'catalog',
        'name': SOURCE_NAME,
        'notes': 'Langegen switch-game-collection EN_catalog.json — one rutracker.ru '
                 'magnet per Switch game (NSP/NSZ/XCI/NRO). Torrents are per-game; '
                 'file index is resolved on the device (largest file).',
        'platforms': [PLATFORM_ID],
        'priority': 10,
    }
    cur.execute(
        'INSERT OR REPLACE INTO sources(id, name, homepage, kind, auth_required, priority, manifest_json) '
        'VALUES (?,?,?,?,?,?,?)',
        (SOURCE_ID, SOURCE_NAME, SOURCE_HOMEPAGE, 'catalog', 0, 10, json.dumps(manifest)),
    )

    seen_infohash = {}
    seen_slug = set()
    seen_titles = set()
    title_counts = {}
    for it in items:
        t = clean_title(it.get('title') or '')
        if t:
            title_counts[t] = title_counts.get(t, 0) + 1
    entries = links = 0
    now = int(time.time())

    for it in items:
        raw_title = (it.get('title') or '').strip()
        magnet = (it.get('magnet') or '').strip()
        if not raw_title or not magnet:
            continue
        ih = infohash_of(magnet)
        if not ih:
            continue
        title = clean_title(raw_title)
        tid = str(it.get('topic_id') or ih[:12])
        slug = f'{slugify(title)}-switch-{tid}'
        if slug in seen_slug:
            continue
        seen_slug.add(slug)

        fmt = detect_format(it.get('image_format'), raw_title)
        size = parse_size(it.get('size'))
        cover = (it.get('cover') or '').strip() or None
        title_id = it.get('title_id') or None
        year = (it.get('year') or '').strip() or None
        if title_counts.get(title, 0) > 1:
            # Disambiguate variants that collapse to the same clean title.
            suffix = fmt.upper() + (f', {year}' if year else '')
            base = f'{title} [{suffix}]'
            title = base
            n = 2
            while title in seen_titles:
                title = f'{base} #{n}'
                n += 1
        seen_titles.add(title)
        skey = search_key(title)

        cur.execute(
            'INSERT INTO entries(slug, rom_id, search_key, title, platform, boxart_url, ra_game_id, ra_num_achievements) '
            'VALUES (?,?,?,?,?,?,NULL,NULL)',
            (slug, title_id or tid, skey, title, PLATFORM_ID, cover),
        )
        entries += 1

        cur.execute(
            'INSERT OR IGNORE INTO regions_entries(entry, region) VALUES (?,?)',
            (slug, region_of(raw_title)),
        )

        fname = re.sub(r'[\\/:*?"<>|]', ' ', title).strip()
        fname = re.sub(r'\s+', ' ', fname)
        fname = f'{fname} {tid}.{fmt}' if fname.lower().endswith('.' + fmt) else f'{fname}.{fmt}'

        cur.execute(
            'INSERT INTO links(entry, name, type, format, url, filename, host, size, size_str, '
            'source_url, source_id, requires_auth, torrent_infohash, torrent_file_index, torrent_file_path) '
            'VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
            (
                slug, raw_title[:300], 'Game', fmt, magnet, fname, 'RuTracker',
                size, (it.get('size') or '').strip(), it.get('url') or None, SOURCE_ID, 0,
                ih, None, None,
            ),
        )
        links += 1

        if ih not in seen_infohash:
            trackers = trackers_of(magnet)
            cur.execute(
                'INSERT OR REPLACE INTO torrents(infohash, source_id, name, magnet, torrent_blob, '
                'total_size, piece_length, file_count, trackers_json, added_at) '
                'VALUES (?,?,?,?,NULL,?,NULL,NULL,?,?)',
                (ih, SOURCE_ID, raw_title[:300], magnet, size or None,
                 json.dumps(trackers), now),
            )
            seen_infohash[ih] = True

    print(f'inserted entries={entries} links={links} torrents={len(seen_infohash)}')

    cur.execute(
        'INSERT OR REPLACE INTO source_health(source_id, status, last_checked, reason, entry_count, link_count) '
        'VALUES (?,?,?,?,?,?)',
        (SOURCE_ID, 'ok', now, None, entries, links),
    )

    # 4) rebuild FTS (external-content FTS4 over entries.search_key)
    cur.execute("INSERT INTO entries_fts(entries_fts) VALUES('rebuild')")
    print('fts rebuilt')

    con.commit()
    cur.execute('VACUUM')
    con.commit()

    # 5) version.json
    base_ver = json.load(open(UPSTREAM_VERSION))
    n_entries = cur.execute('SELECT COUNT(*) FROM entries').fetchone()[0]
    n_links = cur.execute('SELECT COUNT(*) FROM links').fetchone()[0]
    n_platforms = cur.execute('SELECT COUNT(*) FROM platforms').fetchone()[0]
    n_sources = cur.execute('SELECT COUNT(*) FROM sources').fetchone()[0]
    n_ra = cur.execute('SELECT COUNT(*) FROM entries WHERE ra_game_id IS NOT NULL').fetchone()[0]
    con.close()

    gz_path = WORK_DB + '.gz'
    raw = open(WORK_DB, 'rb').read()
    with gzip.GzipFile(gz_path, 'wb', compresslevel=9, mtime=0) as f:
        f.write(raw)
    os.replace(gz_path, os.path.join(OUT, 'romdb.db.gz'))

    ver = {
        'version': datetime.now(timezone.utc).strftime('%Y%m%d') + '-switch1',
        'generated_at': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'schema_version': 4,
        'min_app_version': base_ver.get('min_app_version', '1.2.0'),
        'size': os.path.getsize(os.path.join(OUT, 'romdb.db.gz')),
        'uncompressed_size': len(raw),
        'entries': n_entries,
        'links': n_links,
        'platforms': n_platforms,
        'sources': n_sources,
        'retroachievements': n_ra,
    }
    json.dump(ver, open(os.path.join(OUT, 'version.json'), 'w'), indent=2)
    print(json.dumps(ver, indent=2))
    print('wet db size', len(raw))


if __name__ == '__main__':
    build()
