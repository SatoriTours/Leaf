// Invoked by browser_dom.mjs --project HTML assets/message.txt SCREENSHOT.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
export async function checkProject({page,asset,png,load,evaluate,click,cdp}) {
  await load(pathToFileURL(page).href);
  const expected = readFileSync(asset,'utf8');
  const ax = (await cdp('Accessibility.getFullAXTree')).nodes.filter(n=>n.role.value==='button');
  assert.deepEqual(ax.map(n=>n.name.value),['Add']);
  const initial = await evaluate(`(()=>{
    const root=document.getElementById('leaf-root');
    [window.titleNode,window.countNode,window.messageNode]=root.querySelectorAll('span');
    window.addNode=root.querySelector('button');window.trustedClicks=[];
    addNode.addEventListener('click',e=>trustedClicks.push(e.isTrusted));
    const group=countNode.parentElement.parentElement;
    return [titleNode.textContent,countNode.textContent,messageNode.textContent,messageNode.childElementCount,
      getComputedStyle(titleNode).fontSize,getComputedStyle(group).paddingLeft,getComputedStyle(group).gap];
  })()`);
  assert.deepEqual(initial,['Leaf Project','Count: 0',expected,0,'26px','24px','12px']);
  for (let i=1;i<=2;i++) {
    await click('addNode');
    assert.deepEqual(await evaluate(`[countNode.textContent,countNode===document.querySelectorAll('#leaf-root span')[1],
      addNode===document.querySelector('#leaf-root button'),messageNode.textContent, trustedClicks]`),
      ['Count: '+i,true,true,expected,Array(i).fill(true)]);
  }
  writeFileSync(png,Buffer.from((await cdp('Page.captureScreenshot',{format:'png'})).data,'base64'));
  console.log('PASS offline project: asset='+JSON.stringify(expected)+
    '; title 26px / padding 24px / gap 12px; trusted Add twice → Count: 0/1/2, same button/count.');
}
