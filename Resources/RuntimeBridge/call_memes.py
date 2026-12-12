"""MemeWiki's local knowledge in the native call lane, without an AstrBot runtime.

The pinned original database and lookup/usage formatter live in Vendor/MemeWiki.
Only the call model decides to query this tool; speech is never scanned or
associated with entries by the host. Public fallback has one total deadline.
Neither lookup nor availability checks write relationship/user memories.
"""
import asyncio
from collections import OrderedDict
from functools import lru_cache
import importlib.util
import json
from pathlib import Path
import re
import sqlite3
import threading
import time
import unicodedata
from urllib.parse import quote

TOOL = 'clawd_lookup_meme'
SCHEMA = {
    'name': TOOL,
    'description': ('你的 MemeWiki 梗知识与回复语料库。按用户实际话头按需查询；接通、自动看屏和后台回执不使用此工具。既可理解梗，也可按当前聊天场景找自然的表达、语气和接法；不局限于人设里的几个示例。'
                    '陌生网络称呼、含混说法或疑似错听时，结合整段对话推断含义，先查资料再接话。'
                    'action=lookup 的 queries 接收你组织的1～3种查询，可是自然语言、可能的读法/词条名/相关场景，不必照抄识别原词；候选是否贴合由你判断。'
                    '一次先查所有假设的本地资料，全无结果才限时联网查首项；不要附带通话历史或个人资料。'
                    '资料用于正常接话，只有用户问含义或出处才解释；已有资料可复用，熟悉的梗不必每轮查。'
                    '用户问是否接入、能否使用词库时，action=status 核验真实连接，无需 queries。not_found 仅指这次没查到，不能据此说未接入。'),
    'parameters': {'type': 'object', 'additionalProperties': False,
                   'properties': {'action': {'type': 'string', 'enum': ['lookup', 'status'], 'default': 'lookup'},
                                  'queries': {'type': 'array', 'minItems': 1, 'maxItems': 3,
                                              'items': {'type': 'string', 'minLength': 1, 'maxLength': 160},
                                              'description': 'lookup 必填，由你推断语义后组织的查询/候选理解，按可能性排列；status 不需要。'},
                                  'purpose': {'type': 'string', 'enum': ['banter', 'style', 'explain'], 'default': 'banter',
                                              'description': 'banter 补当前梗的用法；style 按聊天语境找表达语料与公开原句，学语气并自行组织回复；仅用户问含义或出处时用 explain。'}},
                   },
}
VENDOR = Path(__file__).parent / 'Vendor/MemeWiki'
API = 'https://cnmeme.wiki/api/v1/public/memes'
TOOL_ENTRY = 1100
ONLINE_TIMEOUT = 1.5
CACHE_TTL = 6 * 3600
_lock = threading.RLock()
_online_cache = OrderedDict()


