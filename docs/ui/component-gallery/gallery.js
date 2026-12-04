import {icon, esc, theme, q, qa} from './widgets.js';
import base from './basic.js';
import forms from './forms.js';
import layout from './layout.js';
import advanced from './advanced.js';

const demos = {...base, ...forms, ...layout, ...advanced};
const categories = ['基础','表单','布局','高级'];
const themeButton = q(document, '#theme');
const view = q(document, '#view');
let category = '基础', query = '', manifest = [];
let catalogScroll = 0, returning = false;

function updateThemeButton() {
  const dark = document.documentElement.dataset.theme === 'dark';
  themeButton.innerHTML = icon(dark?'sun':'moon') + (dark?' 浅色':' 深色');
  themeButton.setAttribute('aria-label', dark?'切换至浅色主题':'切换至深色主题');
}
try { if (localStorage.getItem('leaf-gallery-theme') === 'dark') theme('dark'); } catch {}
updateThemeButton();
themeButton.addEventListener('click', () => theme(document.documentElement.dataset.theme === 'dark'?'light':'dark'));
document.addEventListener('gallery-theme', updateThemeButton);
view.addEventListener('click', e => {
  if (e.target.closest('.card-link')) catalogScroll = window.scrollY;
  if (e.target.closest('.back')) returning = true;
});

function card(item, detail) {
  const card = document.createElement('article');
  card.className = 'card';
  card.dataset.component = item.name;
  const {name, zh, mode, description, href, note} = item;
  card.innerHTML = `<header class="card-header"><div><h${detail?2:3} ${detail?'tabindex="-1"':''}>${esc(zh)}</h${detail?2:3}><span class="english">${esc(name)}</span></div><span class="type" data-mode="${mode}">${mode}</span></header>
    <p class="description">${esc(description)}</p><div class="demo" id="example-${item.id}" aria-label="${esc(zh)}示例"></div>${note?`<p class="boundary">${icon('info')}${esc(note)}</p>`:''}
    ${detail?'':`<a class="card-link" href="${href}" aria-label="打开 ${esc(name)} 单项视图">单项视图 ${icon('right')}</a>`}`;
  demos[name](q(card,'.demo'));
  return card;
}

function catalog() {
  view.innerHTML = `<section aria-label="浏览组件" class="browser">
    <div class="browse-bar"><div class="categories" role="group" aria-label="分类筛选"></div>
    <div class="search">${icon('search')}<input id="query" type="search" aria-label="搜索组件" placeholder="搜索名称或说明" autocomplete="off"><button id="clear-search" type="button" class="ghost square" aria-label="清除搜索" hidden>${icon('close')}</button></div></div>
    <div class="list-heading"><h2></h2><p role="status"></p></div>
    <div class="grid"></div></section>`;
  const field = q(view,'#query'), clear = q(view,'#clear-search'), grid = q(view,'.grid');
  field.value = query;
  function results() {
    const words = query.trim().toLocaleLowerCase().split(/\s+/).filter(Boolean);
    const items = manifest.filter(i => (category === '全部' || category === i.category)
      && words.every(w=>[i.name,i.id,i.zh,i.description].join(' ').toLocaleLowerCase().includes(w)));
    q(view,'.list-heading h2').textContent = category==='全部'?'全部组件':category+'组件';
    q(view,'.list-heading p').textContent = `显示 ${items.length} 项 / 共 70 项`;
    clear.hidden = !query;
    grid.replaceChildren(...items.map(i=>card(i,false)));
    if (!items.length) grid.innerHTML = '<div class="empty"><strong>没有找到匹配组件</strong><p>试试英文名、中文名，或切换分类。</p><button type="button" class="reset-search">清除搜索</button></div>';
  }
  const group = q(view,'.categories');
  for (const label of ['全部',...categories]) {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = label;
    const count = label==='全部'?manifest.length:manifest.filter(i=>i.category===label).length;
    button.innerHTML += ` <span>${count}</span>`;
    button.setAttribute('aria-pressed',String(label===category));
    button.addEventListener('click', () => {
      category = label;
      qa(group,'button').forEach(b=>b.setAttribute('aria-pressed',String(b===button)));
      results();
    });
    group.append(button);
  }
  const clearQuery = () => { field.value = query = ''; results(); field.focus(); };
  field.addEventListener('input', () => { query = field.value; results(); });
  clear.addEventListener('click', clearQuery);
  grid.addEventListener('click', e=> { if (e.target.closest('.reset-search')) clearQuery(); });
  results();
}

function route(navigate = false) {
  const id = location.hash.slice(1);
  const item = manifest.find(x=>x.id===id);
  document.body.classList.toggle('detail',!!item);
  document.title = item?`${item.name} · Leaf 组件画廊`:'Leaf 组件画廊';
  if (item) {
    view.innerHTML = `<div class="breadcrumbs"><a class="back" href="#">${icon('left')} 返回画廊</a><span>/</span><span>${item.category}组件</span><span>/</span><span aria-current="page">${item.name}</span></div>`;
    view.append(card(item,true));
    if (navigate) q(view,'h2').focus({preventScroll:true});
    window.scrollTo(0,0);
  } else {
    catalog();
    if (id) {
      const message = document.createElement('p');
      message.className='notice';
      message.textContent='找不到该组件链接，已返回画廊。';
      view.prepend(message);
    }
    if (returning) window.scrollTo(0,catalogScroll);
  }
  returning = false;
}

try {
  const response = await fetch('./manifest.json');
  if (!response.ok) throw new Error('HTTP '+response.status);
  manifest = await response.json();
  if (manifest.length !== 70 || manifest.some(i=>typeof demos[i.name]!=='function')) throw new Error('组件清单缺少示例');
  route();
  window.addEventListener('hashchange',()=>route(true));
} catch (error) {
  console.error(error);
  view.innerHTML = '<p class="notice" role="alert">无法载入组件画廊。请通过预览地址打开并刷新页面。</p>';
}
