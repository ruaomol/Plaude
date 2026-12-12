"""Read-only wire observer, installed only in disposable diagnostic profiles.

Never records message text, credentials, header values or model reasoning.
The native request/result and transport policy are returned unchanged.
"""
import hashlib
import json
from pathlib import Path
import re
import time


def register(ctx):
    from agent.transports.codex import ResponsesApiTransport
    from agent.transports.chat_completions import ChatCompletionsTransport
    from pi_constants import get_pi_home
    original = ResponsesApiTransport.build_kwargs
    if getattr(original, '_claudex_request_audit', False):
        return
    destination = Path(get_pi_home()) / 'request-audit.jsonl'

    def digest(value):
        return hashlib.sha256(str(value or '').encode()).hexdigest() if value else None

    def build(self, model, messages, tools=None, **params):
        wire = original(self, model, messages, tools, **params)
        # Preserve equality relations for isolation checks, without retaining
        # potentially identifying route/header strings or any request body.
        roles = [item.get('role', item.get('type')) for item in wire.get('input', [])]
        row = dict(at=time.time(), sessionID=params.get('session_id'), model=wire.get('model'),
                   cacheScopeSHA256=digest(params.get('cache_scope_id')),
                   grokConversationSHA256=digest(wire.get('extra_headers', {}).get('x-grok-conv-id')),
                   promptCacheSHA256=digest(wire.get('extra_body', {}).get('prompt_cache_key')),
                   store=wire.get('store'), previousResponse='previous_response_id' in wire,
                   serverConversation='conversation' in wire or 'conversation_id' in wire,
                   inputRoles=roles, instructionCharacters=len(wire.get('instructions', '')),
                   tools=len(wire.get('tools', [])),
                   toolNames=[tool.get('name', tool.get('type')) for tool in wire.get('tools', [])],
                   reasoningEffort=wire.get('reasoning', {}).get('effort'),
                   userMessageSHA256=[digest(item.get('content')) for item in wire.get('input', []) if item.get('role') == 'user'])
        with destination.open('a') as output:
            output.write(json.dumps(row, sort_keys=True) + '\n')
        return wire
    build._claudex_request_audit = True
    ResponsesApiTransport.build_kwargs = build

    chat_original = ChatCompletionsTransport.build_kwargs
    if getattr(chat_original, '_claudex_request_audit', False):
        return

    def chat_build(self, model, messages, tools=None, **params):
        wire = chat_original(self, model, messages, tools, **params)
        thinking = (wire.get('extra_body') or {}).get('thinking') or {}
        row = dict(at=time.time(), sessionID=params.get('session_id'),
                   transport='chat_completions', model=wire.get('model'),
                   thinkingType=thinking.get('type'),
                   reasoningEnabled=(params.get('reasoning_config') or {}).get('enabled'),
                   reasoningEffort=(params.get('reasoning_config') or {}).get('effort'),
                   inputRoles=[item.get('role') for item in wire.get('messages', [])],
                   nativeImages=sum(part.get('type') in {'image_url','input_image'}
                                    for item in wire.get('messages', [])
                                    for part in (item.get('content') if isinstance(item.get('content'),list) else [])
                                    if isinstance(part,dict)),
                   instructionCharacters=sum(len(str(item.get('content') or '')) for item in wire.get('messages', []) if item.get('role') == 'system'),
                   tools=len(wire.get('tools') or []),
                   toolNames=[(tool.get('function') or {}).get('name',tool.get('type')) for tool in wire.get('tools') or []])
        with destination.open('a') as output:
            output.write(json.dumps(row, sort_keys=True) + '\n')
        return wire
    chat_build._claudex_request_audit = True
    ChatCompletionsTransport.build_kwargs = chat_build

    def call_outcome(response_text='', **kwargs):
        match=re.search(r'<call-state n="([0-9]{1,10})">(.{1,2048})</call-state>\s*\Z',response_text,re.DOTALL)
        payload={}
        if match:
            try: payload=json.loads(match[2])
            except ValueError: pass
        disposition=payload.get('state') if isinstance(payload,dict) else None
        row=dict(at=time.time(),event='call_outcome',sessionID=kwargs.get('session_id'),
                 turnSHA256=digest(kwargs.get('turn_id')),model=kwargs.get('model'),
                 reportedOrdinal=int(match[1]) if match else None,
                 disposition=disposition if disposition in ('continue','listen','farewell','boundary') else None,
                 inline=bool(match) and not response_text[:match.start()].endswith('\n'))
        with destination.open('a') as output:
            output.write(json.dumps(row,sort_keys=True)+'\n')
        return None
    ctx.register_hook('transform_llm_output',call_outcome)
