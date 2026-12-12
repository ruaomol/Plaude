import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
import {BotCharacter} from '../bot-character.mjs';

test('call PCM opens the existing mouth without losing the selected coworker',()=>{
 const {document}=parseHTML('<html><body><div id="actor"></div></body></html>');
 globalThis.requestAnimationFrame=()=>1;globalThis.cancelAnimationFrame=()=>{};
 const actor=new BotCharacter(document.getElementById('actor'),{shape:'cat',state:'speaking',level:0});
 const {svg}=actor,started=actor.stateStarted;
 assert.equal(svg.querySelectorAll('use[href*="mouth-open"]').length,0);
 actor.update({level:.8});actor.tick(1200);
 assert.equal(svg.querySelectorAll('use[href*="mouth-open"]:not([display="none"])').length,1);
 assert.equal(actor.stateStarted,started);
 assert.equal(actor.svg,svg);
 actor.update({state:'listening',level:.6});actor.tick(1280);
 assert.match(svg.querySelector('[data-part="hat"] use').getAttribute('href'),/hat-cat/);
 assert.equal(svg.querySelectorAll('use[href*="hat-headphones"]').length,0);
 actor.destroy();
});
