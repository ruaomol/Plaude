// Host-injected local artwork animation. No page scripts, network or native
// bridge. Only the allowlisted face name and bundled SVG markup reach this file.
({name, face, reduced, elapsed = 0}) => {
  const svg = document.querySelector('svg'), eyes = svg?.querySelector('#eyes-js');
  if (!eyes) return;
  const old = window.clawdFace;
  if (old?.name === name) return;
  old?.timers.forEach(clearTimeout);
  old?.animations.forEach(a => a.cancel());
  const state = window.clawdFace = {name, timers: [], animations: []};
  if (!window.clawdOriginalEyes) window.clawdOriginalEyes = eyes.innerHTML;
  let pose = svg.querySelector('#call-emotion-pose');
  if (!pose) {
    pose = document.createElementNS('http://www.w3.org/2000/svg', 'g');
    pose.id = 'call-emotion-pose';
    for (const node of [svg.querySelector('#body-js'), svg.querySelector('.call-hand')]) if (node) pose.append(node);
    svg.append(pose);
  }
  const choices = {
    neutral:   {x:0, y:0, tilt:0, lift:0, hold:0},
    happy:     {x:.2, y:-.15, tilt:-1.2, lift:-.4, hold:1700},
    amused:    {x:0, y:.05, tilt:-.8, lift:-.45, hold:1900},
    shy:       {x:-.45, y:.25, tilt:-1.6, lift:.4, hold:2200},
    sad:       {x:-.2, y:.35, tilt:-.8, lift:.25, hold:2500},
    annoyed:   {x:.45, y:.1, tilt:.6, lift:0, hold:1900},
    angry:     {x:.1, y:.1, tilt:0, lift:.1, hold:2300},
    surprised: {x:0, y:-.25, tilt:0, lift:-.65, hold:1200},
    curious:   {x:.4, y:-.1, tilt:2, lift:-.1, hold:2400},
    tired:     {x:.15, y:.4, tilt:-.6, lift:.35, hold:3000},
  };
  const feeling = choices[name] || choices.neutral;
  const later = (fn, ms) => state.timers.push(setTimeout(() => { if (window.clawdFace === state) fn(); }, ms));
  const animate = (node, frames, timing) => {
    const animation = node.animate(frames, timing); state.animations.push(animation); return animation;
  };
  const blinkTo = (fn, slow = false) => {
    if (reduced) { fn(); return; }
    // Change the silhouette while the eyelids are closed: no double-eye fade,
    // no full-character reload and no restart of breathing or phone motion.
    const length = slow ? 300 : 190;
    eyes.style.transformOrigin = '7.5px 9px';
    animate(eyes, [{transform:'scaleY(1)'}, {transform:'scaleY(.08)',offset:.42}, {transform:'scaleY(.08)',offset:.55}, {transform:'scaleY(1)'}],
      {duration:length,easing:'ease-in-out'});
    later(fn, length*.47);
  };
  const install = () => {
    eyes.innerHTML = face || window.clawdOriginalEyes;
    const gaze = document.createElementNS('http://www.w3.org/2000/svg','g');
    gaze.id = 'call-eye-gaze';
    while (eyes.firstChild) gaze.append(eyes.firstChild);
    eyes.append(gaze);
    gaze.style.transition = reduced ? 'none' : 'transform 260ms ease-out';
    // A gaze arrives a little before the body settles, instead of posing both
    // at once. Keep eye drift below half a source pixel.
    later(() => { gaze.style.transform = `translate(${feeling.x}px,${feeling.y}px)`; }, reduced ? 0:35);
    const mouth=svg.querySelector('.call-mouth');
    if (mouth) mouth.style.display = ['neutral','happy','amused','curious'].includes(name) ? '' : 'none';
    const relax = () => {
      const peak=eyes.querySelector('.face-peak'),rest=eyes.querySelector('.face-rest');
      if (peak && rest) { peak.style.display='none';rest.style.display=''; }
      gaze.style.transform=`translate(${feeling.x*.45}px,${feeling.y*.5}px)`;
    };
    if (elapsed >= feeling.hold && face) relax();
    if (reduced) return;
    pose.style.transformOrigin = '7.5px 13px';
    const lifted = `translateY(${feeling.lift}px) rotate(${feeling.tilt}deg)`;
    const frames = name === 'amused'
      ? [{transform:'none'},{transform:lifted,offset:.22},{transform:'translateY(.1px)',offset:.4},{transform:lifted,offset:.58},{transform:'none'}]
      : [{transform:'none'},{transform:lifted,offset:.32},{transform:`translateY(${feeling.lift*.3}px) rotate(${feeling.tilt*.35}deg)`,offset:.72},{transform:'none'}];
    if (elapsed<350) animate(pose,frames,{duration:name === 'tired' ? 1800:1100,easing:'cubic-bezier(.22,.65,.3,1)'});
    if (face && elapsed<feeling.hold) later(() => blinkTo(relax,name === 'tired'),feeling.hold-elapsed);
  };
  if (!old || reduced) install(); else blinkTo(install,name === 'tired');
}
