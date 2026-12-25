# Switch catalog build

Rebuilds `db/romdb.db.gz` + `db/version.json` with the Nintendo Switch source on top of
the upstream romgi catalog.

```sh
cd db/switch
python3 build_switch_catalog.py
cp out/romdb.db.gz ../
cp out/version.json ../
```

Inputs (downloaded automatically on first run):

- upstream romgi catalog: `https://raw.githubusercontent.com/caprado/romgi/main/db/romdb.db.gz`
- Langegen Switch catalog (same JSON pipensx reads):
  `https://raw.githubusercontent.com/Langegen/switch-game-collection/main/EN_catalog.json`

What it adds:

- platform `switch` (Nintendo Switch)
- source `langegen` — one entry + one torrent link per catalog item (7.3k games,
  NSP/NSZ/XCI/NRO), cover art from the Langegen `covers/<topic_id>.jpg` mirror
- torrents rows with the full RuTracker magnet so the app does not need to synthesize one
- `links.torrent_file_index` stays NULL: the app resolves the largest file in the
  torrent on the device (`-1` sentinel in `TorrentServiceImpl.applyFilePriorities`)
