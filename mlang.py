"""Languages of a video: codes, and the per-language files that belong to one video.

A video can come in several languages in two ways (both may be mixed):

- one file with several audio tracks, each tagged with its language (mpv reads the tag);
- one file per language next to each other, e.g. as Dubaai renders them:

      Waaier.mp4        the original (any language; the one that is played)
      Waaier.en.mp4     the same video dubbed in English (only its audio is used)
      Waaier.de.m4a     German audio only (any audio file works too)
      Waaier.en.srt     subtitles, as before

  When there is no plain ``Waaier.mp4``, one of the language files stands in as the
  video (the first in the preference list).

Language codes in the player are ISO 639-1 (``nl``, ``en``), optionally with a region or
script (``pt-br``, ``isv-cyrl``). Files and tracks may use ISO 639-2 (``nld``/``dut``,
``deu``/``ger``); :func:`lang_key` folds both onto one key for matching.
"""
from __future__ import annotations

import re
from pathlib import Path
from typing import Iterable, Optional

VIDEO_EXTS = (".mp4", ".mkv", ".avi", ".mov", ".webm")
AUDIO_EXTS = (".m4a", ".aac", ".mp3", ".opus", ".ogg", ".oga", ".wav", ".flac", ".mka")

# ISO 639-2 (bibliographic and terminology forms) -> ISO 639-1, for the languages we meet.
_ISO2_TO_1 = {
    "nld": "nl", "dut": "nl", "eng": "en", "deu": "de", "ger": "de", "fra": "fr", "fre": "fr",
    "spa": "es", "ita": "it", "por": "pt", "zho": "zh", "chi": "zh", "jpn": "ja", "kor": "ko",
    "ara": "ar", "heb": "he", "ell": "el", "gre": "el", "rus": "ru", "ukr": "uk", "pol": "pl",
    "tur": "tr", "san": "sa", "hin": "hi", "fas": "fa", "per": "fa", "dan": "da", "swe": "sv",
    "nor": "no", "nob": "nb", "fin": "fi", "ces": "cs", "cze": "cs", "slk": "sk", "slo": "sk",
    "hun": "hu", "ron": "ro", "rum": "ro", "bul": "bg", "hrv": "hr", "srp": "sr", "slv": "sl",
    "hbs": "sh", "lit": "lt", "lav": "lv", "est": "et", "ind": "id", "msa": "ms", "may": "ms",
    "vie": "vi", "tha": "th", "fry": "fy", "lim": "li", "pap": "pap", "som": "so", "tir": "ti",
    "amh": "am", "eus": "eu", "baq": "eu", "cat": "ca", "glg": "gl", "gle": "ga", "cym": "cy",
    "wel": "cy", "isl": "is", "ice": "is", "lat": "la", "epo": "eo",
}
# Tags that say "no language" rather than one.
_NO_LANG = {"", "und", "mul", "zxx", "mis", "unknown", "none"}

NAMES = {
    "nl": "Nederlands", "en": "English", "de": "Deutsch", "fr": "Français", "es": "Español",
    "it": "Italiano", "pt": "Português", "zh": "中文", "ja": "日本語", "ko": "한국어",
    "ar": "العربية", "he": "עברית", "el": "Ελληνικά", "ru": "Русский", "uk": "Українська",
    "pl": "Polski", "tr": "Türkçe", "sa": "संस्कृतम्", "sh": "Srpskohrvatski",
}

# "<lang>-x-clear": the original language, re-voiced clearly (Dubaai's "revoiced" track)
CLEAR = {"nl": "extra duidelijk", "en": "extra clear", "de": "besonders deutlich"}


def norm_lang(code: object) -> str:
    """Lowercase, '-' as separator, 3-letter primary codes folded to 2 letters: 'pt_BR' -> 'pt-br',
    'deu' -> 'de'. '' for no language ('und')."""
    s = str(code or "").strip().lower().replace("_", "-")
    if s in _NO_LANG:
        return ""
    head, _, rest = s.partition("-")
    head = _ISO2_TO_1.get(head, head)
    return f"{head}-{rest}" if rest else head


def lang_key(code: object) -> str:
    """The primary language only ('nl-be' -> 'nl'): what two codes must share to match."""
    return norm_lang(code).partition("-")[0]


def same_lang(a: object, b: object) -> bool:
    ka, kb = lang_key(a), lang_key(b)
    return bool(ka) and ka == kb


def label(code: object) -> str:
    c = norm_lang(code)
    if not c or c == "off":
        return "OFF"
    if c.endswith("-x-clear"):
        return f"{label(c[:-8])} ({CLEAR.get(lang_key(c), 'clear')})"
    return NAMES.get(c) or NAMES.get(lang_key(c)) or c.upper()


def lang_suffix(stem: str) -> tuple[str, Optional[str]]:
    """'movie.en' -> ('movie', 'en'); 'movie' -> ('movie', None). The last dot-part counts as a
    language when it looks like one: 2-3 letters, optionally '-'/'_' and short alnum parts."""
    if "." not in stem:
        return stem, None
    base, tok = stem.rsplit(".", 1)
    tok = tok.strip().lower().replace("_", "-")
    parts = tok.split("-")
    first = parts[0]
    if (not base or not (2 <= len(first) <= 3) or not first.isalpha()
            or any(not p.isalnum() for p in parts) or len(tok) > 16):
        return stem, None
    return base, tok


