import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

const shot = async (cdp, path) =>
  writeFileSync(path, Buffer.from((await cdp('Page.captureScreenshot', {format:'png'})).data, 'base64'));

const sleep = ms => new Promise(r => setTimeout(r, ms));

async function waitFor(evaluate, expr, what, timeout = 8000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await evaluate(expr)) return;
    await sleep(25);
  }
  throw Error('timeout waiting for ' + what + ': ' + expr);
}

async function pointClick(cdp, evaluate, expr) {
  const point = await evaluate('(()=>{const el=' + expr + ';if(!el)throw Error("missing click target");' +
    'const r=el.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2};})()');
  for (const type of ['mousePressed', 'mouseReleased'])
    await cdp('Input.dispatchMouseEvent', {type, button:'left', clickCount:1, ...point});
}

async function wheel(cdp, evaluate, expr, deltaY) {
  const p = await evaluate('(()=>{const el=' + expr + ';const r=el.getBoundingClientRect();' +
    'return {x:r.x+r.width/2,y:r.y+r.height/2};})()');
  await cdp('Input.dispatchMouseEvent', {type:'mouseWheel', x:p.x, y:p.y, deltaX:0, deltaY});
  await evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');
}

async function pressCtrlAAndBackspace(cdp) {
  for (const type of ['keyDown','keyUp'])
    await cdp('Input.dispatchKeyEvent', {type, key:'a', code:'KeyA', windowsVirtualKeyCode:65,
      modifiers:2, text:type==='keyDown' ? '' : ''});
  for (const type of ['keyDown','keyUp'])
    await cdp('Input.dispatchKeyEvent', {type, key:'Backspace', code:'Backspace', windowsVirtualKeyCode:8,
      text:type==='keyDown' ? '' : ''});
}

async function scrollToEnd(evaluate, listExpr, contentExpr, marker, timeout = 8000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await evaluate(contentExpr + '.textContent.includes(' + JSON.stringify(marker) + ')')) return;
    await evaluate(listExpr + '.scrollTop=' + listExpr + '.scrollHeight');
    await sleep(40);
  }
  throw Error('timeout scrolling to end for ' + marker);
}

function baseName(png) { return png.replace(/\.png$/, ''); }

async function touchScroll(cdp, evaluate, expr, distance = 160) {
  const p = await evaluate('(()=>{const el=' + expr + ';const r=el.getBoundingClientRect();' +
    'return {x:r.x+r.width/2,y:r.y+r.height/2};})()');
  try {
    await cdp('Emulation.setTouchEmulationEnabled', {enabled:true, maxTouchPoints:1});
    await cdp('Input.dispatchTouchEvent', {type:'touchStart', touchPoints:[{x:p.x, y:p.y, id:1}]});
    for (let i = 1; i <= 4; ++i) {
      await cdp('Input.dispatchTouchEvent', {type:'touchMove',
        touchPoints:[{x:p.x, y:p.y - distance * i / 4, id:1}]});
      await sleep(16);
    }
    await cdp('Input.dispatchTouchEvent', {type:'touchEnd', touchPoints:[]});
    await evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');
    return true;
  } catch (error) {
    return false;
  } finally {
    await cdp('Emulation.setTouchEmulationEnabled', {enabled:false}).catch(()=>{});
  }
}

