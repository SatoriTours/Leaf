// Node 22+, Chromium, no npm packages, servers, debug ports or sandbox override.
// Arguments: public index.html, instrumented page, screenshot output filename.
// Or: --project built-index.html expected-message.txt screenshot.png.
// --edit and --booleans take a public page, matching fixture HTML and PNG.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {mkdtempSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';

const recordsMode = process.argv[2] === "--records"; // page, scenario JSON, test-owned profile
const projectMode = process.argv[2] === '--project';
const editMode = process.argv[2] === '--edit';
const booleanMode = process.argv[2] === '--booleans';
const progressSepMode = process.argv[2] === '--progress-separator';
const layoutMode = ['--layout-reference', '--layout-controls', '--layout-transaction'].includes(process.argv[2]);
const scrollMode = process.argv[2] === '--scroll';
const [page, test, output] = process.argv.slice(recordsMode || projectMode || editMode || booleanMode || progressSepMode || layoutMode || scrollMode ? 3 : 2);
assert(page && test && output);
const png = recordsMode ? undefined : output;
const profile = recordsMode ? output : mkdtempSync(join(tmpdir(), 'leaf-dom-test-'));
const chrome = spawn('chromium', ['--headless', '--disable-gpu', '--no-first-run',
  '--disable-extensions', '--disable-background-networking', '--remote-debugging-pipe',
  '--user-data-dir='+profile, 'about:blank'], {stdio:['ignore','ignore','ignore','pipe','pipe']});
const exit = new Promise(resolve => chrome.once('exit', resolve));
const deadline = setTimeout(() => chrome.kill(), 45000);
const pending = new Map(), exceptions = [];
let sid, id = 0, buf = Buffer.alloc(0);
function cdp(method, params={}, sessionId=sid) {
  return new Promise((resolve,reject) => {
    const n = ++id;
    pending.set(n,[resolve,reject]);
    chrome.stdio[3].write(JSON.stringify({id:n, sessionId, method, params})+'\0');
  });
}
chrome.stdio[4].on('close', () => {
  for (const [,reject] of pending.values()) reject(Error('Chromium pipe closed'));
  pending.clear();
});
chrome.stdio[4].on('data', data => {
  buf = Buffer.concat([buf,data]);
  for (let i; (i = buf.indexOf(0)) !== -1;) {
    const msg = JSON.parse(buf.subarray(0,i).toString());
    buf = buf.subarray(i+1);
    if (msg.id) {
      const [resolve,reject] = pending.get(msg.id);
      pending.delete(msg.id);
      if (msg.error) reject(Error(msg.error.message)); else resolve(msg.result);
    } else if (msg.method === 'Runtime.exceptionThrown') {
      exceptions.push(msg.params.exceptionDetails.exception?.description || msg.params.exceptionDetails.text);
    }
  }
});
async function evaluate(expression, returnByValue=true) {
  const r = await cdp('Runtime.evaluate',{expression,returnByValue,awaitPromise:true});
  if (r.exceptionDetails) throw Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
  return returnByValue ? r.result.value : r.result.objectId;
}
async function load(url) {
  await cdp('Page.navigate',{url});
  await evaluate('new Promise(r=>document.readyState==="complete"?r():addEventListener("load",()=>r(),{once:true}))');
  assert.deepEqual(exceptions,[]);
}
async function click(el) {
  const point = await evaluate(`(()=>{let el=${el};el.scrollIntoView({block:'center'});let r=el.getBoundingClientRect(); return {x:r.x+r.width/2,y:r.y+r.height/2}})()`);
  for (const type of ['mousePressed','mouseReleased'])
    await cdp('Input.dispatchMouseEvent',{type,button:'left',clickCount:1,...point});
}
async function key(key,code,windowsVirtualKeyCode) {
  for (const type of ['keyDown','keyUp'])
    await cdp('Input.dispatchKeyEvent',{type,key,code,windowsVirtualKeyCode,
      text:type==='keyDown' ? (key==='Enter' ? '\r' : key===' ' ? ' ' : '') : ''});
}
async function listeners(el) {
  const objectId = await evaluate(el,false);
  const {listeners} = await cdp('DOMDebugger.getEventListeners',{objectId});
  return listeners.filter(l=>l.type==='click').length;
}

