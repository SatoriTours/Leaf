import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

export async function checkProgressSeparator({page, test, png, cdp, load, evaluate, click, key}) {
  const eq = async (expr, expected) => assert.deepEqual(await evaluate(expr), expected, expr);
  const listenersCount = async (el) => {
    const objectId = await evaluate(el, false);
    return (await cdp('DOMDebugger.getEventListeners', {objectId})).listeners.length;
  };
  const axRoles = async () => {
    const nodes = (await cdp('Accessibility.getFullAXTree')).nodes;
    return nodes
      .filter(n => !n.ignored && ['progressbar', 'separator', 'splitter'].includes(n.role?.value))
      .map(n => ({
        role: n.role.value,
        value: n.value?.value ?? null,
        valuemin: n.properties?.find(p => p.name === 'valuemin')?.value?.value ?? null,
        valuemax: n.properties?.find(p => p.name === 'valuemax')?.value?.value ?? null,
        focusable: n.properties?.find(p => p.name === 'focusable')?.value?.value ?? false,
      }));
  };

  await cdp('Network.enable');
  await cdp('Network.setBlockedURLs', {urls: ['http://*', 'https://*', 'ws://*', 'wss://*']});

  // 1. Public built/packed file:// page.
  await load(pathToFileURL(page).href);
  await evaluate(`
    window.prog = document.querySelector('#leaf-root progress');
    window.seps = [...document.querySelectorAll('#leaf-root hr')];
    window.btn = label => [...document.querySelectorAll('#leaf-root button')].find(b => b.textContent === label);
    window.statusText = () => [...document.querySelectorAll('#leaf-root span')].find(s => s.textContent.startsWith('Pct:')).textContent;
    window.changeEvents = 0;
    document.addEventListener('change', () => window.changeEvents++);
  `);

  // Verify real DOM types, initial determinate 0/100, and separator geometry/margins.
  await eq(`[
    prog.tagName,
    prog.max,
    prog.value,
    prog.hasAttribute('value'),
    prog.matches(':indeterminate'),
    seps.length,
    seps[0].tagName,
    seps[1].tagName,
    document.body.innerText.includes('多文件应用 · 资源随发布包迁移')
  ]`, ['PROGRESS', 100, 0, true, false, 2, 'HR', 'HR', true]);

  // Verify separator margin suppression and horizontal/explicit geometry.
  const pubGeom = await evaluate(`(() => {
    const s0 = getComputedStyle(seps[0]);
    const r0 = seps[0].getBoundingClientRect();
    const r1 = seps[1].getBoundingClientRect();
    const rp = prog.getBoundingClientRect();
    const rc = seps[0].parentElement.parentElement.getBoundingClientRect();
    return {
      m0: [s0.marginTop, s0.marginRight, s0.marginBottom, s0.marginLeft],
      w0: r0.width, h0: r0.height,
      w1: Math.round(r1.width), h1: Math.round(r1.height),
      wp: Math.round(rp.width), hp: rp.height,
      containerContentW: Math.round(rc.width - 48),
      gapBetweenProgAndSep: Math.round(r0.top - rp.bottom),
      gapBetweenSeps: Math.round(r1.top - r0.bottom),
    };
  })()`);
  assert.deepEqual(pubGeom.m0, ['0px', '0px', '0px', '0px']);
  assert(pubGeom.w0 > 0 && pubGeom.h0 >= 1 && pubGeom.w0 > pubGeom.h0 && pubGeom.w0 < pubGeom.containerContentW,
    `default auto hr in start column must be horizontal, visible, and distinct from full: ${JSON.stringify(pubGeom)}`);
  assert.equal(pubGeom.w1, 180);
  assert.equal(pubGeom.h1, 6);
  assert.equal(pubGeom.wp, 240);
  assert(pubGeom.hp > 0);
  assert.equal(pubGeom.gapBetweenProgAndSep, 12);
  assert.equal(pubGeom.gapBetweenSeps, 12);

  // Verify AX tree: native progressbar with value 0, max 100, and two separators.
  const pubAx0 = await axRoles();
  const pb0 = pubAx0.filter(n => n.role === 'progressbar');
  const sp0 = pubAx0.filter(n => n.role === 'separator' || n.role === 'splitter');
  assert.equal(pb0.length, 1);
  assert.equal(pb0[0].value, 0);
  assert.equal(pb0[0].valuemax, 100);
  assert.equal(pb0[0].focusable, false);
  assert.equal(sp0.length, 2);
  assert(sp0.every(s => s.focusable === false));
  console.log('Public AX (0):', JSON.stringify(pubAx0));

  // Trusted user clicks update the same Nim business state: 37.5 -> 100 -> Over(clamped 100) -> Under(clamped 0) -> 0.
  await click('btn("Fraction")');
  await eq('[statusText(), prog.value, prog.max, prog.hasAttribute("value"), prog === document.querySelector("#leaf-root progress")]',
    ['Pct: 37.5 (1)', 37.5, 100, true, true]);
  const pubAxFrac = await axRoles();
  assert.equal(pubAxFrac.find(n => n.role === 'progressbar').value, 37.5);
  writeFileSync(png, Buffer.from((await cdp('Page.captureScreenshot', {format: 'png'})).data, 'base64'));

  await click('btn("Full")');
  await eq('[statusText(), prog.value, prog === document.querySelector("#leaf-root progress")]',
    ['Pct: 100.0 (2)', 100, true]);
  assert.equal((await axRoles()).find(n => n.role === 'progressbar').value, 100);

  await click('btn("Over")');
  await eq('[statusText(), prog.value, prog === document.querySelector("#leaf-root progress")]',
    ['Pct: 150.0 (3)', 100, true]);

  await click('btn("Under")');
  await eq('[statusText(), prog.value, prog === document.querySelector("#leaf-root progress")]',
    ['Pct: -25.0 (4)', 0, true]);

  await click('btn("Zero")');
  await eq('[statusText(), prog.value, prog.hasAttribute("value"), prog.matches(":indeterminate"), prog === document.querySelector("#leaf-root progress")]',
    ['Pct: 0.0 (5)', 0, true, false, true]);

  // Clicking progress / separator and Tab traversal: no focus, no Change event.
  await click('prog');
  await click('seps[0]');
  await eq('[document.activeElement !== prog, document.activeElement !== seps[0], window.changeEvents]',
    [true, true, 0]);
  await evaluate('btn("Zero").focus()');
  for (let i = 0; i < 8; i++) {
    await key('Tab', 'Tab', 9);
    const activeTag = await evaluate('document.activeElement?.tagName || ""');
    assert(activeTag !== 'PROGRESS' && activeTag !== 'HR', `non-interactive element gained focus: ${activeTag}`);
  }
  assert.equal(await listenersCount('prog'), 0);
  assert.equal(await listenersCount('seps[0]'), 0);
  assert.equal(await listenersCount('seps[1]'), 0);
  console.log('Public file:// page: real <progress max=100> + <hr>, 0/37.5/100/clamped updates, AX progressbar + separator, geometry, no focus/Change. PASS');

  // 2. Instrumented fixture: capabilities, raw default-0 progress, same-width parent start/full/stretch/fixed
  //    separator comparison, reorder, validator refusal, prepare rejection, partial-apply restore, close+reopen.
  await load(pathToFileURL(test).href);
  const capsResult = await evaluate(`(() => {
    try { return checkProgressSepCaps(); }
    catch (e) {
      const raw = e && (e.m_msg ?? e.msg ?? e.message ?? e);
      const text = Array.isArray(raw) ? new TextDecoder().decode(Uint8Array.from(raw)) : String(raw);
      throw new Error('checkProgressSepCaps failed: ' + text);
    }
  })()`);
  assert.equal(capsResult, 'ok');
  await evaluate(`
    window.r0 = document.querySelector('#leaf-root');
    window.r1 = document.querySelector('#other');
    window.progs = r => [...r.querySelectorAll('progress')];
    window.hrs = r => [...r.querySelectorAll('hr')];
    window.fbtn = (r, name) => [...r.querySelectorAll('button')].find(b => b.textContent === name);
    window.origProg = progs(r0)[0];
    window.origRawProg = progs(r0)[1];
    window.origSep = hrs(r0)[0];
    window.origFullSep = hrs(r0)[1];
    window.origVsep = hrs(r0)[2];
    window.origRowAuto = hrs(r0)[3];
    window.origRowFixed = hrs(r0)[4];
    window.origRowFull = hrs(r0)[5];
    window.origTightAuto = hrs(r0)[6];
    window.origRowZero = hrs(r0)[7];
    window.sepRow = origRowAuto.parentElement.parentElement;
    window.peerProg = progs(r1)[0];
    window.origProgHandle = psHandle(0, 'prog');
    window.origSepHandle = psHandle(0, 'sep');
    window.fixChanges = 0;
    document.addEventListener('change', () => window.fixChanges++);
  `);

  // Raw ui(NodeKind.progress) without explicit value MUST default to determinate 0 (never indeterminate)
  // and retain real non-zero UA dimensions when width/height are auto.
  await eq(`[
    origRawProg.tagName, origRawProg.max, origRawProg.value,
    origRawProg.hasAttribute('value'), origRawProg.matches(':indeterminate'),
    origRawProg.getBoundingClientRect().width > 0,
    origRawProg.getBoundingClientRect().height > 0,
    Math.round(origVsep.getBoundingClientRect().width),
    Math.round(origVsep.getBoundingClientRect().height)
  ]`, ['PROGRESS', 100, 0, true, false, true, true, 2, 28]);

  // Same-width parent column (320px - 24px padding = 296px): compare start(auto), full, stretch(auto), fixed.
  const startGeom = await evaluate(`(() => ({
    autoW: origSep.getBoundingClientRect().width,
    autoH: Math.round(origSep.getBoundingClientRect().height),
    fullW: Math.round(origFullSep.getBoundingClientRect().width),
    fullH: Math.round(origFullSep.getBoundingClientRect().height),
  }))()`);
  assert.equal(startGeom.fullW, 296);
  assert.equal(startGeom.autoH, 1);
  assert.equal(startGeom.fullH, 1);
  assert(startGeom.autoW > 0 && startGeom.autoW > startGeom.autoH && startGeom.autoW < startGeom.fullW,
    `start(auto) must be horizontal, visible, and narrower than full: ${JSON.stringify(startGeom)}`);

  // Row 320x80 (padding=10, gap=4): start -> stretch -> start on same <hr> nodes + tight stretch row + height=0.
  const rowRects = () => evaluate(`(() => {
    const base = sepRow.getBoundingClientRect();
    return [origRowAuto, origRowFixed, origRowFull].map(el => {
      const r = el.getBoundingClientRect();
      return [Math.round(r.left - base.left), Math.round(r.top - base.top), Math.round(r.width), Math.round(r.height)];
    });
  })()`);
  assert.deepEqual(await rowRects(), [[10, 10, 160, 1], [174, 10, 40, 6], [218, 10, 92, 1]]);
  // Tight stretch row (no extra vertical space) keeps 1px intrinsic hairline; explicit height=0 stays 0px.
  await eq(`[
    Math.round(origTightAuto.getBoundingClientRect().width),
    Math.round(origTightAuto.getBoundingClientRect().height),
    Math.round(origRowZero.getBoundingClientRect().width),
    Math.round(origRowZero.getBoundingClientRect().height)
  ]`, [160, 1, 40, 0]);
  await click('fbtn(r0, "row-stretch")');
  assert.deepEqual(await rowRects(), [[10, 10, 160, 60], [174, 10, 40, 6], [218, 10, 92, 60]]);
  // Same <hr> identities preserved; stretched auto/full paint a 1px hairline (transparent box + 100% 1px gradient), not a 60px block; fixed 40x6 stays solid.
  await eq(`[
    hrs(r0)[3] === origRowAuto,
    hrs(r0)[4] === origRowFixed,
    hrs(r0)[5] === origRowFull,
    getComputedStyle(origRowAuto).backgroundColor,
    getComputedStyle(origRowAuto).backgroundSize,
    getComputedStyle(origRowAuto).backgroundImage.includes('linear-gradient'),
    getComputedStyle(origRowFull).backgroundColor,
    getComputedStyle(origRowFull).backgroundSize,
    getComputedStyle(origRowFixed).backgroundImage,
    getComputedStyle(origRowFixed).backgroundColor !== 'rgba(0, 0, 0, 0)'
  ]`, [true, true, true, 'rgba(0, 0, 0, 0)', '100% 1px', true, 'rgba(0, 0, 0, 0)', '100% 1px', 'none', true]);
  // Verify AX tree still reports only separator roles (no extra nodes or focusability) during row stretch.
  const stretchAx = await axRoles();
  const stretchSeps = stretchAx.filter(n => n.role === 'separator' || n.role === 'splitter');
  assert.equal(stretchSeps.length, 16);
  assert(stretchSeps.every(s => s.focusable === false));
  // Toggle row back to start: returns to 1px height on same <hr> nodes.
  await click('fbtn(r0, "row-stretch")');
  assert.deepEqual(await rowRects(), [[10, 10, 160, 1], [174, 10, 40, 6], [218, 10, 92, 1]]);
  await eq('[hrs(r0)[3] === origRowAuto, hrs(r0)[4] === origRowFixed, hrs(r0)[5] === origRowFull]', [true, true, true]);

  // Color decoration works on auto hairline separator and resets cleanly.
  await click('fbtn(r0, "color")');
  await eq(`[
    getComputedStyle(origSep).color,
    getComputedStyle(origSep).backgroundColor,
    getComputedStyle(origSep).backgroundImage.includes('rgb(37, 99, 235)')
  ]`, ['rgb(37, 99, 235)', 'rgba(0, 0, 0, 0)', true]);
  await click('fbtn(r0, "color")');
  await eq(`[
    getComputedStyle(origSep).backgroundColor,
    getComputedStyle(origSep).backgroundImage.includes('rgba(128, 128, 128, 0.45)')
  ]`, ['rgba(0, 0, 0, 0)', true]);

  // Toggle parent column align -> stretch: auto hr stretches to match full width, same DOM node!
  await click('fbtn(r0, "stretch")');
  await eq('[psRev(0), hrs(r0)[0] === origSep, Math.round(origSep.getBoundingClientRect().width), Math.round(origFullSep.getBoundingClientRect().width)]',
    ['6', true, 296, 296]);
  // Fixed sizing still overrides stretch!
  await click('fbtn(r0, "size")');
  await eq('[psRev(0), hrs(r0)[0] === origSep, Math.round(origSep.getBoundingClientRect().width), Math.round(origSep.getBoundingClientRect().height), getComputedStyle(origSep).backgroundImage]',
    ['7', true, 140, 6, 'none']);
  // Toggle parent back to start, and reset size back to auto: restores start(auto) width!
  await click('fbtn(r0, "stretch")');
  await click('fbtn(r0, "size")');
  const restoredAutoW = await evaluate('origSep.getBoundingClientRect().width');
  assert.equal(restoredAutoW, startGeom.autoW);
  await eq('[psRev(0), hrs(r0)[0] === origSep, Math.round(origSep.getBoundingClientRect().height)]',
    ['9', true, 1]);

  // Same-key updates keep identical DOM nodes and handles.
  await click('fbtn(r0, "to-frac")');
  await eq('[psRev(0), psAcceptedPct(0), origProg.value, progs(r0)[0] === origProg, hrs(r0)[0] === origSep, psHandle(0, "prog") === origProgHandle, psHandle(0, "sep") === origSepHandle]',
    ['10', 42.25, 42.25, true, true, true, true]);

  // Reorder swaps progress and separator while preserving exact DOM node identities.
  const orderBefore = await evaluate('(() => { const kids = [...origProg.parentElement.parentElement.children].map(slot=>slot.firstElementChild); return [kids.indexOf(origProg), kids.indexOf(origSep)]; })()');
  assert.deepEqual(orderBefore, [1, 2]);
  await click('fbtn(r0, "reorder")');
  const orderAfter = await evaluate('(() => { const kids = [...origProg.parentElement.parentElement.children].map(slot=>slot.firstElementChild); return [kids.indexOf(origProg), kids.indexOf(origSep), progs(r0)[0] === origProg, hrs(r0)[0] === origSep]; })()');
  assert.deepEqual(orderAfter, [2, 1, true, true]);
  assert.equal(await evaluate('psRev(0)'), '11');

  // Validator refusal leaves DOM and revision intact.
  await evaluate('psPolicy(1)');
  await click('fbtn(r0, "to-full")');
  await eq('[psRev(0), psAcceptedPct(0), origProg.value, progs(r0)[0] === origProg]', ['11', 42.25, 42.25, true]);
  await evaluate('psPolicy(0)');

  // Prepare rejection (illegal Change handler on progress) must make zero DOM mutations.
  await evaluate(`
    window.muts = 0;
    window.obs = new MutationObserver(ms => window.muts += ms.length);
    obs.observe(r0, {attributes: true, childList: true, characterData: true, subtree: true});
  `);
  await click('fbtn(r0, "bad")');
  await eq('(obs.disconnect(), [muts, psRev(0), origProg.value, progs(r0)[0] === origProg, hrs(r0)[0] === origSep])',
    [0, '11', 42.25, true, true]);

  // Partial-apply failure on progress.value setter triggers full restore to accepted state (42.25, rev 11, epoch 2).
  await evaluate(`
    window.progWrites = [];
    const desc = Object.getOwnPropertyDescriptor(HTMLProgressElement.prototype, 'value');
    Object.defineProperty(origProg, 'value', {
      configurable: true,
      get() { return desc.get.call(this); },
      set(v) { desc.set.call(this, v); window.progWrites.push(v); throw Error('one-shot progress value failure'); }
    });
  `);
  await click('fbtn(r0, "to-full")');
  await eq('[progWrites, psRev(0), psEpoch(0), psAcceptedPct(0), progs(r0)[0] !== origProg, progs(r0)[0].value, progs(r0)[0].max, progs(r0)[0].hasAttribute("value"), progs(r1)[0] === peerProg]',
    [[100], '11', '2', 42.25, true, 42.25, 100, true, true]);
  // After restore, subsequent trusted click succeeds cleanly.
  await click('fbtn(r0, "to-full")');
  await eq('[psRev(0), psAcceptedPct(0), progs(r0)[0].value]', ['12', 100, 100]);

  // Close removes owned subtree without disturbing sentinel or peer mount; reopen mounts cleanly.
  await evaluate('psClose(0); psClose(0);');
  await eq('[r0.children.length, r0.firstElementChild.id, progs(r1)[0] === peerProg]', [1, 'sentinel', true]);
  await evaluate('psReopen(0)');
  await eq('[psRev(0), psAcceptedPct(0), progs(r0).length, hrs(r0).length, progs(r0)[0].value, progs(r0)[0].max, progs(r0)[0].hasAttribute("value"), progs(r0)[1].value, progs(r0)[1].hasAttribute("value")]',
    ['1', 0, 2, 8, 0, 100, true, 0, true]);
  await click('fbtn(r0, "to-frac")');
  await eq('[psRev(0), psAcceptedPct(0), progs(r0)[0].value, window.fixChanges]', ['2', 42.25, 42.25, 0]);
  await evaluate('psClose(0); psClose(1);');
  console.log('Fixture: caps, raw default-0 determinate, column+row start/full/stretch/fixed/zero/color hr geometry & hairline, reorder, validator/prepare reject, partial-apply restore, close+reopen, zero Change events. PASS');
}