async function checkPublic(browser) {
  const {page, png, cdp, load, evaluate} = browser;
  const base = baseName(png);
  await cdp('Emulation.setDeviceMetricsOverride', {width:1000, height:1600, deviceScaleFactor:1, mobile:false});
  await cdp('Network.enable');
  await cdp('Network.setBlockedURLs', {urls:['http://*','https://*','ws://*','wss://*']});
  await load(pathToFileURL(page).href);
  await evaluate(`window.root=document.querySelector('#leaf-root');
    window.list=root.querySelector('[data-leaf-list]');
    window.content=list && list.querySelector('[data-leaf-list-content]');
    window.area=root.querySelector('[data-leaf-scroll-area]');`);
  assert(await evaluate('!!(list && content && area)'), 'public page must expose list and scroll area');
  await waitFor(evaluate, 'content.children.length>0 && content.textContent.includes("书 0")', 'first list page');
  assert(await evaluate('list.clientHeight>0'), 'list needs a finite viewport');
  assert.equal(await evaluate('Math.round(list.scrollHeight)'), 5000 * 56);
  const initialRows = await evaluate('content.children.length');
  assert(initialRows >= 3 && initialRows <= 12, 'initial rows must be virtualized, got ' + initialRows);
  assert(await evaluate(`Math.abs(parseFloat(content.children[0].style.height)-56)<0.1 &&
    parseFloat(content.children[0].style.top)===0`), 'first fixed row geometry');
  assert(await evaluate('root.querySelectorAll("button").length <= 12'), 'no full row materialization');
  await shot(cdp, base + '-initial.png');

  // Native wheel scroll on the list; wait for viewport updates.
  for (let i = 0; i < 3 && await evaluate('list.scrollTop < 120'); ++i)
    await wheel(cdp, evaluate, 'list', 220);
  await waitFor(evaluate, 'list.scrollTop>100 && content.children.length>0', 'wheel scroll on list');
  await waitFor(evaluate, '!content.textContent.includes("书 0")', 'rows updated after wheel');
  assert(await evaluate('content.children.length <= 12'), 'wheel keeps row count bounded');

  // Jump to end through the real scroll container, then interact with the last row.
  await evaluate('list.scrollTop=list.scrollHeight');
  await waitFor(evaluate, 'content.textContent.includes("书 4999")', 'last list row');
  assert(await evaluate('list.scrollTop > 200000'), 'list reached the end');
  assert(await evaluate('content.children.length <= 12'), 'end keeps row count bounded');
  const lastVisible = await evaluate(`(()=>{
    const rows=[...content.children];
    const slot=rows.find(s=>s.textContent.includes('书 4999'));
    if(!slot)return false;
    const b=slot.querySelector('button').getBoundingClientRect();
    const l=list.getBoundingClientRect();
    return b.top>=l.top && b.bottom<=l.bottom+0.5 && b.left>=l.left && b.right<=l.right+0.5;
  })()`);
  assert(lastVisible, 'last row button must be fully visible at the end');
  await shot(cdp, base + '-end.png');
  await pointClick(cdp, evaluate,
    `[...content.children].find(s=>s.textContent.includes('书 4999')).querySelector('button')`);
  await waitFor(evaluate, 'root.textContent.includes("已选: 4999 · 数量: 5000")', 'last row click');

  // Return to start and click the first visible row.
  await evaluate('list.scrollTop=0');
  await waitFor(evaluate, 'content.textContent.includes("书 0") && content.children.length>0', 'return to top');
  assert(await evaluate('!content.textContent.includes("书 4999")'), 'old rows released after returning');
  await pointClick(cdp, evaluate, 'content.querySelector("button")');
  await waitFor(evaluate, 'root.textContent.includes("已选: 0 · 数量: 5000")', 'first row click');

  // Filter to empty and restore through the real search input.
  const search = "document.querySelector('#leaf-root input[placeholder=\"搜索书名\"]')";
  await pointClick(cdp, evaluate, search);
  await cdp('Input.insertText', {text:'不存在XYZ'});
  await waitFor(evaluate, 'content.children.length===0 && root.textContent.includes("数量: 0")', 'empty filter');
  assert(await evaluate('list.scrollHeight <= list.clientHeight && content.children.length===0'), 'empty list has no scroll range or rows');
  await shot(cdp, base + '-empty.png');
  await pressCtrlAAndBackspace(cdp);
  await waitFor(evaluate, 'content.children.length>0 && content.textContent.includes("书 0") && root.textContent.includes("数量: 5000")', 'restore after empty filter');
  assert(await evaluate('list.scrollTop===0 && content.children.length<=12'), 'restored list starts at top and stays virtual');
  await shot(cdp, base + '-restored.png');

  // Finite ScrollArea: persistent content, native wheel, end editing and button.
  await evaluate('window.area=root.querySelector("[data-leaf-scroll-area]"); window.areaContent=area.querySelector("div");');
  assert(await evaluate('area.clientHeight>0 && area.scrollHeight>area.clientHeight'), 'scroll area must have real range');
  assert(await evaluate('area.textContent.includes("字段 1") && area.textContent.includes("字段 12")'), 'scroll area keeps content mounted');
  await wheel(cdp, evaluate, 'area', 260);
  await waitFor(evaluate, 'area.scrollTop>30', 'wheel scroll on scroll area');
  await evaluate('area.scrollTop=area.scrollHeight');
  await evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');
  const note = 'area.querySelector(\'input[placeholder="滚动到底部编辑"]\')';
  assert(await evaluate(`(()=>{const r=${note}.getBoundingClientRect(),a=area.getBoundingClientRect();
    return r.top>=a.top-0.5 && r.bottom<=a.bottom+0.5;})()`), 'end input visible in scroll area');
  await evaluate(`${note}.dataset.keep='yes'`);
  await pointClick(cdp, evaluate, note);
  await cdp('Input.insertText', {text:'hello'});
  await waitFor(evaluate, 'root.textContent.includes("笔记: hello")', 'editing at scroll end');
  assert.equal(await evaluate(note + ' && ' + note + '.dataset.keep'), 'yes');
  assert(await evaluate('area.scrollTop > area.scrollHeight-area.clientHeight-3'), 'edit keeps scroll offset');
  await pointClick(cdp, evaluate, 'area.querySelector("button")');
  await waitFor(evaluate, 'root.textContent.includes("已选: 9999")', 'end button click');
  await shot(cdp, base + '-scroll-area.png');

  // Feasible touch scroll simulation through Chromium CDP.
  await evaluate('list.scrollTop=0');
  await waitFor(evaluate, 'content.children.length>0 && content.textContent.includes("书 0")', 'reset before touch');
  const touched = await touchScroll(cdp, evaluate, 'list', 200);
  if (touched) {
    await waitFor(evaluate, 'list.scrollTop>40', 'touch scroll on list', 4000);
    console.log('Touch simulation: CDP touch events scrolled list by', await evaluate('Math.round(list.scrollTop)'));
  } else {
    console.log('Touch simulation: CDP touch events unavailable in this Chromium');
  }
  await shot(cdp, png);
  console.log('Public scroll page: virtual list initial/wheel/end/top/filter-empty/restore, row clicks, scroll area wheel/end edit/button, touch=' + touched);
}

