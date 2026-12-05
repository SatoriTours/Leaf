import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';

export async function checkLayoutTransactions({page,cdp,load,evaluate,click,key}) {
  const init = await cdp('Page.addScriptToEvaluateOnNewDocument',{source:`
    window.passes={tx:0,fonts:0,'leaf-root':0};
    window.fontCompletions=0;
    window.observers={start:0,stop:0};
    const observe=ResizeObserver.prototype.observe, disconnect=ResizeObserver.prototype.disconnect;
    ResizeObserver.prototype.observe=function(n){observers.start++;return observe.call(this,n)};
    ResizeObserver.prototype.disconnect=function(){observers.stop++;return disconnect.call(this)};
    document.fonts.addEventListener('loadingdone',()=>fontCompletions++);
    const append=Node.prototype.appendChild;
    Node.prototype.appendChild=function(n) {
      if (this.id in passes && n.inert && n.getAttribute('aria-hidden')==='true') passes[this.id]++;
      return append.call(this,n);
    };
  `});
  await load(pathToFileURL(page).href);
  await cdp('Page.removeScriptToEvaluateOnNewDocument',{identifier:init.identifier});
  const eq = async (expr,want) => assert.deepEqual(await evaluate(expr),want,expr);
  const type = text => cdp('Input.insertText',{text});
  await evaluate(`window.host=document.querySelector('#tx');window.field=host.querySelector('input');
    window.slot=field.parentElement;window.surface=host.firstElementChild;window.r=e=>e.getBoundingClientRect();
    window.sel=()=>[field.selectionStart,field.selectionEnd,field.selectionDirection];
    window.frames=()=>new Promise(res=>requestAnimationFrame(()=>requestAnimationFrame(res)));
    window.hit=(x)=>{const clip=document.querySelector('#clip');
      return document.elementFromPoint(r(clip).x+x,r(clip).y+10)===clip.querySelector('button')};
    window.tryMode=i=>{try{layoutMode(i);return true}catch{return false}};
  `);
  await eq('[observers.start,observers.stop]',[3,0]);  // clip + two font mounts, not tx
  await eq('[passes.tx,hit(5),hit(20),hit(63),hit(65),hit(75)]',[0,false,true,true,false,false]);
  await evaluate("document.querySelector('#clip').style.width='100px';frames()");
  await eq('[hit(68),hit(72),hit(79),hit(81)]',[true,false,false,false]);

  await click('field');await key('End','End',35);await type('😀');
  await evaluate("field.setSelectionRange(1,3,'backward');layoutMode(1);frames()");
  await eq('[field===document.activeElement,field.value,r(slot).width,r(surface).height,sel()]',
    [true,'abc😀',72,150,[1,3,'backward']]);
  await eq('[observers.start,observers.stop]',[4,0]);
  await evaluate(`layoutMode(0);window.beforeOff=passes.tx;host.style.width='180px';frames()`);
  await eq('[field===document.activeElement,r(field).width,sel(),passes.tx===beforeOff,getComputedStyle(slot).display]',
    [true,100,[1,3,'backward'],true,'contents']);
  await eq('[observers.start,observers.stop]',[4,1]);
  for (const type of ['keyDown','keyUp'])
    await cdp('Input.dispatchKeyEvent',{type,key:'z',code:'KeyZ',windowsVirtualKeyCode:90,modifiers:2});
  await eq('field.value','abc');
  await key('End','End',35);
  await cdp('Input.imeSetComposition',{text:'草',selectionStart:1,selectionEnd:1});
  await evaluate('layoutMode(1);layoutMode(0)');
  await eq('[field===document.activeElement,field.value]',[true,'abc草']);
  await cdp('Input.imeSetComposition',{text:'候補',selectionStart:2,selectionEnd:2});
  await eq('field.value','abc候補');
  await type('确');await key('End','End',35);await type('!');
  await eq('field.value','abc确!');

  await evaluate(`layoutMode(1);window.accepted=layoutState();
    window.mutations=new MutationObserver(()=>{});
    mutations.observe(surface,{childList:true,attributes:true,characterData:true,subtree:true});`);
  await eq('[tryMode(2),mutations.takeRecords().length,layoutState()===accepted,r(slot).width]',
    [false,0,true,72]);
  await evaluate(`window.originalRect=Element.prototype.getBoundingClientRect;window.privateReads=0;
    Element.prototype.getBoundingClientRect=function() {
      if (this.getRootNode() instanceof ShadowRoot) {
        const rack=this.getRootNode().host;
        if (rack.inert && rack.shadowRoot===null && rack.getAttribute('aria-hidden')==='true') privateReads++;
        throw Error('deny private DOM measurement');
      } return originalRect.call(this);
    };`);
  await eq("[tryMode(3),privateReads>0,mutations.takeRecords().length,layoutState()===accepted,r(slot).width,host.querySelector('[inert]')===null]",
    [false,true,0,true,72,true]);
  await evaluate('Element.prototype.getBoundingClientRect=originalRect;mutations.disconnect()');
  await evaluate(`window.wrote=[];const set=slot.style.setProperty;
    slot.style.setProperty=function(k,v,p) {
      set.call(this,k,v,p);
      if(k==='width'&&parseFloat(v)===32) {wrote.push(r(slot).width);throw Error('after actual width write')}
    };`);
  await eq("[tryMode(3),wrote,layoutState().split('/')[0]===accepted.split('/')[0],layoutState()!==accepted,slot.isConnected]",
    [false,[32],true,true,false]);
  await evaluate("window.restored=host.querySelector('input')");
  await eq('[r(restored.parentElement).width,restored.value]',[72,'abc确!']);
  await evaluate('layoutMode(3);frames()');
  await eq('r(restored.parentElement).width',32);
  // Resize projection fails after a real write: accept neither new geometry
  // nor a new business revision, and restore on the original DOM node.
  await evaluate(`window.accepted=layoutState();window.projected=surface.firstElementChild;
    window.wrote=[];const applyWidth=projected.style.setProperty;
    projected.style.setProperty=function(k,v,p) {
      applyWidth.call(this,k,v,p);
      if(k==='width'&&parseFloat(v)===120) {wrote.push(r(projected).width);throw Error('after resize width write')}
    };host.style.width='120px';frames();`);
  await eq('[wrote,r(projected).width,projected===surface.firstElementChild,layoutState()===accepted,layoutFaulted()]',
    [[120],180,true,true,true]);
  await evaluate('closeLayout()');
  await eq('host.childElementCount',0);
  console.log('Layout transactions: ancestor/padding clipping, last-bound Undo/preedit, prepare zero visible writes, apply/rebind and resize rollback');

  await evaluate(`window.hosts=[document.querySelector('#fonts'),document.querySelector('#leaf-root')];
    window.labels=hosts.map(h=>h.querySelector('span'));window.buttons=hosts.map(h=>h.querySelector('button'));
    window.fontWidths=()=>labels.map(n=>r(n.parentElement).width);
    window.fontPasses=()=>[passes.fonts,passes['leaf-root']];
    window.natural=(el)=>{
      const copy=document.createElement(el.localName),wrap=document.createElement('div');
      copy.textContent=el.textContent;
      wrap.style.cssText='position:fixed;visibility:hidden;width:270px;font:'+getComputedStyle(el.parentElement).font;
      copy.style.cssText='display:block;box-sizing:border-box;width:fit-content';
      wrap.append(copy);document.body.append(wrap);const width=r(copy).width;wrap.remove();return width;
    };
    window.counters=fontsState();frames()`);
  const fallback = await evaluate('fontWidths()');
  await eq('fontPasses()',[1,1]);
  await eq(`hosts.map(h=>[...h.querySelectorAll('span')].slice(-2).map(n=>[r(n).width,r(n).height]))`,
    [[[30,24],[40,20]],[[30,24],[40,20]]]);
  await evaluate(`window.silent=new FontFace('LeafSilent','local("Liberation Mono")');
    silent.load().then(()=>{document.fonts.add(silent);return frames()});`);
  await eq('[fontPasses(),fontCompletions,fontWidths()]',[[1,1],0,fallback]);
  const installed = await evaluate('natural(labels[0])');
  assert(installed > fallback[0]+20,'local monospace should change actual Chromium metrics');
  await evaluate('invalidateFonts(0);invalidateFonts(0);invalidateFonts(0);frames()');
  await eq('[fontPasses(),fontWidths()]',[[2,1],[installed,fallback[1]]]);
  await evaluate('invalidateFonts(1);frames()');
  await eq('[fontPasses(),fontWidths()]',[[2,2],[installed,installed]]);
  const ua = await evaluate('getComputedStyle(buttons[0]).fontSize');
  await evaluate('hosts[0].style.fontSize="24.25px";frames()');
  await eq('[fontPasses(),fontsState()===counters,getComputedStyle(buttons[0]).fontSize]',[[3,2],true,ua]);
  await eq('fontWidths()[0]===natural(labels[0])',true);

  // An unloaded face added first and requested by real layout uses the
  // ordinary automatic FontFaceSet completion path on both mounts.
  await evaluate(`document.fonts.add(new FontFace('LeafAutomatic','local("Liberation Mono")'));
    for(const h of hosts)h.style.fontFamily='LeafAutomatic, Arial';
    getComputedStyle(labels[0]).fontSize;document.body.offsetWidth;
    document.fonts.ready.then(frames);`);
  await eq('[fontCompletions>0,labels.every((e,i)=>fontWidths()[i]===natural(e)),fontsState()===counters]',
    [true,true,true]);

  const quiet = await evaluate('fontPasses()');
  await evaluate('new Promise(r=>setTimeout(r,120))');
  await eq('fontPasses()',quiet);
  await evaluate(`window.queued=[];const real=queueMicrotask;
    window.queueMicrotask=cb=>queued.push(cb);
    invalidateFonts(0);invalidateFonts(0);invalidateFonts(1);
    window.queueMicrotask=real;closeFonts(0);closeFonts(1);
    window.lateWrites=0;const writeStyle=CSSStyleDeclaration.prototype.setProperty;
    CSSStyleDeclaration.prototype.setProperty=function(...args){lateWrites++;return writeStyle.apply(this,args)};
    try {for(const f of queued)f()} finally {CSSStyleDeclaration.prototype.setProperty=writeStyle;}`);
  await eq('[queued.length,lateWrites,fontPasses(),hosts.map(h=>h.childElementCount)]',[2,0,quiet,[0,0]]);
  console.log('Font layout: silent FontFace, independent DomMount and WebProjectHost notifications, coalescing, automatic load, no idle or closed work');
}
