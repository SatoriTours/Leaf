import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';

export async function checkBooleans({page,test,png,cdp,load,evaluate,click,key}) {
  const eq=async(expr,x)=>assert.deepEqual(await evaluate(expr),x,expr);
  const changeListeners=async(el)=>{
    const objectId=await evaluate(el,false);
    return (await cdp('DOMDebugger.getEventListeners',{objectId})).listeners.filter(l=>l.type==='change').length;
  };
  const ax=async()=> (await cdp('Accessibility.getFullAXTree')).nodes.filter(n=>['checkbox','switch'].includes(n.role.value))
    .map(n=>[n.role.value,n.name.value,n.properties.find(p=>p.name==='checked')?.value.value,
      n.properties.find(p=>p.name==='disabled')?.value.value??false]);
  await cdp('Network.enable');await cdp('Network.setBlockedURLs',{urls:['http://*','https://*','ws://*','wss://*']});
  await load(pathToFileURL(page).href);
  const publicAX=(a,b)=>[['checkbox','同意 <b>条款</b>',String(a),false],['switch','通知',String(b),false],['checkbox','锁定','true',true]];
  const initialAX=await ax();
  assert.deepEqual(initialAX,publicAX(false,true));
  console.log("Public AX:",JSON.stringify(initialAX));
  await evaluate(`window.fields=[...document.querySelectorAll('#leaf-root input')];window.lab=i=>fields[i].labels[0];
    window.count=()=>[...document.querySelectorAll('#leaf-root span')].find(n=>n.textContent.startsWith('Count:')).textContent;
    window.trust=[];document.addEventListener('change',e=>trust.push(e.isTrusted));`);
  await eq('[fields.map(f=>f.type),lab(0).querySelector("b")===null,document.body.innerText.includes("多文件应用 · 资源随发布包迁移")]',[['checkbox','checkbox','checkbox'],true,true]);
  await click('lab(0).lastChild');await eq('[count(),fields[0]===document.activeElement]', ['Count: 1',true]);
  await key('Tab','Tab',9);await eq('document.activeElement===fields[1]',true);await key(' ','Space',32);
  assert.deepEqual(await ax(),publicAX(true,false));
  await click('fields[0]');await click('lab(2).lastChild');
  await eq('[count(),trust,fields.every((f,i)=>f===document.querySelectorAll("input")[i])]', ['Count: 3',[true,true,true],true]);
  assert.deepEqual(await ax(),publicAX(false,false));
  await click('lab(1).lastChild');await eq('count()','Count: 4');
  await click('fields[1]');await eq('count()','Count: 5');
  await click('fields[0]');await key(' ','Space',32);await eq('count()','Count: 7');
  await key('Tab','Tab',9);await key('Tab','Tab',9);await eq('document.activeElement.textContent','Add');
  await click('lab(1).lastChild');
  await eq('[count(),trust.length,trust.every(Boolean)]',['Count: 8',8,true]);
  assert.deepEqual(await ax(),publicAX(false,true));
  writeFileSync(png,Buffer.from((await cdp('Page.captureScreenshot',{format:'png'})).data,'base64'));
  console.log('Public file: AX checkbox/switch, names, checked/disabled, native label click, Tab/Space and input click: eight trusted changes, Count 0→8; disabled skipped.');
  await load(pathToFileURL(test).href);
  await evaluate(`checkBoolCaps();window.f=(i,n=0)=>document.querySelector((i?'#other':'#leaf-root')+(n?' input[role=switch]':' input:not([role])'));
    window.l=(i,n=0)=>f(i,n).labels[0];window.orig=f(0);window.peer=f(1);
    window.btn=n=>[...document.querySelectorAll('#leaf-root button')].find(b=>b.textContent===n);
    window.writes=[];const d=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'checked');
    Object.defineProperty(orig,'checked',{get(){return d.get.call(this)},set(v){writes.push(v);d.set.call(this,v)}});
    window.hold=()=>{window.saved=window.queueMicrotask;window.queueMicrotask=cb=>window.pending=cb};
    window.drain=()=>{window.queueMicrotask=saved;pending()};`);
  const initial=[['checkbox','选择','false',false],['switch','','false',false]];
  assert.deepEqual(await ax(),[...initial,...initial]);
  await eq('[orig!==peer,l(0)!==l(1),l(0).control===orig,l(1).control===peer]',[true,true,true,true]);
  await evaluate(`orig.click();l(0).click();l(0).lastChild.click();
    orig.dispatchEvent(new MouseEvent('click',{bubbles:true}));orig.dispatchEvent(new Event('change',{bubbles:true}));`);
  await eq('[orig.checked,accepted(0),facts(0),rev(0)]',[false,false,'','1']);
  // Cancellation can happen after the control's listener. A later script
  // activation whose click is stopped by the page still produces trusted change.
  await evaluate("l(0).addEventListener('click',e=>e.preventDefault(),{once:true})");
  await click('orig');
  await evaluate("l(0).addEventListener('click',e=>e.stopPropagation(),{capture:true,once:true});orig.click()");
  await eq('[orig.checked,accepted(0),facts(0),rev(0)]',[false,false,'','1']);
  await evaluate("l(0).addEventListener('change',e=>e.stopPropagation(),{capture:true,once:true})");
  await click('orig');await eq('[orig.checked,accepted(0),facts(0)]',[true,false,'']);
  await evaluate("l(0).addEventListener('click',e=>e.stopPropagation(),{capture:true,once:true});orig.click()");
  await eq('[orig.checked,accepted(0),facts(0)]',[false,false,'']);
  await evaluate('writes.length=0;hold()');await click('orig');await click('orig');
  await eq('[orig.checked,accepted(0),facts(0),rev(0)]',[false,false,'','1']);
  await evaluate('drain()');
  await eq('[orig.checked,accepted(0),facts(0),rev(0),writes,document.activeElement===orig]',[false,false,'10','3',[],true]);
  await click('l(1).lastChild');await eq('[facts(1),peer.checked,orig.checked,f(1)===peer,peer===document.activeElement,l(1).parentElement.previousElementSibling.firstElementChild===l(1,1)]', ['1',true,false,true,true,true]);
  await click('f(0,1)');await eq('[f(0,1).checked,facts(0)]',[false,'10']);
  for(const p of [1,2,3]){
    const prev=await evaluate('facts(0)');
    await evaluate('strategy('+p+')');await click('orig');
    await eq('[orig.checked,orig===document.activeElement,accepted(0),rev(0),facts(0)]',[false,true,false,'3',prev+'1']);
  }
  await evaluate('strategy(0)');const before=await evaluate('facts(0)');
  await click('btn("model")');
  await eq('[orig.checked,accepted(0),l(0).textContent,l(0).querySelector("i"),facts(0)]',[true,true,'已选 <i>字面</i>',null,before]);
  assert.deepEqual((await ax())[0],['checkbox','已选 <i>字面</i>','true',false]);
  await click('btn("lock")');await click('l(0).lastChild');
  await eq('[orig.disabled,orig.checked,facts(0),f(0)===orig]',[true,true,before,true]);
  assert.deepEqual((await ax()).slice(0,2),[['checkbox','已选 <i>字面</i>','true',true],['switch','','false',true]]);await click('btn("lock")');
  await evaluate(`window.oldLabel=l(0);const cap=oldLabel.lastChild,desc=Object.getOwnPropertyDescriptor(Node.prototype,'textContent');
    Object.defineProperty(cap,'textContent',{get(){return desc.get.call(this)},set(x){desc.set.call(this,x);throw Error('after caption setter')}});
    hold()`);
  const revision=await evaluate('rev(0)');await click('orig');
  console.log('Captured before partial apply:',await evaluate('captureBool()'));
  await evaluate('drain();staleBool()');
  await eq('[f(0)!==orig,f(0).checked,accepted(0),rev(0),epoch(),f(0)===document.activeElement,f(1)===peer]',[true,true,true,revision,'2',true,true]);
  assert.equal(await changeListeners("orig"),0);assert.equal(await changeListeners("f(0)"),1);
  await evaluate('document.querySelector("#parking").append(oldLabel)');await click('orig');
  await eq('[facts(0),f(0).checked]',[before+'0',true]);
  await click('f(0)');await eq('[accepted(0),f(0).checked,facts(0)]',[false,false,before+'00']);
  await evaluate('window.retired=l(0);hold()');await click('f(0)');
  await evaluate('closeBool(0);closeBool(0);drain();document.querySelector("#parking").append(retired)');
  assert.equal(await changeListeners('retired.querySelector("input")'),0);
  await click('retired.querySelector("input")');await eq('[facts(0),f(1)===peer,peer.checked,document.querySelector("#sentinel")!==null]',[before+'00',true,true,true]);
  await click('peer');await eq('[facts(1),accepted(1)]',['10',false]);
  // A different, accepted model update occurs while two real changes await
  // delivery. Neither the first settlement nor the model update may overwrite
  // the second native observation; the last no-op settles to the newer model.
  await evaluate('strategy(1);hold()');await click('peer');await click('peer');
  await evaluate('modelAction(1)');
  await eq('[accepted(1),peer.checked,facts(1)]',[true,false,'10']);
  await evaluate('drain()');
  await eq('[accepted(1),peer.checked,facts(1),peer===document.activeElement]',[true,true,'1010',true]);
  await evaluate(`const prop=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'checked');
    Object.defineProperty(peer,'checked',{get(){return prop.get.call(this)},set(v){prop.set.call(this,v);throw Error('restore failed')}});
    peer.dispatchEvent(new MouseEvent('click',{bubbles:true}));`);
  await eq('[boolFaulted(1),peer.checked,accepted(1),facts(1)]',[true,true,true,'1010']);
  await evaluate('closeBool(1)');
  console.log('Two mounts, empty/literal/updated names, two queued observations with no setter, external model, handler/validator refusal, restore/retry, stale generation/binding and close: PASS.');
}
