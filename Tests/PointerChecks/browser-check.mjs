export async function runPointerChecks(task) {
const page=task.page('p1'),fs=await import('node:fs/promises');
const report={checks:[],errors:[]};const assert=(condition,message)=>{if(!condition)throw Error(message);};
try {
await page.waitForFunction(()=>window.qaPortalReady&&document.getElementById('chat').contentDocument.querySelector('[aria-label="复制回复"]'),undefined,{timeout:10000});
await page.hover('loc=css:button[aria-label="复制回复"]',{label:'移动至相邻操作'});
await page.hover('loc=css:button[aria-label="更多操作"]',{label:'验证原版按钮提示'});
await page.waitForFunction(()=>document.getElementById('chat').contentDocument.querySelector('[role=tooltip]')?.textContent==='更多操作',undefined,{timeout:5000});
report.tooltip=await page.evaluate(()=>{const d=document.getElementById('chat').contentDocument,n=d.querySelector('[aria-label="更多操作"]');return {renderer:n.dataset.cds,text:d.querySelector('[role=tooltip]').textContent,cursor:d.defaultView.getComputedStyle(n).cursor,paint:n.querySelector('[data-cds-part=paint]')!==null};});
assert(report.tooltip.renderer==='Button'&&report.tooltip.paint&&report.tooltip.cursor==='default','Shared CDS Button/cursor not used');
assert(report.tooltip.text==='更多操作','Original tooltip missing');report.checks.push('original tooltip and desktop cursor');
await page.screenshot({path:'Artifacts/rea/pointer-original-tooltip.png'});
const point=await page.evaluate(()=>{const f=document.getElementById('chat'),d=f.contentDocument,n=d.querySelector('[aria-label="复制回复"]'),r=n.getBoundingClientRect(),fr=f.getBoundingClientRect();window.qaBefore={button:[r.x,r.y,r.width,r.height],paintWidth:n.querySelector('[data-cds-part=paint]').getBoundingClientRect().width,labelWidth:n.children[1].getBoundingClientRect().width};window.qaCopyCount=d.defaultView.qaActions.filter(x=>x.action==='copyResponse').length;return {x:fr.x+r.x+r.width/2,y:fr.y+r.y+r.height/2};});
await page.mouse.move(point.x,point.y,{label:'按下按钮检查压感'});await page.mouse.down();
await page.waitForFunction(()=>{const d=document.getElementById('chat').contentDocument,n=d.querySelector('[aria-label="复制回复"]');return n.querySelector('[data-cds-part=paint]').getBoundingClientRect().width<window.qaBefore.paintWidth-.1;},undefined,{timeout:3000});
report.press=await page.evaluate(()=>{const d=document.getElementById('chat').contentDocument,n=d.querySelector('[aria-label="复制回复"]'),r=n.getBoundingClientRect();return {before:qaBefore,after:{button:[r.x,r.y,r.width,r.height],paintWidth:n.querySelector('[data-cds-part=paint]').getBoundingClientRect().width,labelWidth:n.children[1].getBoundingClientRect().width}};});
assert(JSON.stringify(report.press.before.button)===JSON.stringify(report.press.after.button),'Button hit target moved during press');assert(report.press.before.labelWidth===report.press.after.labelWidth,'Button label scaled during press');
await page.mouse.move(point.x+150,point.y+70,{label:'拖出按钮取消点击'});await page.mouse.up();
assert(await page.evaluate(()=>document.getElementById('chat').contentWindow.qaActions.filter(x=>x.action==='copyResponse').length===qaCopyCount),'Dragging out still activated a click');report.checks.push('paint-only press and drag-out cancellation');
await page.click('loc=css:button[aria-label="复制回复"]',{label:'验证单次复制反馈'});await page.waitForSelector('loc=css:button[aria-label="已复制"]');
assert(await page.evaluate(()=>document.getElementById('chat').contentWindow.qaActions.filter(x=>x.action==='copyResponse').length===qaCopyCount+1),'Copy dispatched more than once');report.checks.push('single click and copied feedback');
await page.hover('loc=css:nav button:has-text("Artifacts")',{label:'验证原版图标变形'});
await page.waitForFunction(()=>{const d=document.getElementById('sidebar').contentDocument,n=[...d.querySelectorAll('nav button')].find(n=>n.textContent.includes('Artifacts')).querySelector('[data-cds-anim]');return parseFloat(d.defaultView.getComputedStyle(n).getPropertyValue('--cds-anim'))>90;},undefined,{timeout:3000});
report.glyph=await page.evaluate(()=>{const d=document.getElementById('sidebar').contentDocument,n=[...d.querySelectorAll('nav button')].find(n=>n.textContent.includes('Artifacts')).querySelector('[data-cds-anim]'),s=d.defaultView.getComputedStyle(n);return {axis:s.getPropertyValue('--cds-anim'),fontVariation:s.fontVariationSettings,weight:s.fontWeight};});report.checks.push('original animated font outline');
await page.hover('loc=css:button[aria-label="悬停显示操作"]',{label:'验证行内操作显隐'});
await page.waitForFunction(()=>{const d=document.getElementById('sidebar').contentDocument;return Number(d.defaultView.getComputedStyle(d.querySelector('.sidebar-header-actions')).opacity)>.99;},undefined,{timeout:3000});
report.sidebar=await page.evaluate(()=>{const d=document.getElementById('sidebar').contentDocument,root=d.querySelector('.sidebar-content');return {material:d.defaultView.getComputedStyle(root).backgroundColor,selected:d.defaultView.getComputedStyle(d.querySelector('[data-row][data-selected]')).backgroundColor,hover:d.defaultView.getComputedStyle(root).getPropertyValue('--df-hover'),headerActions:d.defaultView.getComputedStyle(d.querySelector('.sidebar-header-actions')).opacity};});
assert(/^rgba\(0, 0, 0, 0\.11\d*\)$/.test(report.sidebar.selected),'Wrong sidebar selected overlay');assert(report.sidebar.material==='rgb(236, 236, 236)','Wrong standalone sidebar fallback');report.checks.push('sidebar colour roles and hover actions');
await page.click('loc=css:button[aria-label="账户菜单"]',{label:'打开预热菜单'});await page.waitForSelector('loc=css:[role=menu]');
await page.evaluate(()=>{window.qaPortalWindow=document.getElementById('popup').contentWindow;window.qaPortalBoot=qaPortalWindow.performance.timeOrigin;window.qaCloseStart=performance.now();});
report.menu=await page.evaluate(()=>{const d=document.getElementById('popup').contentDocument;return {role:!!d.querySelector('[role=menu]'),items:[...d.querySelectorAll('[role=menuitem]')].map(x=>x.textContent),focus:d.activeElement?.getAttribute('role')};});
await page.keyboard.press('Escape');await page.waitForFunction(()=>window.qaPopup===null,undefined,{timeout:5000});
report.menu.closeDelay=await page.evaluate(()=>qaMessages.findLast(x=>x.message?.action==='close').at-qaCloseStart);
report.menu.restoredFocus=await page.evaluate(()=>document.getElementById('sidebar').contentDocument.activeElement?.getAttribute('aria-label'));
assert(report.menu.restoredFocus==='账户菜单','Popup did not restore trigger focus');
await page.click('loc=css:button[aria-label="账户菜单"]',{label:'验证菜单复用'});await page.waitForSelector('loc=css:[role=menu]');
assert(await page.evaluate(()=>document.getElementById('popup').contentWindow===qaPortalWindow&&qaPortalWindow.performance.timeOrigin===qaPortalBoot),'Popup reloaded its renderer');
await page.waitForSelector('loc=css:[role=menuitem]:has-text("关于 Pi")');
report.menu.aboutPi=true;await page.keyboard.press('Escape');await page.waitForFunction(()=>window.qaPopup===null,undefined,{timeout:5000});report.checks.push('warm portal, original exit, Pi link and restored focus');
await page.focus('loc=css:.response-actions .icon-action:first-child');await page.keyboard.press('Tab');
report.keyboard=await page.evaluate(()=>{const d=document.getElementById('chat').contentDocument,n=d.activeElement;return {label:n.getAttribute('aria-label'),focusVisible:n.matches(':focus-visible'),outline:d.defaultView.getComputedStyle(n).outlineStyle,shadow:d.defaultView.getComputedStyle(n).boxShadow};});report.checks.push('keyboard focus');
console.log(report);console.log(await page.snapshot());
} catch(error){report.errors.push(String(error));console.log(report);throw error;} finally {await fs.writeFile('Artifacts/rea/pointer-browser-validation.json',JSON.stringify(report,null,2));await page.mouse.up();}

}
