// Which painted marks a face shows. The kit's flags and the emotion's own emote often name the same mark, so they meet here.
// Hearts, tears, z's, dust and notes are the kit's own particles and are not painted a second time.
const SWEATS = ['worried', 'flustered', 'scared', 'dragged'];   // the kit's `run` face sweats too; Clawd enjoys running

export function effectMarks(fc, face, E) {
  const marks = new Set(E.emote ? [E.emote] : []);
  if (E.only) return marks;   // the pack's own words borrow a kit face for its eyes, not its marks
  if (fc.bang) marks.add('!');
  if (fc.question) marks.add('?');
  if (fc.anger) marks.add('anger');
  if (fc.orbit) marks.add('stars');
  if (fc.sparkle) marks.add('spark');
  if (fc.sweat) { if (SWEATS.includes(face)) marks.add('sweat'); else marks.delete('sweat'); }
  if (fc.think) marks.add('dots');
  else if (face === 'thinking') marks.delete('dots');   // the page is showing the thought in its own bubble
  return marks;
}
