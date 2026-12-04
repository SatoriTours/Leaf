import {mount, icon, square, q, qa, click, on, output, pressed, checkGroup, menu, popMenu} from './widgets.js';

const avatar = (body, kind='') => `<span class="avatar ${kind}">${body}</span>`;
const names = ['草稿.md','主题.json','说明.pdf','图标.svg','计划.md','待办.md','结果.csv','字体.txt','排版.md'];
const actions = [['保存草稿','check'],['复制副本','copy'],['导出预览','file']];
const landscape = 'landscape.svg';
const note = (title,body,type,key)=>`<div class="notice ${type}">${icon(key)}<div><strong>${title}</strong><small>${body}</small></div></div>`;
const media = (name,fit)=>`<figure><img src="${landscape}" alt="蓝色山峦与日出" class="${fit}"><figcaption>${name}</figcaption></figure>`;
const buttonRow = (values,attrs) => values.map((v,i)=>`<button type="button" ${attrs?.(i)||''}>${v}</button>`).join('');
export default {
Accordion: mount(id=>`<div class="accordions">${[['尺寸规则','默认控件高 34 px，触控版可放大点击范围。'],['颜色规则','强调色仅用于主要动作、选择和焦点。'],['布局规则','内容使用 8 px 间距的倍数对齐。']].map(([title,body],n)=>`<details name="${id}-accordion" ${n?'':'open'}><summary>${title}${icon('down')}</summary><p>${body}</p></details>`).join('')}</div>`),
Alert: mount(`<div class="stack">${note('保存成功','文档更改已写入本地。','success','check')}${note('连接不稳定','仍可继续编辑草稿。','warning','warn')}${note('加载失败','请检查文件路径。','error','info')}</div>`),
Attachment: mount(`<div class="file-row"><span class="file-icon">${icon('file')}</span><div><strong>主题规范.pdf</strong><small>PDF · 248 KB</small></div>${square('close','移除附件','data-remove')}</div><button type="button" data-restore hidden>${icon('plus')} 恢复样例附件</button>`,root=>{
  const row=q(root,'.file-row'), restore=q(root,'[data-restore]'), remove=q(root,'[data-remove]');
  click(root,'[data-remove]',()=>{ row.hidden=true; restore.hidden=false; restore.focus(); });
  click(root,'[data-restore]',()=>{ row.hidden=false; restore.hidden=true; remove.focus(); });
}),
Avatar: mount(`<div class="avatar-row">${[['林','blue','姓名'],['王','green','在线'],['李','','中性'],[icon('user'),'violet','默认']].map(([body,kind,label])=>`<div>${avatar(body,kind+(label==='在线'?' online':''))}<small>${label}</small></div>`).join('')}</div>`),
Badge: mount(`<div class="avatar-row"><div><span class="badge-host">${icon('mail')}<span class="badge-number">8</span></span><small>未读数</small></div><div><span class="badge-host">${icon('bell')}<span class="badge-dot"></span></span><small>未读点</small></div><div><span class="badge-host">${icon('folder')}<span class="badge-number neutral">99+</span></span><small>计数上限</small></div></div>`),
Bubble: mount('<div class="chat"><div class="bubble">新的主题稿可以预览了吗？</div><div class="bubble mine">可以了，浅色和深色都已准备。</div></div>'),
Button: mount(`<div class="stack"><div class="row"><button type="button" class="primary" data-primary>${icon('plus')} 新建草稿</button><button type="button" data-save>保存</button><button type="button" class="danger" data-delete>删除</button><button type="button" disabled>不可用</button></div><div class="row"><button type="button" class="compact">小尺寸</button><button type="button" class="large">大尺寸</button><button type="button" disabled><span class="spinner"></span> 忙碌</button></div><output aria-live="polite">尚无样例草稿</output></div>`, root=>{
  let count=1;
  const save=q(root,'[data-save]'), remove=q(root,'[data-delete]');
  const refresh=message=>{ output(root).textContent=message; save.disabled=remove.disabled=count===0; };
  click(root,'[data-primary]',()=>refresh(`已新建草稿 · 共 ${++count} 份`));
  click(root,'[data-save]',()=>refresh(`已标记为保存 · 共 ${count} 份`));
  click(root,'[data-delete]',()=>refresh(`已移除一份 · 剩余 ${--count} 份`));
  qa(root,'.compact,.large').forEach(b=>b.addEventListener('click',()=>{ q(root,'[data-primary]').className='primary '+(b.classList.contains('compact')?'compact':'large'); }));
  refresh('当前有 1 份样例草稿');
}),
Checkbox: mount(`<div class="stack checklist"><label><input type="checkbox" data-parent>全选同步范围</label><div class="check-children"><label><input type="checkbox" checked data-child>自动保存</label><label><input type="checkbox" data-child>同步设置</label><label><input type="checkbox" disabled>受策略限制</label></div></div>`,root=>checkGroup(q(root,'[data-parent]'),qa(root,'[data-child]'))),
Collapsible: mount(`<details class="collapsible"><summary>${icon('folder')} 高级选项 ${icon('down')}</summary><div><label><input type="checkbox"> 预览时显示行号</label><small>折叠后仍保留选项状态。</small></div></details>`),
DropdownButton: mount(id=>`<div class="split"><button type="button" data-action>${icon('check')} 保存草稿</button>${square('down','更多保存选项',`popovertarget="${id}-menu" aria-haspopup="menu" aria-expanded="false"`)}</div>${menu(id+'-menu',actions)}<output aria-live="polite">等待操作</output>`,root=>{
  let n=0;
  const apply=label=>output(root).textContent=`最近操作：${label} · ${++n} 次（本地）`;
  click(root,'[data-action]',()=>apply(actions[0][0]));
  popMenu(root,actions,([label])=>apply(label));
}),
Icon: mount(`<div class="icon-grid">${[['search','搜索'],['folder','文件夹'],['calendar','日历'],['grid','网格'],['bell','通知'],['branch','分支']].map(([key,label])=>`<span>${icon(key)}<small>${label}</small></span>`).join('')}</div>`),
Image: mount(`<div class="image-compare">${media('包含 · contain','contain')}${media('裁切 · cover','cover')}</div>`),
Kbd: mount('<div class="stack"><div class="between"><span>打开命令</span><span class="keys"><kbd>Ctrl</kbd><span>+</span><kbd>K</kbd></span></div><div class="between"><span>关闭浮层</span><kbd>Esc</kbd></div><div class="between"><span>移动焦点</span><span class="keys"><kbd>Shift</kbd><span>+</span><kbd>Tab</kbd></span></div></div>'),
Label: mount(id=>`<label class="field" for="${id}-text"><span>项目名称 <span class="required">*</span></span><input required id="${id}-text" placeholder="例如：北岸设计"></label><small>点击文字标签即可聚焦字段。</small>`),
Marker: mount(`<ol class="markers">${[['check','创建','done'],['','校对','current'],['','归档','']].map(([key,label,kind])=>`<li class="${kind}"><span>${key?icon(key):''}</span><small>${label}</small></li>`).join('')}</ol>`),
Message: mount(`<div class="message">${avatar('林','blue')}<div><div class="between"><strong>林知远</strong><time datetime="10:24">10:24</time></div><p>已更新组件清单。请检查表单的禁用与错误状态。</p></div></div>`),
MessageScroller: mount(`<div class="scroll messages" tabindex="0" aria-label="样例消息" role="log"><p><b>09:00</b> 项目已创建</p><p><b>09:04</b> 载入主题配置</p><p><b>09:12</b> 导入 3 份设计资产</p></div><button type="button" data-append>${icon('plus')} 加入样例消息</button>`,root=>{
  const log=q(root,'.messages'); let n=0;
  click(root,'[data-append]',()=>{ const p=document.createElement('p'); p.innerHTML=`<b>09:${String(12+(++n%47)).padStart(2,'0')}</b> 已接收更新 #${n}`; log.append(p); log.scrollTop=log.scrollHeight; });
}),
Pagination: mount(`<div class="stack"><div class="mini-list page-content"></div><nav class="pagination" aria-label="分页">${square('left','上一页','data-prev')}${buttonRow([1,2,3],i=>`data-page="${i}"`)}${square('right','下一页','data-next')}</nav></div>`,root=>{
  let index=0;
  const buttons=qa(root,'[data-page]');
  const draw=()=>{ q(root,'.page-content').innerHTML=names.slice(index*3,index*3+3).map(v=>`<div>${icon('file')}${v}</div>`).join(''); buttons.forEach((b,i)=>b.setAttribute('aria-current',i===index?'page':'false')); q(root,'[data-prev]').disabled=index===0; q(root,'[data-next]').disabled=index===2; };
  buttons.forEach((b,i)=>b.addEventListener('click',()=>{index=i;draw();}));
  click(root,'[data-prev]',()=>{index--;draw();});
  click(root,'[data-next]',()=>{index++;draw();});
  draw();
}),
Progress: mount(`<div class="stack"><div class="between"><strong>导入组件</strong><output></output></div><progress value="68" max="100" aria-label="导入组件"></progress><div class="row"><button type="button" data-step>推进 16%</button><button type="button" data-reset>重置</button></div></div>`,root=>{
  const p=q(root,'progress'), step=q(root,'[data-step]');
  const draw=value=>{p.value=value; output(root).textContent=p.value+'%'; step.disabled=p.value===100;};
  click(root,'[data-step]',()=>draw(p.value+16));
  click(root,'[data-reset]',()=>draw(0));
  draw(68);
}),
Questionnaire: mount(id=>`<form class="stack"><fieldset><legend>这个演示容易上手吗？</legend><div class="row">${['容易','一般','较难'].map((v,i)=>`<label><input type="radio" name="${id}-answer" value="${v}" ${i===0?'required':''}>${v}</label>`).join('')}</div></fieldset><button type="submit">提交答案</button><output aria-live="polite"></output></form>`,root=>{
  on(root,'form','submit',e=>{e.preventDefault();output(root).textContent='答案已记录：'+new FormData(e.target).values().next().value;});
}),
Radio: mount(id=>`<fieldset><legend>显示密度</legend><div class="stack">${['默认模式','紧凑模式','高密度（不可用）'].map((v,i)=>`<label><input type="radio" name="${id}-density" ${i===0?'checked':i===2?'disabled':''}>${v}</label>`).join('')}</div></fieldset>`),
Rating: mount(`<div class="row rating" role="group" aria-label="评分">${buttonRow(Array.from({length:5},()=>icon('star')),i=>`class="square ghost" aria-label="${i+1} 星" aria-pressed="false"`)}</div><output></output>`,root=>{
  const buttons=qa(root,'button');
  const choose=n=>{ buttons.forEach((b,i)=>{pressed(b,i===n);b.classList.toggle('filled',i<=n);b.tabIndex=i===n?0:-1;});output(root).textContent=`${n+1} / 5 星`; };
  buttons.forEach((b,i)=>{b.addEventListener('click',()=>choose(i));b.addEventListener('keydown',e=>{
    const delta=['ArrowRight','ArrowUp'].includes(e.key)?1:['ArrowLeft','ArrowDown'].includes(e.key)?-1:0;
    if (!delta) return;
    e.preventDefault(); const n=(i+delta+5)%5; choose(n); buttons[n].focus();
  });});
  choose(2);
}),
Skeleton: mount(`<div class="skeleton" role="status" aria-label="正在加载"><i></i><div><i></i><i></i></div></div><div class="message" hidden>${avatar('林','blue')}<div><strong>主题设计规范</strong><p>内容已载入 · 3 个章节</p></div></div><button type="button">显示内容</button>`,root=>{
  click(root,'button',e=>{const sk=q(root,'.skeleton');sk.hidden=!sk.hidden;q(root,'.message').hidden=!sk.hidden;e.currentTarget.textContent=sk.hidden?'显示骨架':'显示内容';});
}),
Slider: mount('<div class="stack"><label class="between">缩放比例 <output>65%</output></label><input type="range" min="0" max="100" value="65" aria-label="缩放比例"></div>',root=>on(root,'input','input',e=>output(root).textContent=e.target.value+'%')),
Spinner: mount('<div class="row spinner-row"><span><i class="spinner"></i> 小型</span><span><i class="spinner medium"></i> 标准</span><span><i class="spinner big"></i> 大型</span></div><small>等待中 · 不确定进度</small>'),
Stepper: mount(`<ol class="stepper">${['选择模板','配置字段','完成创建'].map((v,i)=>`<li><span>${i+1}</span><small>${v}</small></li>`).join('')}</ol><div class="row"><button type="button" data-prev>上一步</button><button type="button" data-next>下一步</button></div>`,root=>{
  let n=1;const steps=qa(root,'li');
  const draw=()=>{steps.forEach((item,i)=>{item.dataset.state=i<n?'done':i===n?'current':'todo';item.setAttribute('aria-current',i===n?'step':'false');q(item,'span').innerHTML=i<n?icon('check'):i+1;});q(root,'[data-prev]').disabled=n===0;q(root,'[data-next]').disabled=n===2;};
  click(root,'[data-prev]',()=>{n--;draw();});click(root,'[data-next]',()=>{n++;draw();});draw();
}),
Switch: mount('<div class="stack"><label class="between">自动同步 <input type="checkbox" class="switch" role="switch" checked></label><label class="between">显示通知 <input type="checkbox" class="switch" role="switch"></label><label class="between">受策略管理 <input type="checkbox" class="switch" role="switch" disabled></label></div>'),
Tag: mount(`<div class="row"><span class="tag success">已完成</span><span class="tag accent">进行中</span><span class="tag warning">待处理</span><span class="tag removable">设计 ${square('close','移除设计标签')}</span></div><button type="button" data-restore hidden>恢复标签</button>`,root=>{
  const tag=q(root,'.removable'), restore=q(root,'[data-restore]'), remove=q(tag,'button');
  remove.onclick=()=>{tag.hidden=true;restore.hidden=false;restore.focus();};
  restore.onclick=()=>{tag.hidden=false;restore.hidden=true;remove.focus();};
}),
TextView: mount('<div class="text-view"><strong>组件排版说明</strong><p>默认文字保持常规字重，重点使用 <b>语义加粗</b>。</p><ul><li>使用 <code>6px</code> 圆角。</li><li>为焦点保留高对比描边。</li></ul></div>'),
Toggle: mount('<div class="row"><div class="split"><button type="button" aria-label="粗体" aria-pressed="true"><b>B</b></button><button type="button" aria-label="斜体" aria-pressed="false"><i>I</i></button></div><span class="format-preview">示例文本 Abc</span></div>',root=>{
  const buttons=qa(root,'button'), sample=q(root,'.format-preview');
  const draw=()=>{sample.classList.toggle('bold',buttons[0].getAttribute('aria-pressed')==='true');sample.classList.toggle('italic',buttons[1].getAttribute('aria-pressed')==='true');};
  buttons.forEach(b=>b.onclick=()=>{pressed(b,b.getAttribute('aria-pressed')!=='true');draw();});draw();
}),
Tooltip: mount(id=>`<div class="tooltip-wrap">${square('info','预览说明',`aria-describedby="${id}-tip"`)}<span id="${id}-tip" role="tooltip" class="tooltip">对比当前主题下的展示效果</span></div><small>悬停图标或使用 Tab 聚焦。</small>`,root=>{
  const wrap=q(root,'.tooltip-wrap'), button=q(root,'button');
  const show=()=>wrap.dataset.dismissed='false';
  wrap.addEventListener('mouseenter',show);
  button.addEventListener('focus',show);
  button.addEventListener('keydown',e=>{if(e.key==='Escape') wrap.dataset.dismissed='true';});
}),
};
