import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const source = relative => readFileSync(new URL(relative, import.meta.url),'utf8');
test('Code navigation uses static desktop glyphs; search, expansion and focus stay interactive',()=>{
  const jsx=source('../desktop-sidebar.jsx'), css=source('../desktop-sidebar.css');
  assert.match(jsx, /<Icon .*animated=\{false\}/);
  assert.doesNotMatch(jsx, /<SidebarIcon/);
  assert.match(jsx, /name="Search".*send\('search'\)/);
  assert.match(jsx, /aria-expanded=\{childrenOpen\} aria-controls=\{childrenID\}/);
  assert.match(css, /:focus-within/);
  assert.match(css, /prefers-reduced-motion:reduce/);
  assert.doesNotMatch(css, /rotate\(|scale\(|translateY\(|--sidebar-icon-hover/);
});
test('Activity controls have no illustration; the fixed day grid keeps live hover and tooltip',()=>{
  const swift=source('../../../Sources/Plaude/CodeActivityOverview.swift');
  assert.doesNotMatch(swift, /DotDrawing\(|ObjectCodeMagnifier|CodeChartColumn\(index: week/);
  const tile=swift.slice(swift.indexOf('private struct HeatmapTile'));
  assert.doesNotMatch(tile,/scaleEffect|spring\(|\.task\(/);
  assert.match(tile,/frame\(width: size, height: size\)/);
  assert.match(tile,/onHoverChange\?\(inside\)/);
  assert.match(swift,/\.help\(isActive \? readout/);
});
