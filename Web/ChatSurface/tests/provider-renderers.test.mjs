import test from 'node:test';
import assert from 'node:assert/strict';
import {
  providerCodeBlocks,
  thoughtDurationSeconds,
  classifyStep,
  extractDiffStats,
  parseDiffPreview,
  summarizeProviderSteps
} from '../provider-renderer-shared.mjs';
import {applyTranscriptDocument} from '../transcript-document.mjs';

test('providerCodeBlocks retains thought traces and groups consecutive tools in chronological order', () => {
  const items = [
    { id: 't1', kind: 'thought', text: 'Inspecting workspace architecture', timestamp: 1000, thoughtEndedAt: 4200 },
    { id: 'u1', kind: 'tool', toolName: 'read_file', subject: 'Sources/Plaude/AppStore.swift', pending: false },
    { id: 'u2', kind: 'tool', toolName: 'terminal', command: 'swift build', detail: 'Build complete!', pending: false },
    { id: 'a1', kind: 'assistant', text: 'Done!' },
    { id: 'u3', kind: 'tool', toolName: 'skill_view', skill: true, subject: 'code-review', pending: false }
  ];
  const blocks = providerCodeBlocks(items);
  assert.equal(blocks.length, 4);
  assert.equal(blocks[0].kind, 'thought');
  assert.equal(thoughtDurationSeconds(blocks[0].item), 3);
  assert.equal(blocks[1].kind, 'tools');
  assert.equal(blocks[1].items.length, 2);
  assert.equal(blocks[2].kind, 'item');
  assert.equal(blocks[2].item.kind, 'assistant');
  assert.equal(blocks[3].kind, 'tools');
  assert.equal(blocks[3].items.length, 1);
});

test('classifyStep distinguishes skills, terminal commands, file diffs, subagents and web links', () => {
  const skill = classifyStep({ kind: 'tool', toolName: 'skill_view', skill: true, subject: 'ui-polish' });
  assert.equal(skill.category, 'skill');
  assert.equal(skill.skillName, 'ui-polish');

  const term = classifyStep({ kind: 'tool', toolName: 'terminal', command: 'npm run check', detail: 'PASS' });
  assert.equal(term.category, 'terminal');
  assert.equal(term.command, 'npm run check');

  const diffText = '--- a/App.swift\n+++ b/App.swift\n@@ -1,2 +1,3 @@\n-let old = 1\n+let next = 2\n+let ok = true';
  const edit = classifyStep({ kind: 'tool', toolName: 'patch', toolPath: 'Sources/Plaude/App.swift', detail: diffText });
  assert.equal(edit.category, 'edit');
  assert.equal(edit.fileName, 'App.swift');
  assert.equal(edit.ext, 'SWIFT');
  assert.deepEqual(edit.diffStats, { added: 2, removed: 1 });
  assert.deepEqual(extractDiffStats(diffText), { added: 2, removed: 1 });
  assert.equal(parseDiffPreview(diffText).filter(l => l.kind === 'add').length, 2);

  const agent = classifyStep({ kind: 'tool', toolName: 'delegate_task', subject: 'Inspect build pipeline' });
  assert.equal(agent.category, 'subagent');

  const summary = summarizeProviderSteps([
    { kind: 'tool', toolName: 'terminal', command: 'swift build' },
    { kind: 'tool', toolName: 'patch', toolPath: 'Sources/Plaude/App.swift', detail: diffText },
    { kind: 'tool', toolName: 'skill_view', skill: true, subject: 'ui-polish' }
  ], (key, vals = {}) => key.replace('{count}', String(vals.count ?? '')));
  assert.equal(summary.totalAdded, 2);
  assert.equal(summary.totalRemoved, 1);
  assert.equal(summary.totalCount, 3);
  assert.ok(summary.summary.includes('执行了 1 条命令'));
});

test('ACP tool categories take precedence over guesses from tool names', () => {
  const tool = { kind: 'tool', pending: false };
  assert.equal(classifyStep({...tool, providerToolKind:'read', toolName:'read_command_file'}).category, 'read');
  assert.equal(classifyStep({...tool, providerToolKind:'fetch', toolName:'read_resource'}).category, 'web');
  assert.equal(classifyStep({...tool, providerToolKind:'execute', status:'cancelled'}).status, 'cancelled');
  assert.equal(classifyStep({...tool, providerToolKind:'edit', status:'failed'}).status, 'failed');
  assert.equal(classifyStep({...tool, skill:true, subject:'layout-audit', providerToolKind:'read'}).skillName, 'layout-audit');
});

test('thought duration uses timestamps in milliseconds and ignores missing replay timing', () => {
  assert.equal(thoughtDurationSeconds({timestamp:1700000000000, thoughtEndedAt:1700000000225}), null);
  assert.equal(thoughtDurationSeconds({timestamp:1700000000000, thoughtEndedAt:1700000001000}), 1);
  assert.equal(thoughtDurationSeconds({timestamp:1700000000000}), null);
});

test('applyTranscriptDocument keeps the single Pi provider for every surface', () => {
  const doc = { dataset: {}, style: { setProperty() {} } };
  applyTranscriptDocument({ mode: 'code', codeProvider: 'codex', dark: true }, doc);
  assert.equal(doc.dataset.surface, 'code');
  assert.equal(doc.dataset.provider, 'pi');

  applyTranscriptDocument({ mode: 'code', codeProvider: 'antigravity', dark: false }, doc);
  assert.equal(doc.dataset.provider, 'pi');

  applyTranscriptDocument({ mode: 'chat', codeProvider: 'codex', dark: false }, doc);
  assert.equal(doc.dataset.surface, 'chat');
  assert.equal(doc.dataset.provider, 'pi');
});
