"""Exercise the installed Pi CLI without using accounts, remote providers or a microphone."""
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess
import sys
import tempfile
import threading


class Provider(BaseHTTPRequestHandler):
    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers['content-length'])))
        names = {tool['function']['name'] for tool in request['tools']}
        assert {'apple_music', 'plaude_memory', 'desktop_app', 'ego_browser'} <= names
        assert 'call_music' not in names
        tool = [msg for msg in request['messages'] if msg['role'] == 'tool']
        delta = {'role': 'assistant'}
        terminal = any('cuet-terminal-failure-fixture' in str(msg.get('content')) for msg in request['messages'] if msg['role'] == 'user')
        assert not {'cuet_guide', 'cuet_draw'} & names
        if 'cuet_watch' in names:
            question = str([m for m in request['messages'] if m['role'] == 'user'][-1]['content'])
            if '以后我说' in question and request['messages'][-1]['role'] != 'tool':
                delta['tool_calls'] = [{'index': 0, 'id': 'phrase', 'type': 'function', 'function': {
                    'name': 'cuet_phrase', 'arguments': json.dumps(dict(phrase='早读', request='翻译今天的标题'))}}]
            elif '以后我说' in question:
                assert '已记住' in str(tool[-1]['content'])
                delta['content'] = '已学会'
            elif '翻译今天的标题' in question:
                delta['content'] = '翻译结果'
            else:
                assert '早读' in question and '以后我说' not in str([m for m in request['messages'] if m['role']=='user'])
                delta['content'] = '其他频道'
        elif any("cuet-one-click" in str(m.get("content")) for m in request["messages"] if m["role"] == "user"):
            assert not tool, "terminal click must not request another model turn"
            delta["tool_calls"] = [dict(index=i, id=f"click_{i}", type="function", function=dict(
                name="desktop_action", arguments=json.dumps(dict(kind="click", x=x, y=40))))
                for i, x in enumerate([40, 290, 602])]
        elif terminal:
            assert not tool, 'terminal desktop receipt was incorrectly sent back to the model'
            delta['tool_calls'] = [{'index': 0, 'id': 'call_fail', 'type': 'function', 'function': {
                'name': 'desktop_action', 'arguments': json.dumps(dict(kind='type', text='fixture', replace=True))}}]
        elif any('cuet-desktop-recovery-fixture' in str(msg.get('content')) for msg in request['messages'] if msg['role'] == 'user'):
            if len(tool) >= 3:
                assert 'same text delivered' in str(tool[-1]['content'])
                delta['content'] = '恢复成功'
            else:
                index = len(tool)
                name, args = ('desktop_observe', {}) if index == 1 else (
                    'desktop_action', dict(kind='type', text='fixture', label='Input', replace=True))
                if index == 1:
                    assert 'confirmed not sent' in str(tool[-1]['content'])
                if index == 2:
                    assert 'original window is fresh' in str(tool[-1]['content'])
                delta['tool_calls'] = [{'index': 0, 'id': f'call_retry_{index}', 'type': 'function', 'function': {
                    'name': name, 'arguments': json.dumps(args)}}]
        elif tool:
            assert '燕麦拿铁' in str(tool[-1]['content']) and '已记住' in str(tool[-1]['content'])
            delta['content'] = '记住了'
        else:
            delta['tool_calls'] = [{'index': 0, 'id': 'call_local', 'type': 'function', 'function': {
                'name': 'plaude_memory', 'arguments': json.dumps(dict(action='save', text='燕麦拿铁'))}}]
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        for part, reason in [(delta, None), ({}, 'tool_calls' if 'tool_calls' in delta else 'stop')]:
            event = dict(id='answer', model='assistant-test', object='chat.completion.chunk',
                         choices=[dict(index=0, delta=part, finish_reason=reason)])
            self.wfile.write(('data: ' + json.dumps(event) + '\n\n').encode())
        self.wfile.write(b'data: [DONE]\n\n')


with tempfile.TemporaryDirectory(prefix="plaude-probe-") as tmp, HTTPServer(('127.0.0.1', 0), Provider) as server:
    edition = 'Plaude Community' if (Path(__file__).resolve().parents[2] / 'Resources/PublicEdition.json').is_file() else 'Plaude'
    folder = Path(tmp) / 'Library/Application Support' / edition / 'Runtime/pi-home/agent'
    folder.mkdir(parents=True)
    provider = dict(baseUrl=f'http://127.0.0.1:{server.server_port}/v1', api='openai-completions',
                    apiKey='local-fixture', models=[dict(id='assistant-test', name='Assistant fixture',
                                                         contextWindow=128000, maxTokens=4096, input=['text'])])
    (folder / 'models.json').write_text(json.dumps({'providers': {'fixture': provider}}))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run([sys.argv[1], tmp, sys.argv[2]], check=True, timeout=75,
                   env=dict(HOME=tmp, CFFIXED_USER_HOME=tmp, PATH='/usr/bin:/bin:/usr/sbin:/sbin'))