@lru_cache(maxsize=1)
def _core():
    spec = importlib.util.spec_from_file_location('_plaude_memewiki_core', VENDOR / 'core.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    core = module.MemeWikiCore(VENDOR / 'memes.db')
    return core


def _query(value):
    if not isinstance(value, str) or not 0 < len(value.strip()) <= 160 or any(ord(c) < 32 for c in value):
        raise ValueError('Pass a concise knowledge query, up to 160 characters')
    return value.strip()


@lru_cache(maxsize=1)
def _usage_evidence():
    # Public source facts, not phrase-to-response rules or a user memory store.
    return json.loads((VENDOR / 'usage-evidence.json').read_text())['entries']


def search_terms(text):
    """General retrieval tokens, only for a query the model chose to submit.

    Character n-grams recall spelling variants and natural-language fragments;
    they never interpret user speech or decide a candidate's semantic relevance.
    """
    parts = re.findall(r'[a-z0-9]+|[\u3400-\u9fff]+', unicodedata.normalize('NFKC', text).casefold())
    terms = set()
    for part in parts:
        if part.isascii():
            if len(part) >= 2: terms.add(part)
        else:
            for size in (2, 3):
                terms.update(part[i:i+size] for i in range(len(part)-size+1))
    return sorted(terms)


@lru_cache(maxsize=1)
def _search_db():
    return sqlite3.connect((VENDOR / 'call-search.db').as_uri() + '?mode=ro&immutable=1', uri=True, check_same_thread=False)


def knowledge_status():
    """Report the actual readable store, separately from a query's relevance."""
    with _lock:
        conn = _core()._db()
        if conn is None:
            return {'name': 'MemeWiki', 'available': False, 'note': 'local_dictionary_unavailable'}
        count = conn.execute('SELECT COUNT(*) FROM memes').fetchone()[0]
        passages = _search_db().execute('SELECT COUNT(*) FROM entries').fetchone()[0]
    return {'name': 'MemeWiki', 'available': count > 0, 'replyMaterials': passages == count and passages > 0}


def _brief(data, limit, purpose='banter'):
    # Retain the upstream usage-first formatter, with a smaller call budget.
    core = _core()
    row = dict(data)
    row.update(usage=core._clip(row.get('usage', ''), 600),
               origin=core._clip(row.get('origin', ''), 220),
               other=core._clip(row.get('other', ''), 180),
               tags=row.get('tags', [])[:4], extra=[])
    if purpose == 'banter' and row['usage']:
        # Background is available on request; ordinary conversation receives
        # the usable social pattern rather than an origin/definition article.
        row.update(origin='', other='', tags=[])
    evidence = _usage_evidence().get(row['slug'], [])
    if evidence:
        quoted = '\n'.join(f"{item['kind']}：{item['text']}\n来源：{item['url']}" for item in evidence[:2])
        row['usage'] = quoted + '\n' + row['usage']
    return core._clip(core._entry_text(row, for_llm=True), limit)


def local_lookup(query):
    with _lock:
        core = _core()
        title = core._local_match(query)
        if not title or (len(title) < 2 and title != query.strip()):
            return None
        conn = core._db()
        if conn is None:
            return None
        row = conn.execute('SELECT title, slug, tags, usage, origin, other, summary FROM memes WHERE title = ?', (title,)).fetchone()
        if not row:
            return None
        data = core._db_row_data(row)
        return data


def _projection(data, source, limit, purpose='banter'):
    result = {'title': data['title'], 'source': source, 'slug': data['slug'], 'purpose': purpose,
              'url': 'https://cnmeme.wiki/词条/' + quote(data['slug'], safe='')}
    if purpose == 'style':
        # These are attributed usage passages and quotes, not invented human
        # conversations, replacement personas or prescribed model replies.
        usage = data.get('usage', '')
        quotes = re.findall(r'[“\"]([^“”\"\n]{1,40})[”\"]', usage)
        quotes += re.findall(r'\[([^\[\]\n]{1,40})\]', usage)
        result.update(context=_core()._clip(data.get('usage', ''), 180),
                      expressions=sorted(dict.fromkeys(quotes), key=len, reverse=True)[:4])
        evidence = _usage_evidence().get(data['slug'], [])
        if evidence:
            result['evidence'] = [{k: row[k] for k in ('kind', 'text', 'url')} for row in evidence[:2]]
    else:
        result['entry'] = _brief(data, limit, purpose)
    return result


def local_candidates(query, purpose='banter'):
    """Recall title/usage candidates; the model decides semantic relevance."""
    with _lock:
        core = _core()
        conn = core._db()
        if conn is None:
            return []
        terms = search_terms(query)
        if not terms:
            return []
        expression = ' OR '.join('"' + term.replace('"', '""') + '"' for term in terms)
        titles = _search_db().execute('SELECT e.title FROM passages JOIN entries e ON e.id=passages.rowid '
                                     'WHERE passages MATCH ? ORDER BY bm25(passages, 8.0, 1.0) LIMIT 3', (expression,)).fetchall()
        rows = [conn.execute('SELECT title, slug, tags, usage, origin, other, summary FROM memes WHERE title=?', (title,)).fetchone()
                for (title,) in titles]
        return [_projection(core._db_row_data(row), 'local', 300, purpose) for row in rows]


async def _get_json(session, url, params=None):
    async with session.stream('GET', url, params=params) as response:
        if response.status_code == 429:
            raise ValueError('wiki_rate_limited')
        if response.status_code == 404:
            return {}
        if response.status_code != 200:
            raise ValueError('wiki_http_' + str(response.status_code))
        raw = bytearray()
        async for chunk in response.aiter_bytes():
            raw.extend(chunk)
            if len(raw) > 256 * 1024:
                raise ValueError('wiki_response_too_large')
        value = json.loads(raw)
        if not isinstance(value, dict):
            raise ValueError('wiki_invalid_response')
        return value


async def _online(query):
    import httpx
    async with asyncio.timeout(ONLINE_TIMEOUT):
        async with httpx.AsyncClient(headers={'User-Agent': 'Plaude-MemeWiki/1.4.7', 'Accept': 'application/json'},
                                     timeout=ONLINE_TIMEOUT, follow_redirects=False, trust_env=True) as session:
            result = await _get_json(session, API, {'q': query, 'limit': 5})
            items = [r for r in result.get('items', [])[:5] if isinstance(r, dict) and isinstance(r.get('title'), str)]
            exact = [r for r in items if r['title'].strip().casefold() == query.casefold()]
            matches = exact or [r for r in items if len(r['title']) >= 2 and r['title'] in query]
            if not matches:
                return None
            item = matches[0]
            slug = item.get('slug')
            if not isinstance(slug, str) or not 0 < len(slug) <= 200:
                raise ValueError('wiki_invalid_slug')
            detail = await _get_json(session, API + '/' + quote(slug, safe=''))
            item = detail.get('item') or item
            if not isinstance(item, dict):
                raise ValueError('wiki_invalid_entry')
            with _lock:
                return _core()._entry_data(item, query)


async def lookup(query, *, purpose='banter'):
    queries = query if isinstance(query, list) else [query]
    if not 1 <= len(queries) <= 3:
        raise ValueError('Pass one to three knowledge queries')
    queries = list(dict.fromkeys(_query(value) for value in queries))
    if purpose not in {'banter', 'style', 'explain'}:
        raise ValueError('invalid_lookup_purpose')
    started = time.perf_counter()
    status = knowledge_status()
    matches = ({data['slug']: data for q in queries if (data := local_lookup(q))}
               if purpose != 'style' else {})
    data = next(iter(matches.values())) if len(matches) == 1 else None
    source = 'local'
    if data is None:
        groups = ([[_projection(row, 'local', 300, purpose)] for row in matches.values()] if matches
                  else [local_candidates(q, purpose) for q in queries])
        # Give each model-proposed interpretation a chance in the small result
        # budget, rather than filling it entirely from the first query.
        candidates = {}
        for position in range(3):
            for group in groups:
                if position < len(group):
                    row = group[position]
                    candidates.setdefault(row['slug'], row)
        if candidates:
            return {'ok': True, 'knowledgeBase': status, 'purpose': purpose, 'found': purpose == 'style',
                    'status': 'materials' if purpose == 'style' else 'candidates',
                    'materials' if purpose == 'style' else 'candidates': list(candidates.values())[:3],
                    'note': '这些是带来源的候选用法和表达；按当前话头选择与改写，不照搬身份或故事，不代表已确定对方在用哪个梗。',
                    'lookupMS': round((time.perf_counter() - started) * 1000, 3)}
        query = queries[0]
        now = time.monotonic()
        with _lock:
            cached = _online_cache.get(query)
            cache_hit = bool(cached and cached[0] > now)
            data = cached[1] if cache_hit else None
        source = 'public_cache'
        if not cache_hit:
            data = await _online(query)
            source = 'wiki'
            with _lock:
                _online_cache[query] = (now + (CACHE_TTL if data else 600), data)
                _online_cache.move_to_end(query)
                while len(_online_cache) > 128:
                    _online_cache.popitem(last=False)
    result = {'ok': True, 'knowledgeBase': status, 'found': data is not None,
              'status': 'match' if data is not None else 'not_found'}
    if data:
        with _lock:
            result.update(_projection(data, source, TOOL_ENTRY, purpose))
    else:
        result['note'] = '这次查询未命中，不代表词库未接入。可自行换词条名或较短线索；没有的原话和出处不要编造。'
    result['lookupMS'] = round((time.perf_counter() - started) * 1000, 3)
    return result


def _current_call(kwargs):
    if __package__:
        from . import bridge
    else:
        import bridge
    sid = bridge.selected_state(**kwargs)
    if not sid:
        raise ValueError('no_active_call')
    with bridge.state(sid) as state:
        if not state or state.get('companionStyle') != 'call' or state.get('callSurface') != 'native' or bridge.narrated_call_event(state):
            raise ValueError('requires_current_user_speech')
        turn = next((row for row in reversed(state.get('turns', [])) if row.get('active')), None)
        if not turn:
            raise ValueError('no_active_turn')
        return sid, turn['ordinal']


async def handle(args, **kwargs):
    owner = None
    try:
        owner = _current_call(kwargs)
        action = args.get('action', 'lookup') if isinstance(args, dict) else None
        if action == 'status':
            status = knowledge_status()
            result = {'ok': status['available'], 'status': 'available' if status['available'] else 'unavailable',
                      'knowledgeBase': status, 'queryPerformed': False}
        elif action == 'lookup':
            queries = args.get('queries')
            if not isinstance(queries, list):
                raise ValueError('Pass one to three knowledge queries')
            result = await lookup(queries, purpose=args.get('purpose', 'banter'))
        else:
            raise ValueError('invalid_meme_action')
        if _current_call(kwargs) != owner:
            raise ValueError('call_turn_changed')
    except Exception as error:
        reason = str(error) if isinstance(error, ValueError) else ''
        if reason not in {'no_active_call', 'requires_current_user_speech', 'no_active_turn', 'call_turn_changed',
                          'invalid_meme_action', 'invalid_lookup_purpose', 'Pass one to three knowledge queries',
                          'Pass a concise knowledge query, up to 160 characters'} and not reason.startswith('wiki_'):
            reason = 'wiki_timeout' if isinstance(error, TimeoutError) else 'lookup_unavailable'
        result = {'ok': False, 'error': type(error).__name__, 'note': reason}
        if owner is not None and (reason.startswith('wiki_') or reason == 'lookup_unavailable'):
            try:
                result['knowledgeBase'] = knowledge_status()
            except Exception:
                result['knowledgeBase'] = {'name': 'MemeWiki', 'available': False}
    return json.dumps(result, ensure_ascii=False)
