import assert from 'node:assert/strict';
import {writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {checkLayoutTransactions} from './web_layout_transaction.mjs';

const screenshot = async (cdp,png) =>
  writeFileSync(png,Buffer.from((await cdp('Page.captureScreenshot',{format:'png'})).data,'base64'));

export async function checkLayout(mode, browser) {
  if (mode === '--layout-transaction') return checkLayoutTransactions(browser);
  const {page,test,png,cdp,load,evaluate,click,key} = browser;
  await load(pathToFileURL(page).href);
  await evaluate(`window.host=document.querySelector('#leaf-root');
    window.rect=n=>n.getBoundingClientRect();window.width=n=>rect(n).width;
    window.frames=()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
    window.resize=w=>{host.style.width=w+'px';return frames()};`);
  if (mode === '--layout-reference') {
    await evaluate(`window.text=host.querySelector('span');window.button=host.querySelector('button');
      // Use separate, ordinary DOM leaves. The resulting samples are passed
      // only to a native Nim reference process, never back into the app.
      window.measure=(el,w)=>{
        const ruler=document.createElement('div'),copy=document.createElement(el.localName);
        copy.textContent=el.textContent;
        ruler.style.cssText='position:fixed;visibility:hidden;width:'+w+'px';
        copy.style.cssText='box-sizing:border-box;display:block;width:fit-content;max-width:'+w+'px';
        ruler.append(copy);document.body.append(ruler);
        const r=rect(copy);ruler.remove();return [r.width,r.height];
      };
      window.sample=(w)=>{
        const pref=measure(text,w)[0],rowWidth=2*pref;
        const constraints=new Set([w,rowWidth,measure(text,rowWidth)[0],measure(button,w)[0]]);
        const boxes=[...host.querySelectorAll('[data-leaf-slot]')].map(rect);
        return {w,short:text.textContent==='hi',
          measures:{text:[...constraints].map(c=>[c,...measure(text,c)]),
                    button:[...constraints].map(c=>[c,...measure(button,c)])},
          boxes:boxes.map(b=>[b.x-boxes[0].x,b.y-boxes[0].y,b.width,b.height])};
      };`);
    const long100 = await evaluate('sample(100)');
    await screenshot(cdp,png.replace(/\.png$/,'-long.png'));
    await evaluate('resize(80)');
    const long80 = await evaluate('sample(80)');
    await click('button');
    const short80 = await evaluate('sample(80)');
    assert.deepEqual([long100.boxes[1][2],long80.boxes[1][2]],[200,160]);
    assert.equal(short80.short,true);
    assert(short80.boxes[1][2] < long80.boxes[1][2]);
    assert(short80.boxes[1][3] < long80.boxes[1][3]);
    writeFileSync(test,JSON.stringify([long100,long80,short80]));
    await screenshot(cdp,png);
    console.log('Public preferred/allocated:',[long100,long80,short80].map(c=>c.boxes[1].slice(2).join('×')).join(' → '),
      '; recorded five boxes per case');
    return;
  }
  const eq = async (expr,want) => assert.deepEqual(await evaluate(expr),want,expr);
  const type = text => cdp('Input.insertText',{text});
  await evaluate(`window.field=host.querySelector('input:not([type=checkbox])');
    window.button=host.querySelector('button');window.slot=field.parentElement;
    window.label=host.querySelector('label');window.check=label.control;
    window.progress=host.querySelector('progress');window.hrs=[...host.querySelectorAll('hr')];
    window.txt=x=>[...host.querySelectorAll('span')].find(n=>n.textContent.startsWith(x));
    window.changed=[];window.valueWrites=[];
    field.addEventListener('input',e=>changed.push(e.isTrusted));
    const value=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value');
    Object.defineProperty(field,'value',{get(){return value.get.call(this)},set(v){valueWrites.push(v);value.set.call(this,v)}});
    window.edge=()=>({x:rect(slot).right+1,y:rect(slot).top+12});
    window.neighbor=()=>document.elementFromPoint(edge().x,edge().y)===button;
    window.sel=()=>[field.selectionStart,field.selectionEnd,field.selectionDirection];
    window.hrGeometry=()=>hrs.map(n=>[rect(n).height,getComputedStyle(n).backgroundSize]);
  `);
  const roles = async () => (await cdp('Accessibility.getFullAXTree')).nodes.filter(n=>!n.ignored);
  const nativeAx = async (expr,role) => {
    const {node} = await cdp('DOM.describeNode',{objectId:await evaluate(expr,false)});
    const ax = (await roles()).filter(n=>n.role.value===role);
    assert(ax.some(n=>n.backendDOMNodeId===node.backendNodeId),expr+' must own native '+role+' AX node');
    return ax;
  };
  await eq('[width(slot),field.value,txt("Count:").textContent]',[160,'Leaf','Count: 0']);
  await eq('[progress.tagName,progress.value,progress.max,width(progress)>0,rect(progress).height>0,hrs.map(n=>n.tagName)]',
    ['PROGRESS',0,100,true,true,['HR','HR']]);
  assert(await evaluate('width(hrs[0]) > 24 && width(hrs[0]) < width(host)'));
  const hairlineWidth = await evaluate('width(hrs[0])');
  await eq('hrGeometry()',[[1,'100% 1px'],[6,'auto']]);
  assert.equal((await nativeAx('progress','progressbar'))[0].value.value,0);
  await nativeAx('hrs[0]','separator');await nativeAx('hrs[1]','separator');
  await click('field');await key('End','End',35);await type('!');
  await eq('[width(slot),field.value,document.activeElement===field,field.selectionStart,neighbor(),txt("编辑：").textContent]',
    [1,'Leaf!',true,5,true,'编辑：Leaf!']);
  await eq('hrGeometry()',[[36,'100% 1px'],[6,'auto']]);
  await type('?');
  await eq('[width(slot),document.activeElement===field,field.value]',[100,true,'Leaf!?']);
  await eq('hrGeometry()',[[1,'100% 1px'],[6,'auto']]);
  await click('button');
  await eq('[width(slot),txt("Count:").textContent]',[160,'Count: 1']);
  await click('label.lastChild');await eq('[check.checked,label.control===check,check===document.activeElement]',[true,true,true]);
  await key(' ','Space',32);await eq('check.checked',false);
  assert.equal((await nativeAx('check','checkbox'))[0].name.value,'同意 <条款>');
  await click('field');await key('End','End',35);
  for (const type of ['keyDown','keyUp'])
    await cdp('Input.dispatchKeyEvent',{type,key:'ArrowLeft',code:'ArrowLeft',windowsVirtualKeyCode:37,modifiers:8});
  await eq('sel()',[5,6,'backward']);
  const before = await evaluate("rect(txt('Wrap')).height");
  await evaluate('resize(140)');
  await eq("[width(txt('甲').parentElement),width(txt('乙').parentElement),document.activeElement===field,sel()]",[68,48,true,[5,6,'backward']]);
  assert(await evaluate("rect(txt('Wrap')).height") > before);
  await type('好');
  await eq('[field.value,txt("编辑：").textContent,valueWrites,changed.every(Boolean)]',['Leaf!好','编辑：Leaf!好',[],true]);
  await screenshot(cdp,png.replace(/\.png$/,'-narrow.png'));
  await evaluate('resize(380)');
  await key('End','End',35);await type('!');await eq('[width(slot),neighbor()]',[1,true]);
  const point=await evaluate('edge()');
  for (const type of ['mousePressed','mouseReleased'])
    await cdp('Input.dispatchMouseEvent',{type,button:'left',clickCount:1,...point});
  await eq('[width(slot),document.activeElement===button,txt("Count:").textContent]',[100,true,'Count: 2']);
  await click('field');await key('End','End',35);await type('继续');
  await eq('[document.activeElement===field,field.value,txt("编辑：").textContent,valueWrites]',[true,'Leaf!好!继续','编辑：Leaf!好!继续',[]]);
  await eq('[progress===host.querySelector("progress"),progress.value,hrs.every((n,i)=>n===host.querySelectorAll("hr")[i]),width(hrs[0])]',
    [true,37.5,true,hairlineWidth]);
  assert.equal((await nativeAx('progress','progressbar'))[0].value.value,37.5);
  assert.equal((await nativeAx('hrs[0]','separator')).length,2);
  const asset = (await evaluate('host.innerText')).includes('多文件应用 · 资源随发布包迁移');
  assert(asset,'real project asset should be rendered');
  await screenshot(cdp,png);
  console.log('Public controls: 1px slot and adjacent trusted click; resize/wrap/selection; native progress & hr geometry, AX and identity');
}
