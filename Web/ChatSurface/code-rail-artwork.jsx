import React from 'react';

// The desktop card owns the disclosure arrow, drag area and accessible title.
// Keep its label unadorned; only the original row glyphs respond to interaction.
export function RailTitle({section,children}) {
  return <span data-code-section={section}>{children}</span>;
}

export function animateRailGlyph(glyph,move,entering) {
  const icon=glyph.querySelector('[data-cds="Icon"]');
  if(!icon)return;
  move(icon,entering
    ? {opacity:[.74,1],transform:['translateY(1px)','none']}
    : {transform:['none','translateY(-1px) scale(1.055)','none']},
    entering?180:210,0,{easing:'cubic-bezier(.22,.7,.28,1)'});
}
