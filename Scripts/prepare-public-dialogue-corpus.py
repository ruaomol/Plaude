"""Prepare locally captured Tieba DOM data for review; no network/model calls.

Input is the public-thread JSON emitted by the investigation collector. This
does not train a model, infer human authorship, or install data into call memory.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re


def identity(value):
    return hashlib.sha256(json.dumps(value, ensure_ascii=False, sort_keys=True).encode()).hexdigest()[:20]


def reason(row):
    text = row.get('text', '').strip()
    if row.get('images'):
        return 'image_dependency'
    if not text:
        return 'empty_or_emoji_only'
    if len(text) > 160:
        return 'long_text'
    if re.search(r'https?://|pan\.|www\.|复制.*评论|遇评论就回|签到升级|加[微薇vV]|\b\d{7,}\b', text):
        return 'link_spam_or_identifier'
    if re.search(r'\b(?:speaker){2}|speaker-[0-9a-f]{10}[0-9a-f]+', text):
        return 'corrupt_pseudonym'
    return None


def prepare(source):
    candidates, seen, rejected = [], set(), Counter()
    threads, excluded = [], []
    for path in sorted(source.glob('[0-9]*.json')):
        data = json.loads(path.read_text())
        if not data.get('title') or not data.get('url', '').startswith('https://tieba.baidu.com/p/'):
            raise ValueError('Not a captured public Tieba thread: ' + path.name)
        if data.get('forum') not in {'孙笑川', '抗压背锅'} or path.stem in {'11135500421', '11135772673'}:
            excluded.append(path.stem)
            continue
        comments = data['comments']
        threads.append({
            'thread': path.stem, 'url': data['url'], 'title': data['title'],
            'capturedAt': data['capturedAt'], 'comments': len(comments),
            'replies': sum(len(c.get('replies', [])) for c in comments),
            'humanVerified': False,
        })

        def emit(parent, reply, relation):
            for row in (parent, reply):
                failure = reason(row)
                if failure:
                    rejected[failure] += 1
                    return
            reply_text = re.sub(r'^回复\s+speaker-[0-9a-f]{10}\s*[:：]\s*', '', reply['text'])
            if 'speaker-' in parent['text'] or 'speaker-' in reply_text:
                rejected['unresolved_named_context'] += 1
                return
            signature = identity([parent['text'], reply_text])
            if signature in seen:
                rejected['duplicate_pair'] += 1
                return
            seen.add(signature)
            candidates.append({
                'id': signature, 'source': data['url'], 'thread': path.stem,
                'title': data['title'], 'relation': relation,
                'context': parent['text'], 'response': reply_text,
                'sameSpeaker': parent.get('speaker') == reply.get('speaker'),
                'threadHasImages': bool(data['post'].get('images')),
                'reviewStatus': 'candidate', 'humanVerified': False,
                'parentSourceID': parent.get('id'), 'replySourceID': reply.get('id'),
            })

        for comment in comments:
            # A top-level comment responds to the thread, not the preceding
            # comment. Never turn the popular-order list into a dialogue.
            if not data['post'].get('images'):
                context = data['title'] + ('\n' + data['post']['text'] if data['post']['text'] else '')
                emit({'text': context, 'images': 0}, comment, 'thread_comment')
            for reply in comment.get('replies', []):
                target = reply.get('replyTo')
                if target and (target != comment.get('speaker') or any(
                        other is not reply and other.get('speaker') == target
                        for other in comment.get('replies', []))):
                    rejected['ambiguous_reply_target'] += 1
                    continue
                emit(comment, reply, 'nested_reply')
    phrases = Counter()
    phrase_threads = {}
    unique = set()
    for path in sorted(source.glob('[0-9]*.json')):
        data = json.loads(path.read_text())
        if path.stem not in {t['thread'] for t in threads}:
            continue
        for comment in data['comments']:
            for row in (comment, *comment.get('replies', [])):
                text = re.sub(r'^回复\s+speaker-[0-9a-f]{10}\s*[:：]\s*', '', row['text']).strip()
                key = (path.stem, row.get('speaker'), text)
                if key in unique or reason(row) or not 1 <= len(text) <= 16 or re.fullmatch(r'[\W\d_]+', text) or 'speaker-' in text:
                    continue
                unique.add(key)
                phrases[text] += 1
                phrase_threads.setdefault(text, set()).add(path.stem)
    frequency = [{'text': text, 'occurrences': count, 'threads': len(phrase_threads[text])}
                 for text, count in phrases.most_common(40)]
    return candidates, {'threads': threads, 'excludedThreads': excluded, 'candidatePairs': len(candidates),
                        'shortUtteranceFrequency': frequency,
                        'rejectedPairs': dict(rejected), 'trained': False,
                        'scope': 'partial rendered pages, not full threads or a verified-human dataset'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    candidates, report = prepare(args.source)
    args.output.mkdir(parents=True, exist_ok=True, mode=0o700)
    for name, body in [('candidates.jsonl', ''.join(json.dumps(c, ensure_ascii=False) + '\n' for c in candidates)),
                       ('manifest.json', json.dumps(report, ensure_ascii=False, indent=2) + '\n')]:
        path = args.output / name
        path.write_text(body)
        path.chmod(0o600)
    print(json.dumps({'threads': len(report['threads']), 'comments': sum(t['comments'] for t in report['threads']),
                      'nestedReplies': sum(t['replies'] for t in report['threads']),
                      'candidatePairs': len(candidates), 'rejectedPairs': report['rejectedPairs']}, ensure_ascii=False))


if __name__ == '__main__':
    main()
