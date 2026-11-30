#!/usr/bin/env python3
"""media-tidy: nightly Plex cleanup for NEW files in the media library.

Only touches files it hasn't seen before (or that changed since it last saw them).
It never deletes anything: files it takes out of the library go to a dated holding
folder you can review and delete yourself. Every change is logged so it can be undone.

  media-tidy              apply safe fixes to new files, write a report
  media-tidy --dry-run    show what it would do, change nothing
  media-tidy --baseline   mark everything in the library as already seen, change nothing
                          (run once at install, so the curated library is left alone)

Settings: /etc/media-tidy.conf. Output (reports, logs, holding): see [paths] output.
"""
import configparser, csv, datetime, fcntl, hashlib, json, os, re, shutil, subprocess, sys
import mutagen
from mutagen.id3 import TALB, TPE1, TPE2, TIT2, TRCK, TPOS, TCMP

CONF = os.environ.get('MEDIA_TIDY_CONF', '/etc/media-tidy.conf')
STATE_DIR = os.environ.get('MEDIA_TIDY_STATE', '/var/lib/media-tidy')
AUDIO = {'.mp3', '.flac', '.m4a', '.aiff', '.aif', '.ogg', '.opus', '.alac'}
VIDEO = {'.mkv', '.mp4', '.m4v', '.avi', '.mov'}
IMAGES = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'}
SIDECARS = {'.srt', '.ass', '.ssa', '.sub', '.idx', '.vtt', '.nfo', '.lrc', '.cue', '.log'}  # Plex uses or ignores
JUNK_NAMES = {'.DS_Store', 'Thumbs.db', 'desktop.ini'}
DISC_RE = re.compile(r'^(?P<base>.+?)[\s_\-\(\[]*\b(?:disc|disk|cd)\s*(?P<n>\d{1,2})[\)\]]?$', re.I)
DISC_DIR_RE = re.compile(r'^(?:disc|disk|cd)\s*(\d{1,2})$', re.I)
TRACK_RE = re.compile(r'^\s*(?:(\d{1,2})-)?(\d{1,3})(?!\d)')
COPY_RE = re.compile(r'(\s*-\s*copy|\s+copy|\s*\(\d+\))$', re.I)
PLEX_EXTRAS = {'behind the scenes', 'deleted scenes', 'featurettes', 'interviews', 'scenes',
               'shorts', 'trailers', 'other', 'extras'}          # Plex extras folders: no SxxEyy needed
EPISODE_RE =re.compile(r'[sS]\d{1,2}\s*[eE]\d{1,3}|\b\d{1,2}x\d{2,3}\b')

DRY = '--dry-run' in sys.argv
BASELINE = '--baseline' in sys.argv
TODAY = datetime.date.today().isoformat()

cfg = configparser.ConfigParser(delimiters=('=',), interpolation=None)
cfg.optionxform = str                      # keep show names' capitals
cfg.read(CONF)
MEDIA = cfg.get('paths', 'media', fallback='/mnt/storage/media')
OUT = cfg.get('paths', 'output', fallback='/mnt/storage/shared/media-tidy')
SETTLE = cfg.getint('settings', 'settle_minutes', fallback=60) * 60
TV_LANG = dict(cfg.items('tv-audio-language')) if cfg.has_section('tv-audio-language') else {}
HOLD = os.path.join(OUT, 'holding', TODAY)

report = {'fixed': [], 'held': [], 'needs_you': [], 'waiting': []}
log_rows = []
rel = lambda p: os.path.relpath(p, MEDIA)


def note(kind, msg):
    report[kind].append(msg)


def log(action, path, field='', old='', new=''):
    log_rows.append([datetime.datetime.now().isoformat(timespec='seconds'), action, path, field, old, new])


# ---------------------------------------------------------------- state ---
def load_seen():
    seen = {}
    p = os.path.join(STATE_DIR, 'seen.tsv')
    if os.path.exists(p):
        for row in csv.reader(open(p, encoding='utf-8'), delimiter='\t'):
            if len(row) == 3:
                seen[row[0]] = (int(row[1]), int(row[2]))
    return seen


def save_seen(seen):
    p = os.path.join(STATE_DIR, 'seen.tsv')
    tmp = p + '.tmp'
    with open(tmp, 'w', encoding='utf-8', newline='') as f:
        w = csv.writer(f, delimiter='\t')
        for k in sorted(seen):
            w.writerow([k, *seen[k]])
    os.replace(tmp, p)


def sig(path):
    st = os.stat(path)
    return (st.st_size, st.st_mtime_ns)