async function checkVariableGeometry(evaluate, listExpr, contentExpr, label) {
  const geom = async () => evaluate(`(()=>{const c=${contentExpr},l=${listExpr};
    const rows=[...c.children];const pick=t=>{const s=rows.find(x=>x.textContent.includes(t));
      return s?{top:parseFloat(s.style.top),height:parseFloat(s.style.height),
        width:s.getBoundingClientRect().width,text:s.textContent}:null;};
    return {rows:rows.length,V0:pick('V0'),V1:pick('V1'),V3:pick('V3'),V4:pick('V4'),
      clientWidth:l.clientWidth,scrollTop:l.scrollTop};})()`);
  const initial = await geom();
  assert(initial.V0 && initial.V0.top === 0 && initial.V0.height === 30, label + ' V0 geometry ' + JSON.stringify(initial));
  assert(initial.V1 && initial.V1.top === 30 && initial.V1.height === 50, label + ' V1 geometry ' + JSON.stringify(initial));
  assert(initial.V3 && initial.V3.top === 150 && initial.V3.height === 30, label + ' V3 geometry ' + JSON.stringify(initial));
  assert(initial.V4 && initial.V4.top === 180 && initial.V4.height === 50, label + ' V4 geometry ' + JSON.stringify(initial));
  assert(initial.V3.width >= initial.clientWidth - 1 && initial.V3.width <= initial.clientWidth + 1,
    label + ' row width matches scrollbar-adjusted viewport ' + JSON.stringify(initial));
  await evaluate(listExpr + '.scrollTop=172');
  await sleep(120);
  const mid = await geom();
  assert(mid.V3 && mid.V3.top === 150 && mid.V3.height === 30, label + ' V3 stays at [150,180) at offset 172 ' + JSON.stringify(mid));
  assert(mid.V4 && mid.V4.top === 180 && mid.V4.height === 50, label + ' V4 starts at 180 at offset 172 ' + JSON.stringify(mid));
  assert(Math.abs(mid.scrollTop - 172) <= 1, label + ' offset preserved ' + JSON.stringify(mid));
  await scrollToEnd(evaluate, listExpr, contentExpr, 'V299');
  assert(await evaluate(`(()=>{const s=[...${contentExpr}.children].find(x=>x.textContent.includes('V299'));
    if(!s)return false;const r=s.getBoundingClientRect(),l=${listExpr}.getBoundingClientRect();
    return r.top>=l.top-0.5 && r.bottom<=l.bottom+0.5;})()`), label + ' last row visible');
  await evaluate(listExpr + '.scrollTop=0');
  await waitFor(evaluate, contentExpr + '.textContent.includes("V0")', label + ' return top');
  const top = await geom();
  assert(top.V0 && top.V0.top === 0 && top.V0.height === 30, label + ' V0 geometry after return ' + JSON.stringify(top));
}