# a marker in a multilingual export's name, e.g. "<name>.dub20.mkv" (20 dubbed languages)
_DUB_RE = re.compile(r"\.dub\d*$", re.I)


def _slot_rank(p: Path) -> tuple[int, int, int, str]:
    """Which of two files with the same name wins (lower first): a video over audio, then one with a
    .languages.json (a multilingual export, e.g. Dubaai's MKV next to the old MP4), then .mkv."""
    video = p.suffix.lower() in VIDEO_EXTS
    indexed = p.with_name(p.stem + ".languages.json").exists()
    m = re.search(r"\.dub(\d+)$", p.stem, re.I)       # more dubbed languages first (.dub20 over .dub7)
    return (0 if video else 1, 0 if indexed else (1 if p.suffix.lower() == ".mkv" else 2),
            -(int(m.group(1)) if m else 0), p.name)


def group_videos(files: Iterable[Path], prefer: Iterable[str] = ()) -> tuple[list[Path], dict[Path, dict[str, Path]]]:
    """Split a folder's media files into the videos to play and, per video, its other-language files.

    Returns (videos, variants) where variants[video] = {lang: file} (the video itself is in there
    when it is a language file standing in for a missing original). A video file with a language
    suffix is a variant of the video with the same base name; audio files only count as variants
    (never played alone)."""
    prefer = [lang_key(x) for x in prefer]
    groups: dict[tuple[Path, str], dict[Optional[str], Path]] = {}
    for p in files:
        ext = p.suffix.lower()
        if ext not in VIDEO_EXTS and ext not in AUDIO_EXTS:
            continue
        base, lang = lang_suffix(p.stem)
        base = _DUB_RE.sub("", base)                    # "X.dub20.mkv" is a version of "X.mp4"
        g = groups.setdefault((p.parent, base), {})
        key = norm_lang(lang) if lang else None
        if key in g and _slot_rank(g[key]) <= _slot_rank(p):
            continue                                   # two files for one slot: keep the better one
        g[key] = p
    videos: list[Path] = []
    variants: dict[Path, dict[str, Path]] = {}
    for (_parent, _base), g in groups.items():
        main = g.get(None)
        if main is not None and main.suffix.lower() not in VIDEO_EXTS:
            main = None                                 # 'movie.m4a' alone is no video
        if main is None:
            cands = [(lang, p) for lang, p in g.items() if lang and p.suffix.lower() in VIDEO_EXTS]
            if not cands:
                continue
            def rank(item: tuple[str, Path]) -> tuple[int, str]:
                k = lang_key(item[0])
                return (prefer.index(k) if k in prefer else len(prefer), item[0])
            main = sorted(cands, key=rank)[0][1]
        videos.append(main)
        # a language file standing in as the video is listed too: its own audio is that language
        variants[main] = {lang: p for lang, p in g.items() if lang}
    videos.sort()
    return videos, variants


_INDEX_CACHE: dict[Path, tuple[float, dict[str, tuple[Optional[int], Optional[int]]]]] = {}


def track_index(video: Optional[Path]) -> dict[str, tuple[Optional[int], Optional[int]]]:
    """Exact languages of a file from its "<name>.languages.json" (written by Dubaai's kiosk export):
    {lang: (audio track id, subtitle track id)}, ids as mpv numbers them (1-based per type). The
    tracks are listed in file order; this tells regional ones apart (nl-be "Vlaams" and nl are
    both "nld" in the file). {} when there is no such file."""
    if video is None:
        return {}
    f = video.with_name(video.stem + ".languages.json")
    try:
        mtime = f.stat().st_mtime
    except OSError:
        return {}
    hit = _INDEX_CACHE.get(f)
    if hit and hit[0] == mtime:
        return hit[1]
    out: dict[str, tuple[Optional[int], Optional[int]]] = {}
    try:
        import json
        data = json.loads(f.read_text(encoding="utf-8"))
        entries = data.get("tracks") if isinstance(data, dict) else data
        if not isinstance(entries, list):
            entries = next((v for v in data.values() if isinstance(v, list)), []) if isinstance(data, dict) else []
        aid = sid = 0
        for e in entries:
            if not isinstance(e, dict):
                continue
            a = s = None
            if e.get("track") == "audio":
                aid += 1
                a = aid
            if e.get("subtitles"):
                sid += 1
                s = sid
            lang = norm_lang(e.get("lang"))
            variant = str(e.get("variant") or "").strip().lower()
            if lang and e.get("revoiced"):          # the original language re-voiced, clearer:
                lang = f"{lang}-x-clear"            # chosen as "nl-x-clear" (falls back to nl)
            elif lang and variant and variant != "in" and variant.isalnum():
                # a story variant (Dubaai: the same film with one passage for visitors from
                # "buiten"/"binnen" de linie): the last audio tracks, no subtitles of their own
                # (the plain language's are used). Never a language of its own: only picked
                # through story_variant (App._exact_tracks).
                lang = f"{lang}-x-{variant}"
            if lang and lang not in out:
                out[lang] = (a, s)
        for k, (a, s) in list(out.items()):         # a variant shows the plain language's subtitles
            base, _, var = k.partition("-x-")
            if var and var != "clear" and s is None and base in out:
                out[k] = (a, out[base][1])
    except Exception:
        out = {}
    _INDEX_CACHE[f] = (mtime, out)
    return out