def open_files():
    """Paths any process we can see still has open (e.g. a Samba copy in progress)."""
    paths = set()
    for pid in filter(str.isdigit, os.listdir('/proc')):
        try:
            for fd in os.listdir(f'/proc/{pid}/fd'):
                try:
                    paths.add(os.readlink(f'/proc/{pid}/fd/{fd}'))
                except OSError:
                    pass
        except OSError:
            pass
    return paths


# ---------------------------------------------------------------- moves ---
def move(src, dst, why):
    """Move a file or folder. Never overwrites: adds ' (2)' etc. if dst exists."""
    base, ext = os.path.splitext(dst) if os.path.isfile(src) else (dst, '')
    n = 2
    while os.path.exists(dst):
        dst = f'{base} ({n}){ext}'; n += 1
    if not DRY:
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(src, dst)
    log('move', src, why, '', dst)
    return dst


def hold(path, bucket, why):
    dst = move(path, os.path.join(HOLD, bucket, rel(path)), why)
    note('held', f'{rel(path)}  ->  holding/{TODAY}/{bucket}/  ({why})')
    return dst


# ----------------------------------------------------------------- tags ---
class Tags:
    """One small interface over ID3 (mp3/aiff), Vorbis (flac/ogg) and MP4 (m4a) tags."""
    ID3 = {'album': TALB, 'artist': TPE1, 'albumartist': TPE2, 'title': TIT2,
           'track': TRCK, 'disc': TPOS, 'compilation': TCMP}
    VORBIS = {'album': 'album', 'artist': 'artist', 'albumartist': 'albumartist', 'title': 'title',
              'track': 'tracknumber', 'disc': 'discnumber', 'compilation': 'compilation'}
    MP4 = {'album': '\xa9alb', 'artist': '\xa9ART', 'albumartist': 'aART', 'title': '\xa9nam',
           'track': 'trkn', 'disc': 'disk', 'compilation': 'cpil'}

    def __init__(self, path):
        self.path, self.changed = path, {}
        self.f = mutagen.File(path)
        if self.f is None:
            raise ValueError('not a readable audio file')
        if self.f.tags is None:
            self.f.add_tags()
        name = type(self.f).__name__
        self.kind = 'id3' if name in ('MP3', 'AIFF', 'EasyMP3') else 'mp4' if name == 'MP4' else 'vorbis'

    def get(self, k):
        t = self.f.tags
        if self.kind == 'id3':
            fr = t.getall(self.ID3[k].__name__)
            return str(fr[0].text[0]).strip() if fr and fr[0].text else ''
        if self.kind == 'mp4':
            v = t.get(self.MP4[k])
            if not v: return ''
            v = v[0] if isinstance(v, list) else v
            if k in ('track', 'disc'): return str(v[0]) if v[0] else ''
            if k == 'compilation': return '1' if v else ''
            return str(v).strip()
        v = t.get(self.VORBIS[k])
        return v[0].strip() if v else ''

    def set(self, k, v):
        old = self.get(k)
        if old == v: return
        t = self.f.tags
        if self.kind == 'id3':
            t.setall(self.ID3[k].__name__, [self.ID3[k](encoding=3, text=[v])])
        elif self.kind == 'mp4':
            key = self.MP4[k]
            t[key] = [(int(v), 0)] if k in ('track', 'disc') else (v == '1') if k == 'compilation' else [v]
        else:
            t[self.VORBIS[k]] = [v]
        self.changed[k] = (old, v)

    def save(self):
        if not self.changed or DRY: return
        if self.kind == 'id3':
            self.f.save(v2_version=3)
        else:
            self.f.save()


