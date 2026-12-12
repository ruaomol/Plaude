import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {ACCESSORIES, COLORS, canonicalAccessory} from '../bot-appearance-model.mjs';
import {botClawdFiles} from '../build-bot-clawd.mjs';

test('native metadata, Pi tool schema and shipped art accept the same appearances',()=>{
 const swift=fs.readFileSync(new URL('../../../Sources/Plaude/BotAppearance.swift',import.meta.url),'utf8');
 const python=fs.readFileSync(new URL('../../../Resources/RuntimeBridge/pi_bridge.py',import.meta.url),'utf8');
 const native=source=>[...source.matchAll(/id: "([^"]+)"/g)].map(m=>m[1]);
 const allowed=name=>[...python.match(new RegExp(name+' = \\(([^\\n]+)\\)'))[1].matchAll(/'([^']+)'/g)].map(m=>m[1]);
 assert.deepEqual(new Set(native(swift)),new Set(Object.keys(ACCESSORIES)));
 assert.deepEqual(new Set(allowed('AVATAR_SHAPES')),new Set(Object.keys(ACCESSORIES)));
 assert.deepEqual(new Set(allowed('AVATAR_COLORS')),new Set(Object.keys(COLORS)));
 assert.equal(Object.keys(ACCESSORIES).length,14);
 const {packaged}=botClawdFiles();
 assert.equal(packaged.filter(file=>file.startsWith('tex/')).length,256);
 for(const id of Object.keys(ACCESSORIES))assert.ok(packaged.includes('thumbs/'+id+'.png'));
 assert.equal(canonicalAccessory('blob'),'none');assert.equal(canonicalAccessory('triangle'),'wizard');
 assert.equal(canonicalAccessory('circle'),'headphones');assert.equal(canonicalAccessory('constructor'),'none');
});
