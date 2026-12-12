import test from 'node:test';
import assert from 'node:assert/strict';
import {previewURL,previewPosition} from '../link-preview-model.mjs';

test('only web URLs are previewed, without credentials or fragment cache duplicates',()=>{
  assert.equal(previewURL('https://github.com/Pal-AI-Lab/Coopanion#readme'),'https://github.com/Pal-AI-Lab/Coopanion');
  for(const value of ['file:///tmp/a','javascript:alert(1)','mailto:a@example.com','plaude-chat://blob/a','/tmp/a','#heading','https://user:secret@example.com','not a URL'])assert.equal(previewURL(value),null,value);
  assert.equal(previewURL('https://example.com/path?q=a%20b'),'https://example.com/path?q=a%20b');
});

test('preview flips above lower links and stays within narrow and right edges',()=>{
  const size={height:340};
  assert.deepEqual(previewPosition({left:40,top:50,bottom:70},size,{width:900,height:700}),{left:40,top:80,width:420,maxHeight:608,placement:'bottom'});
  const above=previewPosition({left:790,top:620,bottom:640},size,{width:900,height:700});
  assert.equal(above.placement,'top');assert.equal(above.top,270);assert.equal(above.left,468);
  const narrow=previewPosition({left:180,top:90,bottom:110},{height:600},{width:320,height:300});
  assert.equal(narrow.width,296);assert.equal(narrow.left,12);assert.equal(narrow.maxHeight,168);assert.equal(narrow.top,120);
});
