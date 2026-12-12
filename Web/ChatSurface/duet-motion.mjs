// claude.com/product/claude-duet · use-case deck (72542b93eefb54a5.css,
// 5ea65dcd5af08193.js). Never pace the network, accessibility text or history.
export const curve='cubic-bezier(.23,1,.32,1)';
let graphemes,words;

// Leave structured content in the existing Markdown renderer. Keep emoji,
// combining marks and unspaced CJK words intact. Bound work on large pastes.
export function duetRuns(text,sent) {
  if(!Intl.Segmenter||!text||text.length>(sent?120:480)||/[\r\n\t`~*_#<>\[\]$@|\\]|:\/\/|www\.|^\s*(?:[-+>]|\d+[.)])\s| {2}/i.test(text))return null;
  graphemes??=new Intl.Segmenter(undefined,{granularity:'grapheme'});
  words??=new Intl.Segmenter(undefined,{granularity:'word'});
  const pieces=text.match(/\S+|\s+/gu)||[];
  const result=[];
  for(const piece of pieces){
    if(/^\s/u.test(piece)){result.push(piece);continue;}
    const cjk=/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u.test(piece);
    const groups=cjk?[...words.segment(piece)].map(x=>x.segment):[piece];
    for(const group of groups) {
      // Avoid splitting joined scripts or trapping a long word in an inline block.
      if(group.length>32||/[\p{Script=Arabic}\p{Script=Devanagari}]/u.test(group))return null;
      result.push(sent?[...graphemes.segment(group)].map(x=>x.segment):[group]);
    }
  }
  return result;
}

export function unitDelay(index,sent){
  // The demo uses a fixed script. Live chunks instead start immediately,
  // capping the stagger so a complete response never queues seconds of text.
  return Math.min(400,index*(sent?28:40));
}

