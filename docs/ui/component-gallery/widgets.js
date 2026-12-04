export const q = (root, selector) => root.querySelector(selector);
export const qa = (root, selector) => [...root.querySelectorAll(selector)];
export const esc = value => String(value).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const mount = (html, setup) => root => {
  root.innerHTML = typeof html==='function'?html(root.id):html;
  setup?.(root);
};
export function theme(mode) {
  document.documentElement.dataset.theme = mode;
  try { localStorage.setItem('leaf-gallery-theme',mode); } catch {}
  document.dispatchEvent(new Event('gallery-theme'));
}
const paths = {
  sun:'<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/>',
  moon:'<path d="M20 15a8.5 8.5 0 0 1-11-11 8.5 8.5 0 1 0 11 11Z"/>',
  left:'<path d="m14 6-6 6 6 6"/>', right:'<path d="m10 6 6 6-6 6"/>', down:'<path d="m6 9 6 6 6-6"/>',
  plus:'<path d="M12 5v14M5 12h14"/>', minus:'<path d="M5 12h14"/>', close:'<path d="m6 6 12 12M6 18 18 6"/>',
  check:'<path d="m5 12 4 4L19 6"/>', search:'<circle cx="10" cy="10" r="5.5"/><path d="m14.5 14.5 5 5"/>',
  info:'<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-8h.01"/>', warn:'<path d="M12 4 3 20h18Z M12 10v3m0 3h.01"/>',
  mail:'<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m4 7 8 6 8-6"/>',
  bell:'<path d="M5 17h14l-2-3V9a5 5 0 0 0-10 0v5Zm5 3h4"/>',
  user:'<circle cx="12" cy="8" r="3"/><path d="M5 20v-2a7 5 0 0 1 14 0v2"/>',
  file:'<path d="M5 3h9l5 5v13H5Zm9 0v6h5M8 13h8m-8 4h6"/>',
  folder:'<path d="M3 6h7l2 2h9v12H3Z"/>', calendar:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M7 3v4m10-4v4M4 10h16"/>',
  mic:'<rect x="9" y="3" width="6" height="12" rx="3"/><path d="M5 11a7 7 0 0 0 14 0m-7 7v3m-3 0h6"/>',
  star:'<path d="m12 3 2.7 5.6 6.3.9-4.5 4.4 1.1 6.2-5.6-3-5.6 3 1.1-6.2L3 9.5l6.3-.9Z"/>',
  panel:'<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
  cursor:'<path d="m6 4 12 10-6 1-2 5Z"/>', hand:'<path d="M7 13V8a2 2 0 0 1 4 0v3-6a2 2 0 0 1 4 0v6-3a2 2 0 0 1 4 0v6a7 7 0 0 1-13 4l-2-3a2 2 0 0 1 3-2l1 1"/>',
  grid:'<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
  play:'<path d="m8 5 11 7-11 7Z"/>', copy:'<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 5V4H4v12h1"/>',
  branch:'<circle cx="7" cy="6" r="2"/><circle cx="7" cy="18" r="2"/><circle cx="17" cy="7" r="2"/><path d="M7 8v8m0-2c6 0 10-1 10-5"/>',
  grip:'<path d="M9 7h.01m6 0h.01m-6 5h.01m6 0h.01m-6 5h.01m6 0h.01"/>'
};
export const icon = key => `<svg class="icon" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${paths[key]}</svg>`;
export const square = (key,label,attrs='') => `<button class="square" type="button" aria-label="${label}" ${attrs}>${icon(key)}</button>`;
export const output = root => q(root,'output');
export const on = (root, selector, type, callback) => q(root,selector).addEventListener(type,callback);
export const click = (root, selector, callback) => on(root,selector,'click',callback);
export const pressed = (button, yes) => button.setAttribute('aria-pressed',String(yes));
export const options = values => values.map(v=>`<option>${v}</option>`).join('');
export function checkGroup(parent, children) {
  const sync = () => {
    const selected = children.filter(child=>child.checked).length;
    parent.checked = selected===children.length;
    parent.indeterminate = selected>0 && !parent.checked;
  };
  parent.addEventListener('change',()=> { children.forEach(child=>child.checked=parent.checked); sync(); });
  children.forEach(child=>child.addEventListener('change',sync));
  sync();
}
export function popMenu(root, items, select) {
  const trigger = q(root,'[aria-haspopup=menu]'), panel = q(root,'[role=menu]');
  const buttons = qa(panel,'[role=menuitem]');
  const focus = n => buttons[(n+buttons.length)%buttons.length].focus();
  panel.addEventListener('toggle', () => trigger.setAttribute('aria-expanded', String(panel.matches(':popover-open'))));
  trigger.addEventListener('keydown', e=>{
    if (!['ArrowDown','ArrowUp'].includes(e.key)) return;
    e.preventDefault();
    if (!panel.matches(':popover-open')) panel.showPopover();
    focus(e.key==='ArrowDown'?0:buttons.length-1);
  });
  trigger.addEventListener('click', () => queueMicrotask(()=>{ if (panel.matches(':popover-open')) focus(0); }));
  panel.addEventListener('keydown', e=>{
    const index = buttons.indexOf(document.activeElement);
    const target = {ArrowUp:index-1,ArrowDown:index+1,Home:0,End:buttons.length-1}[e.key];
    if (target!==undefined) { e.preventDefault(); focus(target); }
    if (e.key==='Escape' || e.key==='Tab') {
      panel.hidePopover();
      trigger.focus();
      if (e.key==='Escape') e.preventDefault();
    }
  });
  buttons.forEach((b,n)=>b.addEventListener('click',()=>{ select(items[n]); panel.hidePopover(); trigger.focus(); }));
}
export const menu = (id, items) => `<div id="${id}" class="popup menu" popover="auto" role="menu" aria-label="示例菜单">${items.map(([label,key])=>`<button type="button" role="menuitem" tabindex="-1">${key?icon(key):''}<span>${label}</span></button>`).join('')}</div>`;
export const dates = {
  first: new Date(2026,10,1), selected: new Date(2026,10,22),
  label: d=>`${d.getFullYear()} 年 ${d.getMonth()+1} 月`,
  value: d=>`${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`
};
export const calendar = () => `<div class="calendar"><div class="calendar-head">${square('left','上个月','data-prev')}<strong></strong>${square('right','下个月','data-next')}</div><div class="days"><div class="week-head">${[...'一二三四五六日'].map(d=>`<span>${d}</span>`).join('')}</div><div class="day-grid"></div></div></div>`;
export function bindCalendar(root, onSelect) {
  let current = dates.first, selected = dates.selected;
  const head = q(root,'.calendar-head strong'), grid = q(root,'.day-grid');
  function draw(focus) {
    const year=current.getFullYear(), month=current.getMonth();
    head.textContent=dates.label(current);
    const offset=(current.getDay()+6)%7;
    const days=new Date(year,month+1,0).getDate();
    grid.innerHTML=Array.from({length:offset},()=>'<span aria-hidden="true"></span>').join('')+
      Array.from({length:days},(_,i)=>{
        const value=dates.value(new Date(year,month,i+1));
        return `<button type="button" data-day="${i+1}" aria-label="${value}" aria-pressed="${value===dates.value(selected)}">${i+1}</button>`;
      }).join('');
    if (focus) q(grid,`[data-day="${focus}"]`).focus();
  }
  const move = amount => { current=new Date(current.getFullYear(),current.getMonth()+amount,1); draw(); };
  click(root,'[data-prev]',()=>move(-1));
  click(root,'[data-next]',()=>move(1));
  grid.addEventListener('click',e=>{
    const day=e.target.closest('[data-day]');
    if (!day) return;
    selected=new Date(current.getFullYear(),current.getMonth(),Number(day.dataset.day));
    draw(day.dataset.day);
    onSelect(dates.value(selected));
  });
  draw();
}