async function checkDom(browser) {
  const {page, png, cdp, load, evaluate} = browser;
  const base = baseName(png);
  await cdp('Emulation.setDeviceMetricsOverride', {width:1000, height:1600, deviceScaleFactor:1, mobile:false});
  await load(pathToFileURL(page).href);
  const capsResult = await evaluate('checkScrollCaps()');
  assert.equal(capsResult, 'PASS');
  console.log('Capability rejections: nested/standalone/bad scroll areas and invalid list nesting refused without host mutation.');

  const listExpr = 'document.querySelector("#leaf-root [data-leaf-list]")';
  const contentExpr = listExpr + '.querySelector("[data-leaf-list-content]")';
  const search = "document.querySelector('#leaf-root input[placeholder=\"筛选\"]')";
  const statsExpr = 'rootStats().split("/").map(Number)';
  await waitFor(evaluate, contentExpr + '.children.length>0 && ' + contentExpr + '.textContent.includes("Row 0")', 'instrumented initial rows');
  assert.equal(await evaluate('Math.round(' + listExpr + '.scrollHeight)'), 5000 * 40);
  let stats = await evaluate(statsExpr);
  assert(stats[0] > 0 && stats[0] <= 12, 'active rows bounded: ' + stats);
  assert.equal(stats[0], await evaluate(contentExpr + '.children.length'));
  assert(stats[1] <= 128 && stats[2] < 250, 'warm/instances bounded: ' + stats);
  assert(await evaluate('document.querySelectorAll("#leaf-root button").length <= 12'), 'bounded public DOM nodes');
  await shot(cdp, base + '-initial.png');

  // Wheel scroll and stale row callback protection.
  const oldButton = await evaluate(contentExpr + '.querySelector("button")');
  await wheel(cdp, evaluate, listExpr, 240);
  await waitFor(evaluate, listExpr + '.scrollTop>60 && !' + contentExpr + '.textContent.includes("Row 0")', 'instrumented wheel scroll');
  await evaluate('window.oldPick=' + contentExpr + '.querySelector("button")');
  await evaluate(listExpr + '.scrollTop=' + listExpr + '.scrollHeight');
  await waitFor(evaluate, contentExpr + '.textContent.includes("Row 4999")', 'instrumented last row');
  assert(await evaluate('oldPick && !oldPick.isConnected'), 'scrolled-out row detached');
  const revBefore = await evaluate('rootRevision()');
  await evaluate('oldPick.click()');
  await waitFor(evaluate, 'true', 'stale click turn');
  assert.equal(await evaluate('rootRevision()'), revBefore);
  assert(await evaluate('document.querySelector("#leaf-root").textContent.includes("已选: 无")'), 'detached old row callback inert');
  stats = await evaluate(statsExpr);
  assert(stats[0] <= 12 && stats[1] <= 128 && stats[2] < 250, 'bounded after end scroll: ' + stats);
  await shot(cdp, base + '-end.png');
  await pointClick(cdp, evaluate, "[..." + contentExpr + ".children].find(s=>s.textContent.includes('Row 4999')).querySelector('button')");
  await waitFor(evaluate, 'document.querySelector("#leaf-root").textContent.includes("已选: 4999")', 'instrumented end row click');

  await evaluate(listExpr + '.scrollTop=0');
  await waitFor(evaluate, contentExpr + '.textContent.includes("Row 0") && !' + contentExpr + '.textContent.includes("Row 4999")', 'instrumented return top');
  await pointClick(cdp, evaluate, contentExpr + '.querySelector("button")');
  await waitFor(evaluate, 'document.querySelector("#leaf-root").textContent.includes("已选: 0")', 'instrumented first row click');

  // Filter to empty, shrink/restore.
  await pointClick(cdp, evaluate, search);
  await cdp('Input.insertText', {text:'zzz'});
  await waitFor(evaluate, contentExpr + '.children.length===0 && document.querySelector("#leaf-root").textContent.includes("数量: 0")', 'instrumented empty filter');
  assert.equal((await evaluate(statsExpr))[0], 0);
  await shot(cdp, base + '-empty.png');
  await pressCtrlAAndBackspace(cdp);
  await waitFor(evaluate, contentExpr + '.children.length>0 && ' + contentExpr + '.textContent.includes("Row 0") && document.querySelector("#leaf-root").textContent.includes("数量: 5000")', 'instrumented restore');
  assert(await evaluate(listExpr + '.scrollTop===0'), 'restored list resets clamped offset');

  // Unmount list and remount: old listeners/queued work must not leak.
  await evaluate('window.detachedList=' + listExpr);
  await pointClick(cdp, evaluate, '[...document.querySelectorAll("#leaf-root button")].find(b=>b.textContent==="切换列表")');
  await waitFor(evaluate, 'document.querySelector("#leaf-root").textContent.includes("列表已卸载") && !document.querySelector("#leaf-root [data-leaf-list]")', 'list unmount');
  await evaluate('detachedList.dispatchEvent(new Event("scroll"))');
  await evaluate('new Promise(r=>setTimeout(r,40))');
  await pointClick(cdp, evaluate, '[...document.querySelectorAll("#leaf-root button")].find(b=>b.textContent==="切换列表")');
  await waitFor(evaluate, contentExpr + '.children.length>0 && ' + contentExpr + '.textContent.includes("Row 0")', 'list remount');
  stats = await evaluate(statsExpr);
  assert(stats[0] <= 12 && stats[1] <= 128 && stats[2] < 250, 'bounded after remount: ' + stats);

  // Touch simulation on the virtual list.
  await evaluate(listExpr + '.scrollTop=0');
  await waitFor(evaluate, contentExpr + '.textContent.includes("Row 0")', 'touch reset');
  const touched = await touchScroll(cdp, evaluate, listExpr, 160);
  if (touched) {
    await waitFor(evaluate, listExpr + '.scrollTop>40', 'instrumented touch scroll', 4000);
    console.log('Touch simulation: CDP touch events scrolled instrumented list by', await evaluate('Math.round(' + listExpr + '.scrollTop)'));
  } else {
    console.log('Touch simulation: CDP touch events unavailable in this Chromium');
  }

  // Variable-height list measures rows, positions without overlap and reaches end.
  const varList = 'document.querySelector("#other [data-leaf-list]")';
  const varContent = varList + '.querySelector("[data-leaf-list-content]")';
  await waitFor(evaluate, varContent + '.children.length>0 && ' + varContent + '.textContent.includes("V0")', 'variable initial');
  await waitFor(evaluate, `(()=>{const s=${varContent}.children;
    return s.length>=2 && parseFloat(s[0].style.height)===30 && parseFloat(s[1].style.top)===30;})()`, 'variable measured geometry');
  const initialVariable = await evaluate(`(()=>{const s=[...${varContent}.children].map(x=>({
    top:parseFloat(x.style.top),height:parseFloat(x.style.height),text:x.textContent}));
    return s;})()`);
  for (let i = 1; i < initialVariable.length; ++i)
    assert(initialVariable[i].top >= initialVariable[i-1].top + initialVariable[i-1].height - 0.5,
      'variable rows must not overlap');
  assert(initialVariable.some(x => x.height !== 30), 'variable heights measured');
  assert(await evaluate('other.textContent.includes("V0")'), 'variable first row');
  await checkVariableGeometry(evaluate, varList, varContent, 'unbounded variable');
  assert(await evaluate('other.querySelectorAll("[data-leaf-slot]").length <= 16'), 'variable rows bounded');
  const varStats = await evaluate('variableStats().split("/").map(Number)');
  assert(varStats[0] <= 12 && varStats[1] <= 128 && varStats[2] < 250, 'variable stats bounded: ' + varStats);
  await shot(cdp, base + '-variable.png');

  // Bounded variable-height list: scrollbar-adjusted projection width must
  // match measurement/request width so measured prefixes are never reset.
  const bVarList = 'document.querySelector("#bounded-variable [data-leaf-list]")';
  const bVarContent = bVarList + '.querySelector("[data-leaf-list-content]")';
  await waitFor(evaluate, bVarContent + '.children.length>0 && ' + bVarContent + '.textContent.includes("V0")', 'bounded variable initial');
  await waitFor(evaluate, `(()=>{const s=${bVarContent}.children;
    return s.length>=2 && parseFloat(s[0].style.height)===30 && parseFloat(s[1].style.top)===30;})()`, 'bounded variable measured geometry');
  await checkVariableGeometry(evaluate, bVarList, bVarContent, 'bounded variable');
  const bVarStats = await evaluate('boundedVariableStats().split("/").map(Number)');
  assert(bVarStats[0] <= 12 && bVarStats[1] <= 128 && bVarStats[2] < 250, 'bounded variable stats bounded: ' + bVarStats);
  await shot(cdp, base + '-bounded-variable.png');

  // Finite ScrollArea in normal DOM mode.
  const area = 'document.querySelector("#extra [data-leaf-scroll-area]")';
  assert(await evaluate(area + '.clientHeight>0 && ' + area + '.scrollHeight>' + area + '.clientHeight'), 'extra area range');
  assert(await evaluate('extra.textContent.includes("滚动字段 1") && extra.textContent.includes("滚动字段 14")'), 'extra area keeps all content');
  await wheel(cdp, evaluate, area, 240);
  await waitFor(evaluate, area + '.scrollTop>20', 'extra area wheel');
  await evaluate(area + '.scrollTop=' + area + '.scrollHeight');
  await evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');
  const areaNote = area + '.querySelector(\'input[placeholder="末端输入"]\')';
  assert(await evaluate(`(()=>{const r=${areaNote}.getBoundingClientRect(),a=${area}.getBoundingClientRect();
    return r.top>=a.top-0.5 && r.bottom<=a.bottom+0.5;})()`), 'extra area end input visible');
  await evaluate(areaNote + '.dataset.keep="1"');
  await pointClick(cdp, evaluate, areaNote);
  await cdp('Input.insertText', {text:'持久编辑'});
  await waitFor(evaluate, 'document.querySelector("#extra").textContent.includes("笔记: 持久编辑")', 'extra area editing');
  assert.equal(await evaluate(areaNote + '.dataset.keep'), '1');
  assert(await evaluate(area + '.scrollTop > ' + area + '.scrollHeight-' + area + '.clientHeight-3'), 'area edit keeps offset');
  await pointClick(cdp, evaluate, area + '.querySelector("button")');
  await waitFor(evaluate, 'document.querySelector("#extra").textContent.includes("末端已点击")', 'extra area end button');
  assert(await evaluate('extra.textContent.includes("滚动字段 1") && extra.textContent.includes("滚动字段 14")'), 'area content still mounted after edit');
  await shot(cdp, base + '-scroll-area.png');

  // Bounded layout projection: list and scroll area both remain real scroll containers.
  const bList = 'document.querySelector("#bounded [data-leaf-list]")';
  const bContent = bList + '.querySelector("[data-leaf-list-content]")';
  const bArea = 'document.querySelector("#bounded [data-leaf-scroll-area]")';
  await waitFor(evaluate, bContent + '.children.length>0 && ' + bContent + '.textContent.includes("B0")', 'bounded list first page');
  assert(await evaluate(bList + '.clientHeight>0 && ' + bList + '.clientHeight<=91'), 'bounded list viewport');
  const bStats = await evaluate('boundedListStats().split("/").map(Number)');
  assert(bStats[0] > 0 && bStats[0] <= 8 && bStats[2] < 80, 'bounded list stats: ' + bStats);
  await evaluate(bList + '.scrollTop=' + bList + '.scrollHeight');
  await waitFor(evaluate, bContent + '.textContent.includes("B199")', 'bounded list last row');
  assert(await evaluate(`(()=>{const s=[...${bContent}.children].find(x=>x.textContent.includes('B199'));
    if(!s)return false;const r=s.getBoundingClientRect(),l=${bList}.getBoundingClientRect();
    return r.top>=l.top-0.5 && r.bottom<=l.bottom+0.5;})()`), 'bounded list last row visible');
  assert(await evaluate(bArea + '.clientHeight>0 && ' + bArea + '.scrollHeight>' + bArea + '.clientHeight'), 'bounded area range');
  assert(await evaluate('bounded.textContent.includes("有界滚动 0") && bounded.textContent.includes("有界滚动 9")'), 'bounded area keeps content');
  await evaluate(bArea + '.scrollTop=' + bArea + '.scrollHeight');
  await evaluate('new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))');
  assert(await evaluate(bArea + '.scrollTop>10'), 'bounded area scrollable');
  await shot(cdp, base + '-bounded.png');

  // Closing while a scroll fact is pending must drop work and detach the mount.
  await evaluate(`(()=>{const l=${listExpr};l.scrollTop=100000;closeRoot();})()`);
  await evaluate('new Promise(r=>setTimeout(r,60))');
  assert.equal(await evaluate('document.querySelector("#leaf-root").childNodes.length'), 0);
  assert.equal(await evaluate('rootPendingRows()'), 0);
  await evaluate('closeOther();closeExtra();closeBounded();closeBoundedVariable()');
  for (const id of ['other','extra','bounded','bounded-variable'])
    assert.equal(await evaluate('document.getElementById("' + id + '").childNodes.length'), 0);
  console.log('Instrumented scroll fixtures: virtual list initial/wheel/end/top/filter/unmount, stale rows, variable heights, scroll areas normal+bounded, cleanup; touch=' + touched);
}

