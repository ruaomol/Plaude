import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {prepareBotRailReference} from './build-bot-rail-reference.mjs';
import {prepareGrokBotUI} from './build-grok-bot-ui.mjs';
import {prepareGrokInspector} from './build-grok-inspector.mjs';
import {prepareGrokHoverSource} from './build-grok-hover-source.mjs';
import {prepareGrokChatSource} from './build-grok-chat-source.mjs';
const root = path.resolve(import.meta.dirname, '../../Resources/Reference/BotMode');
export function verifyBotSource() {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, 'UPSTREAM.json'), 'utf8'));
  for (const source of manifest.sources) for (const file of source.files) {
    const actual = crypto.createHash('sha256').update(fs.readFileSync(path.join(root, file.path))).digest('hex');
    if (actual !== file.sha256) throw Error('Bot upstream source changed: ' + file.path);
  }
  return manifest;
}
export function botAliases(base) {
  verifyBotSource();
  return {
    '@bot/rail': prepareBotRailReference(base),
    ...prepareGrokBotUI(base),
    ...prepareGrokInspector(base),
    ...prepareGrokHoverSource(base),
    ...prepareGrokChatSource(base),
    '@bot/roles': path.join(root, 'OpenMausBot/src/components/BotRole.tsx'),
    '@bot/mentions': path.join(root, 'Tobs/packages/core/src/channels/bot-mention-text.ts'),
    '@bot/motion': path.join(root, 'DS-Bot/ds-bot/src/client/motion.js'),
  };
}