# ---------------------------------------------------------------- music ---
def digest(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def find_duplicate(path, size_index, hashes, pending):
    """Return a library file that is byte-identical to path, else None. Files not yet
    processed this run (pending) don't count, so of two new identical files the first
    processed (the one not named '- Copy') stays and the second goes to holding."""
    for other in size_index.get(os.path.getsize(path), []):
        if other == path or other in pending or not os.path.exists(other): continue
        if other not in hashes: hashes[other] = digest(other)
        if path not in hashes: hashes[path] = digest(path)
        if hashes[other] == hashes[path]:
            return other
    return None


def disc_target(path):
    """'Album Disc 2/01 x.mp3' -> ('Album', 2, 'Album/Disc 2/01 x.mp3'), else None."""
    d = os.path.dirname(path)
    m = DISC_RE.match(os.path.basename(d))
    if not m: return None
    base = m.group('base').rstrip(' -_([').strip()
    if not base: return None
    n = int(m.group('n'))
    parent = os.path.dirname(d)
    album_dir = parent if os.path.basename(parent) == base else os.path.join(parent, base)
    return base, n, os.path.join(album_dir, f'Disc {n}', os.path.basename(path))


def tidy_music(path):
    ext = os.path.splitext(path)[1].lower()
    if ext == '.m4p':
        return hold(path, 'drm', 'iTunes copy-protected, Plex cannot play it')

    # Split-disc folders: "Album Disc 2/" -> "Album/Disc 2/"
    src = path
    dt = disc_target(path)
    if dt:
        base, n, dst = dt
        path = move(path, dst, 'merge disc folders into one album')
        note('fixed', f'{rel(dst)}: moved into one album "{base}", disc {n}')
    try:
        t = Tags(src if DRY else path)
    except Exception as e:
        note('needs_you', f'{rel(path)}: could not read tags ({e})')
        return path

    if dt:
        old_album = t.get('album')
        if not old_album or old_album == os.path.basename(os.path.dirname(os.path.dirname(dst))) \
                or DISC_RE.match(old_album):
            t.set('album', base)
        if not t.get('disc') or t.get('disc').split('/')[0] != str(n):
            t.set('disc', str(n))
    else:
        dm = DISC_DIR_RE.match(os.path.basename(os.path.dirname(path)))
        if dm and not t.get('disc'):
            t.set('disc', str(int(dm.group(1))))

    aa = t.get('albumartist')
    if aa.lower() in ('various', 'various artists', 'va', 'v.a.', 'v/a'):
        t.set('albumartist', 'Various Artists')
        t.set('compilation', '1')
    elif aa and not t.get('artist'):
        t.set('artist', aa)

    tm = TRACK_RE.match(os.path.basename(path))
    if tm:
        if not t.get('track'):
            t.set('track', str(int(tm.group(2))))
        if tm.group(1) and not t.get('disc'):
            t.set('disc', str(int(tm.group(1))))

    for k, (old, new) in t.changed.items():
        log('tag', path, k, old, new)
    if t.changed:
        note('fixed', f'{rel(path)}: ' + ', '.join(f'{k} "{o}" -> "{v}"' for k, (o, v) in t.changed.items()))
    t.save()

    missing = [k for k in ('title', 'album') if not t.get(k)]
    if not t.get('artist') and not t.get('albumartist'): missing.append('artist')
    if missing:
        note('needs_you', f'{rel(path)}: missing {", ".join(missing)} (needs a tracklist)')
    return path


# ------------------------------------------------------------------- tv ---
def probe(path):
    r = subprocess.run(['ffprobe', '-v', 'error', '-show_entries',
                        'stream=index,codec_type:stream_tags=language:stream_disposition=default',
                        '-show_entries', 'format=duration', '-of', 'json', path],
                       capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stderr.strip()[:200])
    return json.loads(r.stdout)


def tidy_tv(path):
    parts = rel(path).split(os.sep)
    show = parts[1] if len(parts) > 2 else None
    name = os.path.basename(path)
    in_extras = any(x.lower() in PLEX_EXTRAS for x in parts[2:-1])
    if not in_extras and not EPISODE_RE.search(name):
        note('needs_you', f'{rel(path)}: no S01E01-style episode number in the name, Plex may not match it')
    try:
        info = probe(path)
    except Exception as e:
        return note('needs_you', f'{rel(path)}: could not read the video ({e})')
    audio = [s for s in info['streams'] if s.get('codec_type') == 'audio']
    langs = [(s.get('tags') or {}).get('language', 'und') or 'und' for s in audio]
    want = TV_LANG.get(show)
    if not want:
        if audio and all(l == 'und' for l in langs):
            note('needs_you', f'{rel(path)}: audio language not set. If this show is a dub, add '
                              f'"{show} = <code>" to /etc/media-tidy.conf')
        return
    new_langs = [want if l == 'und' else l for l in langs]
    defaults = [bool((s.get('disposition') or {}).get('default')) for s in audio]
    new_defaults = defaults
    if len(audio) > 1 and want in new_langs:
        k = new_langs.index(want)
        new_defaults = [i == k for i in range(len(audio))]
    if new_langs == langs and new_defaults == defaults:
        return
    what = ', '.join(([f'audio language {"/".join(langs)} -> {"/".join(new_langs)}'] if new_langs != langs else [])
                     + ([f'default audio -> {want}'] if new_defaults != defaults else []))

    if path.lower().endswith('.mkv'):
        cmd = ['mkvpropedit', path]
        for i in range(len(audio)):
            if new_langs[i] != langs[i]:
                cmd += ['--edit', f'track:a{i+1}', '--set', f'language={new_langs[i]}']
            if new_defaults[i] != defaults[i]:
                cmd += ['--edit', f'track:a{i+1}', '--set', f'flag-default={int(new_defaults[i])}']
        if not DRY:
            r = subprocess.run(cmd, capture_output=True, text=True)
            if r.returncode:
                return note('needs_you', f'{rel(path)}: mkvpropedit failed: {r.stdout.strip()[-200:]}')
        log('mkv-flags', path, 'audio', f'{langs} default={defaults}', f'{new_langs} default={new_defaults}')
        return note('fixed', f'{rel(path)}: {what}')

    # MP4 and others: copy streams into a new file (no re-encode), check it, then swap.
    d, b = os.path.split(path)
    tmp = os.path.join(d, f'.media-tidy-{os.getpid()}-{b}')
    cmd = ['ffmpeg', '-v', 'error', '-nostdin', '-y', '-i', path, '-map', '0', '-c', 'copy', '-map_metadata', '0']
    for i in range(len(audio)):
        cmd += [f'-metadata:s:a:{i}', f'language={new_langs[i]}',
                f'-disposition:a:{i}', 'default' if new_defaults[i] else '0']
    cmd += [tmp]
    if DRY:
        return note('fixed', f'{rel(path)}: {what} (would remux)')
    r = subprocess.run(cmd, capture_output=True, text=True)
    try:
        a, bb = float(info['format']['duration']), float(probe(tmp)['format']['duration'])
        ok = r.returncode == 0 and abs(a - bb) < 2 and len(probe(tmp)['streams']) == len(info['streams'])
    except Exception:
        ok = False
    if not ok:
        if os.path.exists(tmp): os.remove(tmp)
        return note('needs_you', f'{rel(path)}: relabel failed, file left unchanged ({r.stderr.strip()[-150:]})')
    shutil.copymode(path, tmp)
    hold(path, 'tv-originals', 'original kept after audio relabel')
    os.rename(tmp, path)
    log('mp4-remux', path, 'audio', f'{langs} default={defaults}', f'{new_langs} default={new_defaults}')
    note('fixed', f'{rel(path)}: {what} (original in holding/{TODAY}/tv-originals)')


def tidy_movie(path):
    if not re.search(r'\((19|20)\d\d\)', path):
        note('needs_you', f'{rel(path)}: no "(Year)" in the name, e.g. "Title (2005).mp4", Plex may mismatch it')


# ------------------------------------------------------------- permissions ---
def fix_perms(path):
    st = os.stat(path)
    need = 0o040 | (0o010 if os.path.isdir(path) else 0)     # group read (+ search for dirs)
    if st.st_mode & need != need:
        if not DRY: os.chmod(path, st.st_mode | need)
        log('chmod', path, 'mode', oct(st.st_mode & 0o7777), oct((st.st_mode | need) & 0o7777))
        note('fixed', f'{rel(path)}: made readable by Plex')


# ----------------------------------------------------------------- main ---
def main():
    mount = cfg.get('paths', 'require_mount', fallback='/mnt/storage')
    if not os.path.ismount(mount) or not os.path.isdir(MEDIA):
        sys.exit(f'{mount} is not mounted (or {MEDIA} is missing), stopping without changes.')
    os.makedirs(STATE_DIR, exist_ok=True)
    lock = open(os.path.join(STATE_DIR, 'lock'), 'w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit('another media-tidy run is in progress')

    seen = load_seen()
    busy = open_files()
    now = datetime.datetime.now().timestamp()
    everything, new = [], []
    for dp, dns, fns in os.walk(MEDIA):
        pkgs = [d for d in dns if d.lower().endswith('.movpkg')]
        for d in pkgs:                                   # Apple Music downloads: always DRM
            everything.append(os.path.join(dp, d)); dns.remove(d)
        dns[:] = [d for d in dns if not d.startswith('.')]
        everything += [os.path.join(dp, f) for f in fns if not f.startswith('.media-tidy-')]

    if BASELINE:
        for p in everything:
            seen[rel(p)] = sig(p)
        if not DRY: save_seen(seen)
        print(f'baseline: {len(everything)} items marked as seen, nothing changed')
        return

    size_index = {}
    for p in everything:
        if os.path.isfile(p) and os.path.splitext(p)[1].lower() in AUDIO:
            size_index.setdefault(os.path.getsize(p), []).append(p)

    for p in everything:
        if seen.get(rel(p)) == sig(p): continue
        st = os.stat(p)
        if now - st.st_ctime < SETTLE or p in busy:
            note('waiting', f'{rel(p)}: still being copied or changed recently, will retry next run')
            continue
        new.append(p)

    # Pass 1, before any tag is touched (tag edits change the bytes): exact duplicates.
    order = sorted(new, key=lambda x: (COPY_RE.search(os.path.splitext(x)[0]) is not None, x))
    hashes, emptied, pending, held = {}, set(), set(new), set()
    for p in order:
        pending.discard(p)
        if rel(p).split(os.sep)[0] == 'music' and os.path.isfile(p) and os.path.splitext(p)[1].lower() in AUDIO:
            dup = find_duplicate(p, size_index, hashes, pending | held)
            if dup:
                hold(p, 'duplicates', f'identical to {rel(dup)}')
                held.add(p); emptied.add(os.path.dirname(p)); seen.pop(rel(p), None)

    # Pass 2: everything else.
    for p in order:
        if p in held or not os.path.exists(p): continue
        top = rel(p).split(os.sep)[0]
        name, ext = os.path.basename(p), os.path.splitext(p)[1].lower()
        try:
            if name in JUNK_NAMES or name.startswith('._'):
                final = hold(p, 'junk', 'Mac/Windows system file, not media')
            elif p.lower().endswith('.movpkg'):
                final = hold(p, 'drm', 'Apple Music download, copy-protected')
            elif top == 'music' and ext in AUDIO | {'.m4p'}:
                final = tidy_music(p)
            elif top == 'tv' and ext in VIDEO:
                tidy_tv(p); final = p
            elif top == 'movies' and ext in VIDEO:
                tidy_movie(p); final = p
            elif ext in IMAGES or ext in SIDECARS:
                final = p                                # cover art, subtitles: Plex uses them
            else:
                note('needs_you', f'{rel(p)}: not a media file Plex uses (left in place)')
                final = p
        except Exception as e:                           # one bad file never stops the run
            note('needs_you', f'{rel(p)}: skipped after an error: {e}')
            continue
        final = final or p
        if final != p:
            emptied.add(os.path.dirname(p))
            seen.pop(rel(p), None)
        if final.startswith(MEDIA + os.sep) and os.path.exists(final):
            if os.path.isfile(final): fix_perms(final)
            seen[rel(final)] = sig(final) if not DRY else seen.get(rel(final), (0, 0))

    for d in sorted(emptied, key=len, reverse=True):     # remove folders this run emptied
        while d.startswith(MEDIA + os.sep) and os.path.isdir(d) and not os.listdir(d) and not DRY:
            os.rmdir(d); log('rmdir', d); d = os.path.dirname(d)

    if not DRY: save_seen(seen)
    write_report()


def write_report():
    counts = {k: len(v) for k, v in report.items()}
    print(f"{'DRY RUN ' if DRY else ''}fixed {counts['fixed']}, moved to holding {counts['held']}, "
          f"needs you {counts['needs_you']}, still copying {counts['waiting']}")
    if not any(counts[k] for k in ('fixed', 'held', 'needs_you')):
        return                                           # quiet night: no report file
    lines = [f'media-tidy report, {datetime.datetime.now():%Y-%m-%d %H:%M}' + (' (DRY RUN, nothing changed)' if DRY else ''), '']
    sections = [('needs_you', 'NEEDS YOU (left as is; ask Claude or fix by hand)'),
                ('held', f'MOVED TO HOLDING ({HOLD}). Check, then delete the folder'),
                ('fixed', 'FIXED AUTOMATICALLY'),
                ('waiting', 'STILL COPYING (will be checked next run)')]
    for k, title in sections:
        if report[k]:
            lines += [f'== {title}: {len(report[k])}', *[f'  {x}' for x in report[k]], '']
    text = '\n'.join(lines)
    if DRY:
        print(text); return
    os.makedirs(os.path.join(OUT, 'reports'), exist_ok=True)
    stamp = f'{datetime.datetime.now():%Y-%m-%d-%H%M}'
    with open(os.path.join(OUT, 'reports', f'{stamp}.txt'), 'w', encoding='utf-8') as f:
        f.write(text + '\n')
    shutil.copyfile(os.path.join(OUT, 'reports', f'{stamp}.txt'), os.path.join(OUT, 'LATEST-REPORT.txt'))
    if log_rows:
        os.makedirs(os.path.join(OUT, 'logs'), exist_ok=True)
        with open(os.path.join(OUT, 'logs', f'{stamp}.tsv'), 'w', encoding='utf-8', newline='') as f:
            w = csv.writer(f, delimiter='\t')
            w.writerow(['time', 'action', 'path', 'field', 'old', 'new'])
            w.writerows(log_rows)


if __name__ == '__main__':
    main()