async function scenario() {
  const {targetId} = await cdp('Target.createTarget',{url:'about:blank'});
  sid = (await cdp('Target.attachToTarget',{targetId,flatten:true})).sessionId;
  await cdp('Page.enable'); await cdp('Runtime.enable');
  await load('chrome://sandbox');
  const sandbox = await evaluate('document.body.innerText');
  assert.match(sandbox,/Layer 1 Sandbox\s+Namespace/);
  assert.match(sandbox,/Seccomp-BPF sandbox\s+Yes/);
  assert.match(sandbox,/adequately sandboxed/);
  console.log('Chromium:', (await cdp('Browser.getVersion')).product, 'sandbox: namespace + Seccomp-BPF');
  if (recordsMode) {
    const {expected, save, hostCheck} = JSON.parse(test);
    await cdp('Network.enable');
    await cdp('Network.setBlockedURLs', {urls:['http://*','https://*','ws://*','wss://*']});
    await load(pathToFileURL(page).href);
    if (hostCheck) {
      assert.equal(await evaluate("document.querySelector('#result').textContent"),
                   'PASS record limits, denied, real quota, close');
      console.log('PASS host bounds, malformed UTF-8, unavailable/denied storage, real quota and close');
      return;
    }
    const labels = () => evaluate("[...document.querySelectorAll('#leaf-root span')].map(el=>el.textContent)");
    assert.deepEqual(await labels(), ['Notebook', expected]);
    if (save !== undefined) {
      await click('document.querySelector("#leaf-root input")');
      if (save !== '') await cdp('Input.insertText',{text:save});
      await click('document.querySelector("#leaf-root button")');
      assert.deepEqual(await labels(), ['Notebook','Saved: ' + save]);
    }
    console.log('PASS',chrome.pid, page, JSON.stringify({expected,save}));
    return;
  }
  if (scrollMode) {
    const {checkScroll} = await import('./web_scroll.mjs');
    await checkScroll(test, {page, png, cdp, load, evaluate, click, key});
    return;
  }
  if (layoutMode) {
    const {checkLayout} = await import('./web_layout.mjs');
    await cdp('Network.enable');
    await cdp('Network.setBlockedURLs', {urls:['http://*','https://*','ws://*','wss://*']});
    await checkLayout(process.argv[2], {page,test,png,cdp,load,evaluate,click,key});
    return;
  }
  if (booleanMode) {
    const {checkBooleans} = await import('./web_boolean.mjs');
    await checkBooleans({page,test,png,cdp,load,evaluate,click,key});return;
  }
  if (progressSepMode) {
    const {checkProgressSeparator} = await import('./web_progress_separator.mjs');
    await checkProgressSeparator({page,test,png,cdp,load,evaluate,click,key});return;
  }
  if (editMode) {
    const {checkEdit} = await import('./web_edit.mjs');
    await checkEdit({page,test,png,cdp,load,evaluate,click,key});return;
  }
  if (projectMode) {
    await cdp('Network.enable');
    await cdp('Network.setBlockedURLs', {urls:['http://*','https://*','ws://*','wss://*']});
    const {checkProject} = await import('./web_project.mjs');
    await checkProject({page, asset:test, png, load, evaluate, click, cdp});
    return;
  }
  const init = await cdp('Page.addScriptToEvaluateOnNewDocument',{source:
    "window.framePtr='owned by page'; window.pageClick=()=>{}; window.onclick=window.pageClick"});
  await load(pathToFileURL(page).href);
  assert.deepEqual(await evaluate("[window.framePtr,window.onclick===window.pageClick]"),['owned by page',true]);
  await cdp('Page.removeScriptToEvaluateOnNewDocument',{identifier:init.identifier});
  const ax = (await cdp('Accessibility.getFullAXTree')).nodes
    .filter(n=>n.role.value==='button').map(n=>[n.name.value,n.properties.some(p=>p.name==='disabled' && p.value.value)]);
  assert.deepEqual(ax,[['增加 +1',false],['重置',true]]);
  const add = 'document.querySelector("#leaf-root button")';
  assert.deepEqual(await evaluate(`(()=>{const b=document.querySelector('#leaf-root button'),parent=n=>n.closest('[data-leaf-slot]').parentElement;
    const r=parent(b),c=parent(r),kids=[...c.children].map(slot=>slot.firstElementChild),n=kids[1],s=getComputedStyle;
    return [s(c).flexDirection,s(r).flexDirection,s(c).gap,s(r).gap,s(c).paddingLeft,s(c).justifyContent,s(c).alignItems,
      c.clientWidth,c.clientHeight,s(n).fontSize,s(n).color,s(kids[0]).fontWeight,s(kids.at(-1)).color]})()`),
    ['column','row','20px','12px','32px','center','center',520,400,'64px','rgb(147, 197, 253)','700','rgb(156, 163, 175)']);
  await click(add);
  assert.equal(await evaluate('document.querySelectorAll("#leaf-root span")[1].textContent'),'1');
  writeFileSync(png, Buffer.from((await cdp('Page.captureScreenshot',{format:'png'})).data,'base64'));
  await key('Enter','Enter',13);
  assert.equal(await evaluate('document.querySelectorAll("#leaf-root span")[1].textContent'),'2');
  await key('Tab','Tab',9);
  assert.equal(await evaluate('document.activeElement.textContent'),'重置');
  await key(' ','Space',32);
  assert.equal(await evaluate('document.querySelectorAll("#leaf-root span")[1].textContent'),'0');
  console.log('Public entry: AX',JSON.stringify(ax),'; CDP mouse Add → 1 (screenshot); Enter → 2, Tab/Space Reset → 0.');

  await load(pathToFileURL(test).href);
  await evaluate(`checkStrict();window.root=document.querySelector('#leaf-root');
    window.buttons=()=>Array.from(root.querySelectorAll('button'));
    window.count=()=>root.querySelectorAll('span')[1];window.oldAdd=buttons()[0];window.oldReset=buttons()[1];
    window.oldCount=count();window.initialHandle=addHandle();window.trust=[];
    root.addEventListener('click',e=>trust.push(e.isTrusted));`);
  async function state(value,rev,same=true) {
    assert.deepEqual(await evaluate('[count().textContent,revision(),buttons()[1].disabled,oldAdd===buttons()[0] && oldReset===buttons()[1] && oldCount===count(),addHandle()===initialHandle]'),
      [String(value),String(rev),value===0,same,true]);
  }
  await state(0,1);
  await click('oldReset'); await state(0,1); // Native disabled suppresses clicks.
  await evaluate('oldAdd.click()'); await state(0,1);
  await click('oldAdd'); await state(1,2);
  await click('oldAdd'); await state(2,3);
  await click('oldReset'); await state(0,4);
  assert.deepEqual(await evaluate('trust'),[false,true,true,true]);
  console.log('Untrusted element.click ignored. Trusted Add/Add/Reset → 1/2/0; revisions 2/3/4; DOM and handle identical.');

  await evaluate('rejecting(true)'); await click('oldAdd');
  await state(0,4); assert.equal(await evaluate('rejected()'),1);
  await evaluate('rejecting(false)'); await click('oldAdd'); await state(1,5);
  console.log('Validator rejected Add; same elements/revision; retry → 1 (no replay).');
  // Actual DOM setter fails AFTER changing the text. The shared session must
  // see a catchable apply failure and restore the accepted tree.
  await evaluate(`window.writes=[];Object.defineProperty(oldCount,'textContent',{configurable:true,
    get(){return Object.getOwnPropertyDescriptor(Node.prototype,'textContent').get.call(this)},
    set(s){Object.getOwnPropertyDescriptor(Node.prototype,'textContent').set.call(this,s);
      writes.push(s);throw Error('one-shot DOM setter failure')}})`);
  await evaluate(`window.originalMicrotask=window.queueMicrotask;window.queueMicrotask=cb=>{window.pendingDrain=cb}`);
  await click('oldAdd'); await state(1,5);
  console.log('Captured before drain:',await evaluate('captureClick()'));
  await evaluate('window.queueMicrotask=originalMicrotask;pendingDrain()');
  await state(1,5,false);
  await evaluate('staleRejected()');
  assert.deepEqual(await evaluate('writes'),['2']);
  assert.equal(await evaluate('generation()'),'2');
  assert.equal(await listeners('oldAdd'),0);
  assert.equal(await listeners('buttons()[0]'),1);
  await evaluate("document.querySelector('#parking').append(oldAdd)");
  await click('oldAdd'); await state(1,5,false);
  await click('buttons()[0]'); await state(2,6,false);
  console.log('Partial apply wrote 2 then failed; restore → 1 at revision 5/mount 2. Old listener gone, trusted old-button click inert; new Add → 2.');

  await evaluate(`openFixture();window.group=document.querySelector('#other button').parentElement.parentElement;
    window.groupItems=()=>[...group.children].map(slot=>slot.firstElementChild);
    [window.fixtureAdd,window.literal,window.removed]=groupItems()`);
  assert.equal(await evaluate("literal.textContent"),'<em>not markup & not a child</em>');
  assert.equal(await evaluate("literal.childElementCount"),0);
  await evaluate(`window.written=0;window.observer=new MutationObserver(ms=>written+=ms.length);
    observer.observe(group,{attributes:true,childList:true,characterData:true,subtree:true});`);
  await click("groupItems().at(-1)");
  assert.equal(await evaluate('observer.disconnect();written'),0);
  assert.deepEqual(await evaluate('[fixtureRevision(),groupItems()[1]===literal,groupItems()[0]===fixtureAdd]'),['1',true,true]);
  await click('fixtureAdd');
  assert.deepEqual(await evaluate('[fixtureRevision(),groupItems()[0]===literal,groupItems()[1].textContent,groupItems()[2]===fixtureAdd,removed.isConnected]'),
    ['2',true,'new',true,false]);
  console.log('Unsupported candidate rejected in prepare. Reorder/create/remove kept peers and parent. Literal <em> is text.');

  await evaluate("window.latest=buttons()[0];closeCounter();closeCounter();document.querySelector('#parking').append(latest)");
  assert.equal(await listeners('latest'),0);
  await click('latest');
  assert.deepEqual(await evaluate("[root.children.length,root.firstElementChild.id,revision(),queued(),fixtureAdd.isConnected]"),[1,'sentinel','6',0,true]);
  await evaluate("closeFixture()");
  assert.deepEqual(exceptions,[]);
  console.log('Close removed listeners and owned subtree only. Second mount, sentinel and page survived. PASS');
}
try {
  await scenario();
  assert.deepEqual(exceptions,[]);
} finally {
  await cdp('Browser.close').catch(()=>{});
  const exitCode = await exit;
  clearTimeout(deadline);
  if (!recordsMode) rmSync(profile,{recursive:true,force:true});
  if (recordsMode) assert.equal(exitCode, 0, "profile must close cleanly before restart");
}
