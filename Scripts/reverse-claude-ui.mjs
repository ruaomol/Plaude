// Inert AST extraction only: never load or execute application code.
// Usage: node Scripts/reverse-claude-ui.mjs /absolute/path/to/@babel/parser/lib/index.js
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const parser = require(process.argv[2]);
const root = path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const out = path.resolve('Artifacts/rea/focused-sources');
fs.mkdirSync(out, { recursive: true });
const selections = [
  ['cc1aae219-Bd1YvDXP.js', 'timeline', ['FH', 'IH', 'LU', 'GH', 'JH', 'YH', 'jU', 'zU', 'UU', 'mW', 'hW', 'EW', 'DW', 'OW', 'kW', 'AW', 'TW', 'jW', 'MW']],
  ['c05b96c7f-DdfnpDBP.js', 'questions', ['Qc', 'Jc', 'qc', 'Yc']],
  ['shared-16-c-X23N9F.js', 'conversation-menu', ['Fd']],
  ['c495924da-BEb2r6AA.js', 'sheet-card-original', null],
  ['c80ec48f8-f8U3aVhb.js', 'timeline-screenshots-original', null],
];
const ledger = [];
for (const [file, feature, names] of selections) {
  const source = fs.readFileSync(path.join(root, file), 'utf8');
  const ast = parser.parse(source, { sourceType: 'module' });
  const spans = names === null ? [{ name: 'entire-original-module', start: 0, end: source.length, code: source }] : [];
  for (const statement of ast.program.body) {
    if (statement.type === 'FunctionDeclaration' && names?.includes(statement.id?.name)) {
      spans.push({ name: statement.id.name, start: statement.start, end: statement.end, code: source.slice(statement.start, statement.end) });
    } else if (statement.type === 'VariableDeclaration') {
      for (const d of statement.declarations) if (d.id.type === 'Identifier' && names?.includes(d.id.name)) {
        spans.push({ name: d.id.name, start: d.start, end: d.end, code: statement.kind + ' ' + source.slice(d.start, d.end) + ';' });
      }
    }
  }
  const missing = (names ?? []).filter(name => !spans.some(s => s.name === name));
  if (missing.length) throw Error(`${file}: missing exact declarations ${missing.join(', ')}`);
  const destination = feature + '.mjs';
  fs.writeFileSync(path.join(out, destination), spans.map(s => s.code).join('\n\n') + '\n');
  ledger.push({ original: path.join(root, file), sha256: crypto.createHash('sha256').update(source).digest('hex'), destination,
    spans: spans.map(({ code, ...s }) => s), limitation: 'Verbatim declarations with source ranges; imported and unselected bindings remain unresolved. This is a static slice, not an executable reconstruction.' });
}
for (const file of ['c6a73f447-LaXKuzWp.css', 'cc1aae219-DtZTxCKj.css']) {
  const bytes = fs.readFileSync(path.join(root, file)); fs.writeFileSync(path.join(out, file), bytes);
  ledger.push({ original: path.join(root, file), sha256: crypto.createHash('sha256').update(bytes).digest('hex'), destination: file, spans: [{ name: 'entire-original-stylesheet', start: 0, end: bytes.length }] });
}
fs.writeFileSync(path.join(out, 'source-ranges.json'), JSON.stringify(ledger, null, 2));
console.log(JSON.stringify(ledger.map(x => ({ feature: x.destination, declarations: x.spans.length, originalSHA256: x.sha256 }))));
