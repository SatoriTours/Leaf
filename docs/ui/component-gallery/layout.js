import {mount, icon, square, q, qa, click, output, theme, pressed, esc} from './widgets.js';

const fakeLines = '<div class="fake-lines" aria-hidden="true"><i></i><i></i><i></i></div>';
const section = (title,body)=>`<div class="surface"><strong>${title}</strong><p>${body}</p></div>`;
function bindDialog(root, onConfirm){
  const dialog=q(root,'dialog'), trigger=q(root,'[data-open]');
  trigger.onclick=()=>{dialog.returnValue='';dialog.showModal();};
  dialog.addEventListener('close',()=>{
    if(dialog.returnValue==='confirm')onConfirm(dialog);
    trigger.focus();
  });
}
export default {
DescriptionList: mount('<dl class="description-list"><dt>文件</dt><dd>theme-spec.pdf</dd><dt>最后更新</dt><dd>2026-11-22 10:24</dd><dt>所有者</dt><dd>设计团队</dd><dt>可见范围</dt><dd>仅工作区成员</dd></dl>'),
GroupBox: mount('<fieldset class="group-box"><legend>预览选项</legend><div class="stack"><label><input type="checkbox" checked> 显示组件边界</label><label><input type="checkbox"> 展示辅助网格</label></div></fieldset>'),
Root: mount(`<div class="root-frame"><div class="app-bar">${icon('panel')} <b>Root</b><span>主题作用域</span></div><div class="root-content"><div class="surface"><small>内容区</small>${fakeLines}</div><div class="layer"><small>覆盖层</small><strong>局部浮层</strong></div></div></div><button type="button" aria-pressed="true">隐藏覆盖层</button>`,root=>{
  const b=q(root,'button'),layer=q(root,'.layer');
  b.onclick=()=>{layer.hidden=!layer.hidden;pressed(b,!layer.hidden);b.textContent=layer.hidden?'显示覆盖层':'隐藏覆盖层';};
}),
Theme: mount(`<div class="theme-tiles">${[['light','sun','浅色'],['dark','moon','深色']].map(([mode,key,label])=>`<button type="button" class="theme-tile" data-set-theme="${mode}"><span>${icon(key)} ${label}</span>${fakeLines}</button>`).join('')}</div><small>选中上方样式会切换整个画廊。</small>`,root=>{
  qa(root,'button').forEach(b=>b.onclick=()=>theme(b.dataset.setTheme));
}),
Dialog: mount(id=>`<div class="stack"><button type="button" class="primary" data-open>${icon('file')} 打开确认对话框</button><output aria-live="polite">未执行归档</output></div><dialog aria-labelledby="${id}-title"><form method="dialog" class="stack"><div class="between"><h3 id="${id}-title">归档这份草稿？</h3><button type="submit" class="square" value="cancel" aria-label="关闭">${icon('close')}</button></div><p>此动作仅更新当前示例，不修改任何文件。</p><div class="row dialog-actions"><button type="submit" value="cancel" autofocus>取消</button><button type="submit" value="confirm" class="primary">确认归档</button></div></form></dialog>`,root=>bindDialog(root,()=>output(root).textContent='样例草稿已标记为归档')),
Notification: mount(id=>`<div class="toast-preview">${icon('bell')}<div><strong>轻量通知</strong><small>通知出现时，仍可继续浏览。</small></div></div><div class="row"><button type="button" data-open>显示通知</button><button type="button" data-count>继续操作</button></div><output aria-live="polite">已操作 0 次</output><div class="toast" id="${id}-toast" popover="manual"><div role="status">${icon('check')}<span>样例通知 · 主题预览已准备</span></div>${square('close','关闭通知')}</div>`,root=>{
  const toast=q(root,'.toast');let n=0;
  click(root,'[data-open]',()=>{if(!toast.matches(':popover-open'))toast.showPopover();});
  click(root,'[data-count]',()=>output(root).textContent=`已操作 ${++n} 次`);
  click(toast,'button',()=>{toast.hidePopover();q(root,'[data-open]').focus();});
}),
Popover: mount(id=>`<button type="button" popovertarget="${id}-popup" aria-expanded="false">${icon('grid')} 视图选项 ${icon('down')}</button><output aria-live="polite">未开启辅助网格</output><div id="${id}-popup" class="popup" popover><div class="stack"><strong>视图选项</strong><label><input type="checkbox"> 显示辅助网格</label><button type="button" popovertarget="${id}-popup" popovertargetaction="hide">完成</button></div></div>`,root=>{
  const popup=q(root,'.popup'),trigger=q(root,'[aria-expanded]');
  popup.addEventListener('toggle',()=>trigger.setAttribute('aria-expanded',String(popup.matches(':popover-open'))));
  q(popup,'input').onchange=e=>output(root).textContent=e.target.checked?'已开启辅助网格':'未开启辅助网格';
}),
Resizable: mount(id=>`<div class="resizer" style="--left:42%"><section id="${id}-pane"><strong>导航</strong>${fakeLines}</section><div class="divider" role="separator" tabindex="0" aria-label="两栏分隔线" aria-orientation="vertical" aria-controls="${id}-pane" aria-valuemin="25" aria-valuemax="75" aria-valuenow="42">${icon('grip')}</div><section><strong>工作区</strong>${fakeLines}</section></div><output>导航 42% · 工作区 58%</output>`,root=>{
  const frame=q(root,'.resizer'), bar=q(root,'.divider');
  let value=42;
  const resize=n=>{value=Math.round(Math.max(25,Math.min(75,n)));frame.style.setProperty('--left',value+'%');bar.setAttribute('aria-valuenow',value);output(root).textContent=`导航 ${value}% · 工作区 ${100-value}%`;};
  const move=e=>{const rect=frame.getBoundingClientRect();resize(100*(e.clientX-rect.left)/rect.width);};
  bar.onpointerdown=e=>{if(e.button!==0)return;bar.setPointerCapture(e.pointerId);bar.focus();};
  bar.onpointermove=e=>{if(bar.hasPointerCapture(e.pointerId))move(e);};
  bar.onkeydown=e=>{
    const targets={ArrowLeft:value-5,ArrowRight:value+5,Home:25,End:75};
    if(!(e.key in targets))return;e.preventDefault();resize(targets[e.key]);
  };
}),
Scrollable: mount(`<div class="scroll scroll-sample" tabindex="0" aria-label="滚动浏览更新记录"><ol>${['添加边框令牌','合并主题定义','补充键盘焦点','校准表单间距','更新头像尺寸','修订表格样式','测试窄屏布局','完成浏览器预览'].map((v,i)=>`<li><span>0${i+1}</span> ${v}</li>`).join('')}</ol></div><small>鼠标、触摸或方向键可滚动。</small>`),
Sheet: mount(id=>`<div class="stack"><button type="button" data-open>${icon('panel')} 打开右侧抽屉</button><output aria-live="polite">默认名称：草稿工作区</output></div><dialog class="sheet" aria-labelledby="${id}-title"><form method="dialog" class="stack"><div class="between"><h3 id="${id}-title">工作区设置</h3><button type="submit" class="square" value="cancel" formnovalidate aria-label="关闭抽屉">${icon('close')}</button></div><label class="field">工作区名称<input value="草稿工作区" required></label><label><input type="checkbox" checked> 显示最近的文件</label><div class="row dialog-actions"><button type="submit" value="cancel" formnovalidate>取消</button><button type="submit" value="confirm" class="primary">应用</button></div></form></dialog>`,root=>{
  const form=q(root,'form'), field=q(form,'[required]'), recent=q(form,'[type=checkbox]');
  let savedName=field.value,savedRecent=recent.checked;
  q(root,'[data-open]').addEventListener('click',()=>{field.value=savedName;recent.checked=savedRecent;});
  bindDialog(root,()=>{savedName=field.value;savedRecent=recent.checked;output(root).textContent=`已应用：${savedName} · 最近文件${savedRecent?'显示':'隐藏'}`;});
}),
Sidebar: mount(`<div class="mini-app"><div class="app-bar">${square('panel','切换侧边栏','aria-expanded="true"')}<strong>设计工作区</strong></div><div class="mini-app-body"><nav aria-label="工作区栏目">${['概览','组件','设置'].map(v=>`<button type="button">${v}</button>`).join('')}</nav><section aria-live="polite"></section></div></div>`,root=>{
  const buttons=qa(root,'nav button'),nav=q(root,'nav'),toggle=q(root,'.app-bar button');
  const body=['浏览项目与变更摘要。','查看组件索引与数量。','配置主题与显示密度。'];
  const show=n=>{buttons.forEach((b,i)=>pressed(b,i===n));q(root,'section').innerHTML=section(buttons[n].textContent,body[n]);};
  buttons.forEach((b,i)=>b.onclick=()=>show(i));
  toggle.onclick=()=>{nav.hidden=!nav.hidden;toggle.setAttribute('aria-expanded',String(!nav.hidden));};show(1);
}),
StatusBar: mount(`<div class="status-work"><div class="status-canvas">${icon('file')} <span>theme.css</span></div><div class="status-bar"><span><i></i> 已连接</span><span>${icon('branch')} main</span><span>UTF-8</span></div></div>`),
Toolbar: mount(`<div class="toolbar" role="group" aria-label="预览工具"><span>${square('cursor','选择工具','aria-pressed="true"')}${square('hand','平移工具','aria-pressed="false"')}${square('grid','网格工具','aria-pressed="false"')}</span><span><button type="button" data-reset>恢复</button></span></div><div class="tool-preview" data-tool="0"><span>主题预览</span></div><output>当前工具：选择</output>`,root=>{
  const buttons=qa(root,'[aria-pressed]'),stage=q(root,'.tool-preview');
  const draw=n=>{buttons.forEach((b,i)=>pressed(b,i===n));stage.dataset.tool=n;output(root).textContent='当前工具：'+['选择','平移','网格'][n];};
  buttons.forEach((b,i)=>b.onclick=()=>draw(i));click(root,'[data-reset]',()=>draw(0));
}),
};
