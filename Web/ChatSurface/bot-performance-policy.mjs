const nod = {id:'nod', face:'neutral', gesture:'nod', seconds:1.1};
const glance = {id:'look', face:'neutral', mode:'look', seconds:1.45};
const wink = {id:'wink', face:'wink', seconds:1.05};
const bow = {id:'bow', face:'bowing', gesture:'bow', seconds:1.55};
const rise = {id:'stand', face:'neutral', mode:'stand', seconds:1.25};
const smile = {id:'happy', face:'happy', seconds:1.2};
const settle = {id:'sit', face:'content', mode:'sit', seconds:1.5};
const yawn = {id:'sleepy', face:'waking', seconds:1.55};

const quiet = new Set(['beanie','halo','bow','fedora','top']);
const social = new Set(['cat','flower','headphones','party']);

// Distinct interactions select small in-character variations.
// A single reveal uses the coworker's signature. Subsequent entries alternate
// relevant acknowledgement gestures. Idle never selects a performance at random.
export function botEncounterPose(accessory, visit) {
 if (!visit) return null;
 const gestures = quiet.has(accessory) ? [nod, bow, glance] :
  social.has(accessory) ? [glance, wink, smile] : [nod, glance, rise];
 return gestures[(visit - 1) % gestures.length];
}

export function botIdlePose(accessory, visit) {
 const motions = quiet.has(accessory) ? [glance, settle, yawn, rise] :
  social.has(accessory) ? [glance, wink, settle, rise] : [glance, nod, settle, rise];
 return motions[visit % motions.length];
}

const celebrations = new Map([
 ['crown',{face:'proud',gesture:'nod'}],
 ['bow',{face:'bowing',gesture:'bow'}],
 ['top',{face:'smug',gesture:'bow'}],
 ['wizard',{face:'idea',gesture:'nod'}],
 ['halo',{face:'starstruck',gesture:'nod'}],
 ['flower',{face:'happy',mode:'dance',danceStyle:'sway'}],
 ['headphones',{face:'cool',mode:'dance',danceStyle:'roof'}],
 ['party',{face:'excited',mode:'dance',danceStyle:'hop'}],
]);

export function botCompletionPose(accessory) {
 return celebrations.get(accessory) || {face:'happy',gesture:'nod'};
}
