import test from 'node:test';
import assert from 'node:assert/strict';
import {duetRuns,unitDelay} from '../duet-motion.mjs';

test('official short reply is grouped by words without losing spaces or punctuation',()=>{
  const text='The transcript from your 10 am arrived by email.';
  const groups=duetRuns(text,false);
  assert.equal(groups.flat().join(''),text);
  assert.equal(groups.filter(Array.isArray).length,9);
  assert.deepEqual(groups.at(-1),['email.']);
});

test('character arrival keeps emoji, accent and CJK segmentation intact',()=>{
  assert.deepEqual(duetRuns('Hi 👩🏽‍💻 e\u0301',true),[['H','i'],' ',['👩🏽‍💻'],' ',['e\u0301']]);
  const line='文件已经保存好了。';
  const groups=duetRuns(line,false);
  assert.ok(groups.length>1);
  assert.equal(groups.flat().join(''),line);
});

test('rich and oversized replies stay with the standard renderer',()=>{
  for(const text of ['**bold**','[link](path)','| a | b |','hello\nworld','https://example.org','1. list','a'.repeat(501)])assert.equal(duetRuns(text,false),null);
});

test('first chunk starts immediately and long replies never queue seconds of delays',()=>{
  assert.deepEqual([0,1,2,80].map(i=>unitDelay(i,true)),[0,28,56,400]);
  assert.deepEqual([0,1,2,80].map(i=>unitDelay(i,false)),[0,40,80,400]);
});