async function checkDocs(browser) {
  const {page, png, cdp, load, evaluate} = browser;
  await cdp('Emulation.setDeviceMetricsOverride', {width:800, height:800, deviceScaleFactor:1, mobile:false});
  await load(pathToFileURL(page).href);
  await evaluate(`window.root=document.querySelector('#leaf-root');
    window.list=root.querySelector('[data-leaf-list]');
    window.area=root.querySelector('[data-leaf-scroll-area]');`);
  assert(await evaluate('!!(list && area)'), 'docs example must mount list and scroll area');
  await waitFor(evaluate, "list.textContent.includes('A') && list.querySelector('button')", 'docs list rows');
  await pointClick(cdp, evaluate, "[...list.querySelectorAll('button')].find(b=>b.textContent==='打开')");
  await waitFor(evaluate, 'root.textContent.includes("已选: 1")', 'docs list click');
  const inputExpr = `area.querySelector('input[placeholder="输入名称"]')`;
  await evaluate(inputExpr + '.dataset.keep="docs"');
  await pointClick(cdp, evaluate, inputExpr);
  await cdp('Input.insertText', {text:'文档示例'});
  await waitFor(evaluate, 'root.textContent.includes("名称: 文档示例")', 'docs scroll area edit');
  assert.equal(await evaluate(inputExpr + '.dataset.keep'), 'docs');
  await shot(cdp, png);
  console.log('Docs Web example: built, mounted, list click and ScrollArea edit passed.');
}

export async function checkScroll(mode, browser) {
  if (mode === 'public') return checkPublic(browser);
  if (mode === 'dom') return checkDom(browser);
  if (mode === 'docs') return checkDocs(browser);
  throw Error('unknown scroll mode: ' + mode);
}
