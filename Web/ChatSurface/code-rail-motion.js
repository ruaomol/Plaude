import {usePanelArtworkMotion} from './panel-artwork-motion.js';
import {animateRailGlyph} from './code-rail-artwork.jsx';

// Never animate the card, its content, or its drag transform. The shared
// observer tracks mounted, visible icons and ignores text and counter updates.
export function useCodeRailMotion(snapshot) {
  return usePanelArtworkMotion(snapshot,'[data-rail-panel] [data-rail-glyph]',animateRailGlyph);
}
