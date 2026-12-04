import {mount, icon, square, q, qa, click, output, esc, theme, pressed, checkGroup, menu, popMenu, calendar, bindCalendar, dates} from './widgets.js';

const tableAssets = [
  {id:'theme',name:'主题规范',type:'文档',size:248,status:'已完成'},
  {id:'grid',name:'辅助网格',type:'图形',size:64,status:'进行中'},
  {id:'icons',name:'图标清单',type:'数据',size:112,status:'待处理'},
  {id:'specimen',name:'版式样张',type:'文档',size:180,status:'已完成'},
  {id:'screenshots',name:'导出截图',type:'图形',size:320,status:'已完成'},
  {id:'interaction',name:'交互脚本',type:'脚本',size:96,status:'进行中'},
  {id:'review',name:'评审记录',type:'文档',size:52,status:'待处理'},
];
const frames = [['晨光','在浅色背景检查对比度','light'],['北岸','使用蓝灰平衡中性色','coast'],['夜色','在深色背景检查焦点线','night']];
const commandList = [
  ['切换至浅色','sun',()=>theme('light')],['切换至深色','moon',()=>theme('dark')],
  ['插入检查记录','plus',root=>{const li=document.createElement('li');li.textContent='检查条目 '+(q(root,'ol').children.length+1);q(root,'ol').append(li);}],
  ['清空检查记录','close',root=>q(root,'ol').replaceChildren()]
];
const charts = [[18,33,24,54,45,72,62],[34,26,43,39,66,59,82]];
const menuItems = [['固定到侧栏','panel'],['复制标题','copy'],['标记已读','check']];
const docs = [['主题规范','今天','主题令牌、边框、状态和焦点。'],['表单草稿','昨天','输入与校验状态对照。'],['导出记录','周五','页面快照与版本记录。']];
const tabPages = [['概览','当前版本','预览 70 项组件与四个分类。'],['改动','本轮变更','补充角标、分隔线与抽屉。'],['说明','使用范围','浏览器演示，不涉及原生实现。']];
export default {
Diff: mount(`<div class="diff"><div class="app-bar">${icon('file')} theme.css <span>−1 / +2</span></div><div class="diff-line"><span>31</span><b>&nbsp;</b><code>:root {</code></div><div class="diff-line removed"><span>32</span><b>−</b><code>  --radius: 10px;</code></div><div class="diff-line added"><span>32</span><b>+</b><code>  --radius: 6px;</code></div><div class="diff-line added"><span>33</span><b>+</b><code>  --line: #dfe4ec;</code></div><div class="diff-line"><span>34</span><b>&nbsp;</b><code>}</code></div></div>`),
Calendar: mount(`${calendar()}<output>选中日期：${dates.value(dates.selected)}</output>`,root=>bindCalendar(root,value=>output(root).textContent='选中日期：'+value)),
Carousel: mount(`<div class="stack"><div class="carousel-frame" aria-live="polite"><strong></strong><small></small></div><div class="between">${square('left','上一张','data-prev')}<div class="row carousel-dots">${frames.map(([label],i)=>`<button type="button" aria-label="场景 ${i+1}：${label}"></button>`).join('')}</div>${square('right','下一张','data-next')}</div></div>`,root=>{
  const slide=q(root,'.carousel-frame'), buttons=qa(root,'.carousel-dots button');let n=0;
  const show=i=>{n=(i+frames.length)%frames.length;const [title,body,kind]=frames[n];slide.dataset.scene=kind;q(slide,'strong').textContent=title;q(slide,'small').textContent=body;buttons.forEach((b,j)=>pressed(b,j===n));};
  buttons.forEach((b,i)=>b.onclick=()=>show(i));click(root,'[data-prev]',()=>show(n-1));click(root,'[data-next]',()=>show(n+1));show(0);
}),
Command: mount(id=>`<div class="command"><div class="search">${icon('search')}<input type="search" aria-label="查找本地命令" placeholder="查找命令" autocomplete="off" aria-controls="${id}-commands"><kbd>↵</kbd></div><div class="command-list" id="${id}-commands" role="group" aria-label="可执行命令"></div></div><div class="command-log"><output aria-live="polite">尚未执行命令</output><ol aria-label="检查记录"></ol></div>`,root=>{
  const field=q(root,'input'), list=q(root,'.command-list');
  let matches=[];
  const run=n=>{const [label,,action]=matches[n];action(root);output(root).textContent='最近执行：'+label;field.focus();};
  const draw=()=>{
    matches=commandList.filter(([title])=>title.includes(field.value.trim()));
    list.innerHTML=matches.map(([title,key],i)=>`<button type="button" data-n="${i}">${icon(key)} ${title}</button>`).join('')||'<small>没有匹配命令</small>';
  };
  field.oninput=draw;
  list.onclick=e=>{const btn=e.target.closest('[data-n]');if(btn)run(Number(btn.dataset.n));};
  field.onkeydown=e=>{
    if(e.key==='Enter'&&matches.length){e.preventDefault();run(0);}
    if(e.key==='ArrowDown'&&matches.length){e.preventDefault();q(list,'button').focus();}
  };
  list.onkeydown=e=>{
    const buttons=qa(list,'button'), index=buttons.indexOf(document.activeElement);
    if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();const next=index+(e.key==='ArrowUp'?-1:1);(buttons[next]||field).focus();}
    if(e.key==='Escape'){e.preventDefault();field.focus();}
  };
  draw();
}),
Chart: mount(`<div class="stack"><div class="between"><strong>每日活动</strong><select aria-label="图表数据"><option>浏览数</option><option>编辑数</option></select></div><svg class="chart" viewBox="0 0 280 100" role="img" aria-label="七天活动趋势"></svg><div class="chart-values"></div></div>`,root=>{
  const chart=q(root,'.chart'), select=q(root,'select');
  const draw=()=>{
    const values=charts[select.selectedIndex], points=values.map((v,i)=>[14+i*42,96-v]);
    chart.setAttribute('aria-label',select.value+'：'+values.join('、'));
    chart.innerHTML=`<path class="chart-grid" d="M14 18H266M14 48H266M14 78H266M14 94H266"/><polygon points="14,94 ${points.join(' ')} 266,94"/><polyline points="${points.join(' ')}"/>${points.map(([x,y],i)=>`<circle cx="${x}" cy="${y}" r="3"><title>周${'一二三四五六日'[i]}：${values[i]}</title></circle>`).join('')}`;
    q(root,'.chart-values').innerHTML=values.map((v,i)=>`<small><span>${'一二三四五六日'[i]}</span><b>${v}</b></small>`).join('');
  };
  select.onchange=draw;draw();
}),
List: mount(`<div class="list-select" role="group" aria-label="草稿列表">${docs.map(([title,date])=>`<button type="button">${icon('file')} <span>${title}</span><small>${date}</small></button>`).join('')}</div><output aria-live="polite"></output>`,root=>{
  const buttons=qa(root,'button'), choose=n=>{buttons.forEach((b,i)=>pressed(b,i===n));output(root).textContent=docs[n][2];};
  buttons.forEach((b,i)=>b.onclick=()=>choose(i));choose(0);
}),
Menu: mount(id=>`<button type="button" aria-haspopup="menu" aria-expanded="false" popovertarget="${id}-menu">${icon('file')} 草稿操作 ${icon('down')}</button>${menu(id+'-menu',menuItems)}<div class="mini-list menu-preview"><div>${icon('file')} <span>设计草稿</span><span class="tag accent">未读</span></div></div><output aria-live="polite">选择菜单项试用</output>`,root=>{
  popMenu(root,menuItems,([label])=>{
    const preview=q(root,'.menu-preview'), tag=q(root,'.tag');
    if(label===menuItems[0][0]){preview.classList.toggle('pinned');output(root).textContent=preview.classList.contains('pinned')?'已在示例列表中固定':'已取消固定';}
    if(label===menuItems[1][0]){const copy=document.createElement('div');copy.textContent='设计草稿（标题副本）';preview.querySelector('[data-copy]')?.remove();copy.dataset.copy='';preview.append(copy);output(root).textContent='已在列表中生成标题副本（未写入剪贴板）';}
    if(label===menuItems[2][0]){tag.textContent='已读';tag.className='tag';output(root).textContent='已标记为已读';}
  });
}),
Settings: mount(`<form class="settings stack"><div><strong>外观</strong><label class="field">列表密度<select><option>标准</option><option>紧凑</option></select></label></div><div><strong>通知</strong><label class="between">变更提醒 <input type="checkbox" class="switch" role="switch" checked></label></div><button type="reset">恢复默认</button><output aria-live="polite"></output></form>`,root=>{
  const draw=()=>output(root).textContent=`${q(root,'select').value}密度 · 提醒${q(root,'input').checked?'开启':'关闭'}`;
  q(root,'form').onchange=draw;q(root,'form').onreset=()=>queueMicrotask(draw);draw();
}),
DataTable: mount(`<div class="stack"><table class="data-table"><caption class="sr-only">设计资产清单</caption><thead><tr><th scope="col"><input type="checkbox" data-all aria-label="选择当前页" title="选择当前页"></th><th scope="col" aria-sort="none"><button type="button" data-sort="name">名称 ${icon('down')}</button></th><th scope="col" aria-sort="none"><button type="button" data-sort="size">KB ${icon('down')}</button></th><th scope="col">状态</th></tr></thead><tbody></tbody></table><nav class="between" aria-label="设计资产表格分页"><div class="pagination"><button type="button" data-prev>${icon('left')} 上一页</button><button type="button" data-next>下一页 ${icon('right')}</button></div><small data-page-summary role="status"></small></nav><output aria-live="polite"></output></div>`,root=>{
  const all=q(root,'[data-all]'),body=q(root,'tbody'),selected=new Set(['theme']);
  const prev=q(root,'[data-prev]'),next=q(root,'[data-next]'),summary=q(root,'[data-page-summary]');
  const pageSize=3, pages=Math.ceil(tableAssets.length/pageSize);
  let sort='',direction=1,page=0,pageRows=[];
  function draw(){
    const rows=[...tableAssets];
    if(sort) rows.sort((a,b)=>direction*(sort==='size'?a.size-b.size:a.name.localeCompare(b.name,'zh-CN')));
    pageRows=rows.slice(page*pageSize,(page+1)*pageSize);
    qa(root,'[data-sort]').forEach(b=>b.parentElement.setAttribute('aria-sort',b.dataset.sort===sort?(direction===1?'ascending':'descending'):'none'));
    body.innerHTML=pageRows.map(({id,name,type,size,status})=>`<tr><td><input type="checkbox" data-id="${id}" aria-label="选择${name}" ${selected.has(id)?'checked':''}></td><td><strong>${name}</strong><small>${type}</small></td><td>${size}</td><td><span class="tag ${{'已完成':'success','进行中':'accent','待处理':'warning'}[status]}">${status}</span></td></tr>`).join('');
    prev.disabled=page===0;
    next.disabled=page===pages-1;
    summary.textContent=`第 ${page+1} / ${pages} 页 · 共 ${tableAssets.length} 项`;
    sync();
  }
  function sync(){
    const onPage=pageRows.filter(row=>selected.has(row.id)).length;
    all.checked=onPage===pageRows.length;
    all.indeterminate=onPage>0&&!all.checked;
    output(root).textContent=`跨页已选 ${selected.size} / ${tableAssets.length} 项`;
  }
  function select(input,checked){
    input.checked=checked;
    if(checked) selected.add(input.dataset.id);
    else selected.delete(input.dataset.id);
  }
  body.onchange=e=>{select(e.target,e.target.checked);sync();};
  all.onchange=()=>{qa(body,'input').forEach(input=>select(input,all.checked));sync();};
  prev.onclick=()=>{page--;draw();};
  next.onclick=()=>{page++;draw();};
  qa(root,'[data-sort]').forEach(b=>b.onclick=()=>{direction=sort===b.dataset.sort?-direction:1;sort=b.dataset.sort;page=0;draw();});
  draw();
}),
Dock: mount(`<div class="dock"><div class="app-bar">${icon('panel')} <strong>模拟工作台</strong></div><div class="dock-body"><aside><strong>检视器</strong><small>选中：主题</small></aside><div><div class="dock-tabs"><b>theme.css</b><span>README</span></div><code>--radius: 6px;</code></div></div><div class="dock-bottom">输出 · 0 条诊断</div></div><div class="row"><button type="button" data-position>移到右侧</button><button type="button" data-hide aria-expanded="true">隐藏检视器</button></div>`,root=>{
  const body=q(root,'.dock-body'),aside=q(root,'aside'),position=q(root,'[data-position]');
  position.onclick=()=>{const right=body.classList.toggle('right-dock');position.textContent=right?'移到左侧':'移到右侧';};
  click(root,'[data-hide]',e=>{aside.hidden=!aside.hidden;position.disabled=aside.hidden;e.currentTarget.textContent=aside.hidden?'显示检视器':'隐藏检视器';e.currentTarget.setAttribute('aria-expanded',String(!aside.hidden));});
}),
GridLayout: mount(`<div class="row" role="group" aria-label="网格列数">${[1,2,3].map(n=>`<button type="button" aria-pressed="false">${n} 列</button>`).join('')}</div><div class="layout-grid">${['概览','资源','活动','待办','设置','帮助'].map((v,i)=>`<div><small>0${i+1}</small><strong>${v}</strong></div>`).join('')}</div>`,root=>{
  const buttons=qa(root,'button'), grid=q(root,'.layout-grid');
  const draw=n=>{grid.style.setProperty('--columns',n);buttons.forEach((b,i)=>pressed(b,i+1===n));};
  buttons.forEach((b,i)=>b.onclick=()=>draw(i+1));draw(3);
}),
Tabs: mount(id=>`<div class="tabs" role="tablist" aria-label="项目说明">${tabPages.map(([label],i)=>`<button type="button" role="tab" id="${id}-tab-${i}" aria-controls="${id}-panel-${i}">${label}</button>`).join('')}</div>${tabPages.map(([,title,body],i)=>`<div class="tab-panel" role="tabpanel" id="${id}-panel-${i}" aria-labelledby="${id}-tab-${i}" tabindex="0" hidden><strong>${title}</strong><p>${body}</p></div>`).join('')}`,root=>{
  const buttons=qa(root,'[role=tab]'),panels=qa(root,'[role=tabpanel]');
  const draw=n=>{buttons.forEach((b,i)=>{b.setAttribute('aria-selected',String(i===n));b.tabIndex=i===n?0:-1;panels[i].hidden=i!==n;});};
  buttons.forEach((b,i)=>{
    b.onclick=()=>draw(i);
    b.onkeydown=e=>{
      const next={ArrowRight:(i+1)%3,ArrowLeft:(i+2)%3,Home:0,End:2}[e.key];
      if(next!==undefined){e.preventDefault();draw(next);buttons[next].focus();}
    };
  });draw(0);
}),
Tree: mount(`<div class="tree" aria-label="项目文件树"><details open><summary>${icon('folder')} leaf-preview</summary><details open><summary>${icon('folder')} tokens</summary><button type="button" data-path="tokens/colors.json">${icon('file')} colors.json</button><button type="button" data-path="tokens/metrics.json">${icon('file')} metrics.json</button></details><details><summary>${icon('folder')} examples</summary><button type="button" data-path="examples/index.html">${icon('file')} index.html</button></details><button type="button" data-path="README.md">${icon('file')} README.md</button></details></div><output aria-live="polite"></output>`,root=>{
  const buttons=qa(root,'button'), show=b=>{buttons.forEach(btn=>pressed(btn,b===btn));output(root).textContent='leaf-preview/'+b.dataset.path;};
  buttons.forEach(b=>b.onclick=()=>show(b));show(buttons[0]);
}),
VirtualList: mount(`<div class="scroll virtual" tabindex="0" aria-label="虚拟列表，合成记录共 10000 条"><div class="virtual-spacer"><div class="virtual-rows"></div></div></div><div class="row"><button type="button" data-jump="0">跳到开头</button><button type="button" data-jump="9999">跳到末尾</button></div><output></output>`,root=>{
  // shortcut: fixed-height local rows, use measured rows and data paging if reused in an application.
  const view=q(root,'.virtual'),spacer=q(root,'.virtual-spacer'), rows=q(root,'.virtual-rows');
  const total=10000,row=30;
  spacer.style.height=total*row+'px';
  const update=()=>{
    const first=Math.floor(view.scrollTop/row), last=Math.min(total,Math.ceil((view.scrollTop+view.clientHeight)/row));
    const from=Math.max(0,first-3), to=Math.min(total,last+3);
    rows.style.transform=`translateY(${from*row}px)`;
    rows.innerHTML=Array.from({length:to-from},(_,i)=>{
      const n=from+i+1;return `<div><code>#${String(n).padStart(5,'0')}</code><span>样例记录 ${n}</span></div>`;
    }).join('');
    output(root).textContent=`可见 ${first+1}–${last} / ${total} · 渲染 ${to-from} 行`;
  };
  view.addEventListener('scroll',update,{passive:true});
  qa(root,'[data-jump]').forEach(b=>b.onclick=()=>{view.scrollTop=Number(b.dataset.jump)*row;update();});
  // The gallery mounts the article before its height is measurable.
  requestAnimationFrame(()=>{if(root.isConnected)update();});
}),
};
