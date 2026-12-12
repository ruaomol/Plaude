import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {isPublicEdition} from './public-edition.mjs';
const publicEdition=isPublicEdition(path.resolve(import.meta.dirname,'../../Resources'));
// Skip fixture suites that require excluded source packs. All shared and
// public artifact UI tests still run in both editions.
const fullOnly=new Set(['creative-library.test.mjs','prompt-library.test.mjs','prompt-model.test.mjs']);
const tests=fs.readdirSync(new URL('./tests/',import.meta.url)).filter(file=>file.endsWith('.test.mjs')&&(!publicEdition||!fullOnly.has(file))).sort();
const result=spawnSync(process.execPath,['--test',...tests.map(file=>'tests/'+file)],{cwd:import.meta.dirname,stdio:'inherit'});
if(result.error)throw result.error;
process.exit(result.status??1);
