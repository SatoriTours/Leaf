// Browser input only via CDP. JS reads accepted state, selects ranges and
// injects failures into the test page; it does not simulate accepted typing.
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import {writeFileSync} from 'node:fs';
export async function checkEdit({page,test,png,cdp,load,evaluate,click,key}) {
  const type=text=>cdp('Input.insertText',{text});
  const ime=(text)=>cdp('Input.imeSetComposition',{text,selectionStart:text.length,selectionEnd:text.length});
  const release=()=>cdp('Input.dispatchKeyEvent',{type:'keyUp',key:'Enter',code:'Enter',windowsVirtualKeyCode:13});
  const turn=()=>evaluate('new Promise(r=>setTimeout(r,10))');
  const eq=async(expr,value)=>assert.deepEqual(await evaluate(expr),value,expr);
  await load(pathToFileURL(page).href);
  await evaluate(`window.bodyEdit=document.querySelector('textarea');window.add=document.querySelector('button');
    window.group=bodyEdit.parentElement.parentElement;window.trust=[];bodyEdit.addEventListener('input',e=>trust.push(e.isTrusted));`);
  await eq('[bodyEdit.value,bodyEdit.textContent,group.children[2].firstElementChild.textContent,bodyEdit.clientHeight>40]',
    ['第一行😀\n第二行','','多文件应用 · 资源随发布包迁移\n',true]);
  await click('bodyEdit');await key('End','End',35);
  await evaluate('bodyEdit.setSelectionRange(bodyEdit.value.length,bodyEdit.value.length)');
  await key('Enter','Enter',13);await type('验证😀');
  await eq('[document.activeElement===bodyEdit,bodyEdit.value,bodyEdit.selectionStart,trust]',
    [true,'第一行😀\n第二行\n验证😀',14,[true,true]]);
  await click('add');await click('add');
  await eq('[group.children[1].firstElementChild.textContent,bodyEdit===document.querySelector("textarea"),bodyEdit.value]',
    ['Count: 2',true,'第一行😀\n第二行\n验证😀']);
  writeFileSync(png,Buffer.from((await cdp('Page.captureScreenshot',{format:'png'})).data,'base64'));
  console.log('Public project: asset, native textarea, trusted Enter + emoji; same element/value after Add twice.');
  await load(pathToFileURL(test).href);
  await evaluate(`checkEditCaps();window.a=document.querySelector('textarea');window.s=document.querySelector('input');
    window.locked=document.querySelectorAll('input')[1];window.trace=[];window.setter=[];
    for(const name of ['compositionstart','compositionupdate','compositionend','input','beforeinput','keydown','keyup'])
      document.addEventListener(name,e=>trace.push([name,e.inputType||'',e.target.value,e.isComposing||false,e.isTrusted]));
    const prop=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value');
    Object.defineProperty(a,'value',{get(){return prop.get.call(this)},set(x){setter.push(x);prop.set.call(this,x)}});`);
  await eq('[a.value,acceptedEdit(),a.placeholder,s.placeholder,locked.disabled,edits()]',
    ['a😀\nb','a😀\r\nb','多行提示','单行提示',true,0]);
  await click('locked');await eq('document.activeElement===locked',false);
  await type('blocked');await eq('[locked.value,edits()]',['locked',0]);
  await click('a');await evaluate('a.setSelectionRange(1,3,"backward")');
  await type('新😀');
  await eq('[edits(),acceptedEdit(),a===document.activeElement,a.selectionStart,setter]',
    [1,'a新😀\nb',true,4,[]]);
  // Use native undo rather than assigning a value in JavaScript.
  await cdp('Input.dispatchKeyEvent',{type:'rawKeyDown',key:'z',code:'KeyZ',windowsVirtualKeyCode:90,modifiers:2});
  await cdp('Input.dispatchKeyEvent',{type:'keyUp',key:'z',code:'KeyZ',windowsVirtualKeyCode:90,modifiers:2});
  await eq('[edits(),acceptedEdit(),a.value,setter]',[2,'a😀\nb','a😀\nb',[]]);
  await evaluate('a.setSelectionRange(1,3,"backward");externalEdit("a😀ZZ\\r\\nend")');
  await eq('[a.value,a.selectionStart,a.selectionEnd,a.selectionDirection,acceptedEdit()]',
    ['a😀ZZ\nend',1,3,'backward','a😀ZZ\r\nend']);
  const replace=async(v)=>{await evaluate('a.select()');await type(v)};
  for(const val of ['ignore','throw','invalid','validator']) {
    const rev=await evaluate('editRevision()'), n=await evaluate('edits()');
    if(val==='validator')await evaluate('rejectingEdit(true)');
    await replace(val);
    await eq('[edits(),lastChange(),editRevision(),a.value,a===document.activeElement]',
      [n+1,val,rev,'a😀ZZ\nend',true]);
    await evaluate('rejectingEdit(false)');
  }
  console.log('Undo retained; backward UTF16 range survived external CRLF replacement. No-op/throw/mode flip/validator all settled to accepted value.');
  // A withdrawal can leave a mutated buffer even when it wasn't an edit to
  // publish. Neither the whole value nor the untrusted end identifies it.
  await evaluate(`window.btn=n=>[...document.querySelectorAll('button')].find(b=>b.textContent===n);
    btn('model').addEventListener('mousedown',e=>e.preventDefault());
    a.setSelectionRange(0,a.value.length,'backward')`);
  let base=await evaluate('[edits(),Number(editRevision())]');
  await ime('临时🧪');await ime('');
  await evaluate('configureExternal("较新的值🧪")');await click('btn("model")');
  await eq('[acceptedEdit(),edits(),document.activeElement===a]', ['较新的值🧪',base[0],true]);
  await click('btn("other")');
  await eq('[a.value,acceptedEdit(),edits(),otherActions(),Number(editRevision())]',
    ['较新的值🧪','较新的值🧪',base[0],1,base[1]+2]);
  await click('a');await evaluate('a.setSelectionRange(1,3,"backward")');
  await ime('草稿');await ime('');
  const range=await evaluate('[a.selectionStart,a.selectionEnd,a.selectionDirection]');
  await release();
  await eq('[a.selectionStart,a.selectionEnd,a.selectionDirection]',range);
  await eq('[a.value,edits()]',['较新的值🧪',base[0]]);
  // Nonempty but older buffered input also cannot undo a later model.
  await evaluate('a.select()');await ime('旧');await type('旧确认');
  await evaluate('configureExternal("更新")');await click('btn("model")');await click('btn("other")');
  await eq('[acceptedEdit(),a.value,edits()]',['更新','更新',base[0]]);
  await click('a');await evaluate('a.select()');await key('Backspace','Backspace',8);
  await eq('[acceptedEdit(),a.value,edits()]',['','',base[0]+1]);
  await type('继续');await eq('[acceptedEdit(),edits()]',['继续',base[0]+2]);
  await evaluate('a.select()');await ime('暂');await ime('');
  await evaluate('configureExternal("fresh")');await click('btn("model")');await type('!');
  await eq('[a.value,acceptedEdit(),edits()]',['!fresh','!fresh',base[0]+3]);
  await evaluate('a.select()');await ime('多行');await type('成');await key('Enter','Enter',13);
  await eq('[a.value,acceptedEdit(),edits(),submissions()]',['成\n','成\n',base[0]+5,0]);
  await click('s');await type('ok');await key('Enter','Enter',13);await eq('[submissions(),submittedValue()]',[1,'ok']);
  await evaluate('trace.length=0');await ime('拼');await ime('拼😀');await key('Enter','Enter',13);
  // CDP dispatchKeyEvent alone need not act like an OS IME confirmation.
  // Commit via the browser IME API, then allow its terminal events to finish.
  await type('拼😀');await turn();await eq('submissions()',1);
  await key('Enter','Enter',13);
  await eq('[submissions(),submittedValue(),atSubmit(),singleEdits()]',[2,'ok拼😀','ok拼😀',2]);
  await eq('trace.filter(x=>x[0]==="keydown"||x[0]==="keyup").map(x=>[x[0],x[3],x[4]])',
    [['keydown',true,true],['keyup',true,true],['keydown',false,true],['keyup',false,true]]);
  // Contrast: confirmation down is composing; its up arrives after commit.
  await ime('候');
  await cdp('Input.dispatchKeyEvent',{type:'keyDown',key:'Enter',code:'Enter',windowsVirtualKeyCode:13,text:'\r'});
  await type('确🧪');await release();await turn();await eq('submissions()',2);
  await key('Enter','Enter',13);
  await eq('[submissions(),submittedValue(),atSubmit()]',[3,'ok拼😀确🧪','ok拼😀确🧪']);
  // A Change that is declined must settle BEFORE the ordinary Submit samples
  // the field. Merely enqueuing both snapshots on keydown would submit DENY.
  await evaluate('s.select()');await ime('D');await key('Enter','Enter',13);
  await type('DENY');await key('Enter','Enter',13);
  await eq('[submissions(),submittedValue(),atSubmit(),s.value]',
    [4,'ok拼😀确🧪','ok拼😀确🧪','ok拼😀确🧪']);
  await click('a');await evaluate('a.select()');
  let n=await evaluate('edits()');
  await ime('暂');await ime('暂😀');
  await evaluate("a.dispatchEvent(new CompositionEvent('compositionend',{bubbles:true,data:'fake'}))");
  await turn();await eq('edits()',n);
  await evaluate('rejectReset();externalEdit("external")');
  await eq('[a.value,acceptedEdit()]',['暂😀','external']);
  await type('确认😀');await turn();
  if(await evaluate('trace.at(-1)[0]==="compositionend" && !trace.at(-1)[4]')){
    await eq('[edits(),acceptedEdit()]',[n,'external']);
    console.log('Untrusted end alone cannot publish the composing draft; confirmation key-up follows.');
  }
  await release();await turn();

  await eq('[edits(),acceptedEdit(),a.value,a===document.activeElement,lastPhase()]',[n+1,'确认😀','确认😀',true,'compositionEnd']);
  await evaluate('rejectingEdit(true);a.select()');
  await ime('草');await type('拒绝');await click('s');await turn();
  await eq('[edits(),acceptedEdit(),a.value]',[n+2,'确认😀','确认😀']);
  console.log('Trusted IME trace',JSON.stringify(await evaluate('trace.filter(x=>x[0].startsWith("composition") || x[3])')));
  await evaluate('rejectingEdit(false)');
  // An untrusted notification is deliberately ignored (negative test only).
  await evaluate('a.dispatchEvent(new InputEvent("input",{bubbles:true}))');
  await eq('edits()',n+2);
  const writes=await evaluate('setter.length');
  await evaluate('window.q=queueMicrotask;window.queueMicrotask=cb=>window.batch=cb');
  await replace('queued');await type('!');
  await evaluate('window.queueMicrotask=q;batch()');
  await eq('[acceptedEdit(),a.value,setter.length]',['queued!','queued!',writes]);
  await evaluate('a.setSelectionRange(a.value.length,a.value.length)');
  n=await evaluate('edits()');await ime('暂');
  await evaluate('externalEdit("after-cancel")');
  await ime('');await release();await turn();
  await eq('[edits(),acceptedEdit(),a.value,a===document.activeElement]',[n,'after-cancel','after-cancel',true]);
  const gen=await evaluate('editGeneration()');
  await evaluate(`window.old=a;window.priorTask=queueMicrotask;window.queueMicrotask=cb=>window.held=cb;
    const p=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'placeholder');
    Object.defineProperty(a,'placeholder',{get(){return p.get.call(this)},set(x){p.set.call(this,x);throw Error('after hint write')}});`);
  await replace('boom');await evaluate('captureEdit();window.queueMicrotask=priorTask;held();staleEdit()');
  await eq('[old.placeholder,document.querySelector("textarea").value,old.isConnected,editGeneration()!=='+JSON.stringify(gen)+']',
    ['boom','after-cancel',false,true]);
  n=await evaluate('edits()');
  await evaluate('document.querySelector("#parking").appendChild(old)');await click('old');await type('late');
  await eq('edits()',n);
  await evaluate('a=document.querySelector("#other textarea");otherKey()');
  await eq('[a.isConnected,document.querySelector("#other input").value]',[false,'after-cancel']);
  await evaluate('window.newField=document.querySelector("#other input");closeEdit();closeEdit();document.querySelector("#parking").appendChild(newField)');
  await click('newField');await type('late');await eq('edits()',n);
  await load(pathToFileURL(test).href);
  await evaluate('window.a=document.querySelector("textarea")');await click('a');
  await evaluate('a.setSelectionRange(a.value.length,a.value.length)');
  await ime('甲');await evaluate(`window.attempts=0;externalEdit("deferred");
    const p=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,"value");
    Object.defineProperty(a,"value",{get(){return p.get.call(this)},set(){attempts++;throw Error("deferred setter rejected")}})`);
  await ime('');await release();await turn();await eq('[attempts,editFaulted()]',[1,true]);
  await evaluate('closeEdit()');
  console.log('Single-line submit, IME no extra submit, rejected confirmation, accepted restore, old epoch/binding/listeners, new key and close PASS.');
}
