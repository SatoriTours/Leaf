import {mount, icon, square, q, qa, click, on, output, options, esc, calendar, bindCalendar, dates} from './widgets.js';

const cities=['北京','上海','广州','杭州','深圳','成都'];
const otpDigits = s => s.replace(/\D/g,'');
export default {
Input: mount(`<div class="fields"><label class="field">默认<input placeholder="输入项目名称"></label><label class="field">焦点示例<input class="focus-example" value="北岸设计"></label><label class="field">邮箱<input type="email" value="name@example" aria-invalid="true" aria-describedby="input-error"><small class="error-text" id="input-error">请输入完整的邮箱地址</small></label><label class="field">禁用<input value="不可编辑" disabled></label></div>`,root=>{
  const mail=q(root,'[type=email]'), hint=q(root,'.error-text');
  const check=()=>{const valid=/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(mail.value);mail.setAttribute('aria-invalid',String(!valid));hint.hidden=valid;};
  mail.addEventListener('input',check);
}),
Textarea: mount('<label class="field">项目备注<textarea maxlength="120" rows="3" placeholder="最多 120 字">周五前检查主题与布局。\n先对照浅色，再核对深色。</textarea></label><output class="right-align"></output>',root=>{
  const field=q(root,'textarea');const draw=()=>output(root).textContent=field.value.length+' / 120';
  field.addEventListener('input',draw);draw();
}),
Editor: mount(`<div class="editor"><div class="between"><span>${icon('file')} theme.json</span><span>JSON</span></div><div class="code"><pre aria-hidden="true"></pre><textarea aria-label="样例代码" spellcheck="false" wrap="off" rows="5">{
  "accent": "#245de7",
  "radius": 6,
  "mode": "light"
}</textarea></div><output></output></div>`,root=>{
  const field=q(root,'textarea'), nums=q(root,'pre');
  const draw=()=>{const count=field.value.split('\n').length;nums.textContent=Array.from({length:count},(_,i)=>i+1).join('\n');output(root).textContent=`${count} 行 · ${field.value.length} 字符`;};
  field.oninput=draw;field.onscroll=()=>nums.scrollTop=field.scrollTop;draw();
}),
Select: mount(`<div class="stack"><label class="field">工作区<select><option value="" selected disabled>请选择工作区</option>${options(['设计','开发','验收'])}<option disabled>归档（禁用）</option></select></label><output>尚未选择工作区</output></div>`,root=>on(root,'select','change',e=>output(root).textContent='当前工作区：'+e.target.value)),
Combobox: mount(id=>`<div class="combo field"><label for="${id}-city">常用办公地</label><span class="combo-field"><input id="${id}-city" role="combobox" aria-autocomplete="list" aria-expanded="false" aria-controls="${id}-list" autocomplete="off" placeholder="搜索城市，如「杭」">${square('down','显示城市选项')}</span><div id="${id}-list" class="combo-list" role="listbox" aria-label="办公地选项" hidden></div></div><output>尚未选择城市</output>`,root=>{
  const field=q(root,'input'), list=q(root,'[role=listbox]');
  let active=-1, matches=[];
  function close(){list.hidden=true;field.setAttribute('aria-expanded','false');field.removeAttribute('aria-activedescendant');active=-1;}
  function mark(n){
    active=n;
    qa(list,'[role=option]').forEach((b,i)=>b.setAttribute('aria-selected',String(i===n)));
    if (n<0) field.removeAttribute('aria-activedescendant');
    else field.setAttribute('aria-activedescendant',list.id+'-'+n);
  }
  function draw(all=false){
    matches=cities.filter(v=>all||v.includes(field.value.trim()));
    list.innerHTML=matches.map((v,i)=>`<div role="option" id="${list.id}-${i}" data-option="${i}" aria-selected="false">${v}</div>`).join('')||'<div class="combo-empty">没有匹配城市</div>';
    list.hidden=false;field.setAttribute('aria-expanded','true');mark(-1);
  }
  const choose=n=>{field.value=matches[n];output(root).textContent='当前办公地：'+field.value;close();field.focus();};
  field.oninput=()=>{output(root).textContent='输入尚未选定';draw();};
  field.onkeydown=e=>{
    if(e.key==='Escape'&&!list.hidden){close();e.preventDefault();}
    if(e.key==='Enter'&&!list.hidden&&active>=0){choose(active);e.preventDefault();}
    if(!['ArrowDown','ArrowUp'].includes(e.key)) return;
    e.preventDefault();
    if(list.hidden) draw();
    if(!matches.length) return;
    mark(active<0?(e.key==='ArrowDown'?0:matches.length-1):(active+(e.key==='ArrowDown'?1:-1)+matches.length)%matches.length);
  };
  q(root,'button').onclick=()=>{ if(list.hidden){draw(true);field.focus();} else close();};
  list.onpointerdown=e=>e.preventDefault();
  list.onclick=e=>{const option=e.target.closest('[data-option]');if(option)choose(Number(option.dataset.option));};
  root.addEventListener('focusout',e=>{if(!root.contains(e.relatedTarget))close();});
}),
NumberInput: mount(`<div class="stack"><label class="field" for="qty-demo">副本数量</label><div class="number-step split">${square('minus','减少','data-minus')}<input id="qty-demo" type="number" inputmode="numeric" value="3" min="0" max="10" step="1">${square('plus','增加','data-plus')}</div><small>范围 0–10 · 也可直接键入</small></div>`,root=>{
  const field=q(root,'input'), dec=q(root,'[data-minus]'), inc=q(root,'[data-plus]');
  const value=()=>Math.min(10,Math.max(0,Math.round(field.valueAsNumber||0)));
  const draw=()=>{dec.disabled=value()===0;inc.disabled=value()===10;};
  const update=n=>{field.value=Math.min(10,Math.max(0,value()+n));draw();};
  dec.onclick=()=>update(-1);inc.onclick=()=>update(1);field.oninput=draw;field.onchange=()=>update(0);draw();
}),
DatePicker: mount(id=>`<div class="stack"><label for="${id}-date">截止日期</label><div class="split date-field"><input id="${id}-date" value="${dates.value(dates.selected)}" readonly>${square('calendar','打开日期选择器',`popovertarget="${id}-popup" aria-expanded="false"`)}</div><div class="popup date-popup" id="${id}-popup" popover>${calendar()}</div><small>点击日历图标，选择任意一天。</small></div>`,root=>{
  const panel=q(root,'.popup'), field=q(root,'input'), trigger=q(root,'[popovertarget]');
  panel.addEventListener('toggle',()=>trigger.setAttribute('aria-expanded',String(panel.matches(':popover-open'))));
  bindCalendar(panel,value=>{field.value=value;panel.hidePopover();trigger.focus();});
}),
TimeField: mount('<div class="stack"><label class="field">提醒时间<input type="time" value="09:30"></label><div class="row"><button type="button" data-time="09:00">09:00</button><button type="button" data-time="14:30">14:30</button><button type="button" data-time="18:00">18:00</button></div><output>当前时间：09:30</output></div>',root=>{
  const field=q(root,'input'),draw=()=>output(root).textContent=field.value?'当前时间：'+field.value:'请选择提醒时间';
  qa(root,'button').forEach(b=>b.onclick=()=>{field.value=b.dataset.time;draw();});field.onchange=draw;
}),
OtpInput: mount(`<div class="otp-row" role="group" aria-label="六位验证码">${Array.from({length:6},(_,i)=>`<input type="text" inputmode="numeric" aria-label="第 ${i+1} 位" autocomplete="off" value="${i<2?[2,7][i]:''}">`).join('')}</div><output>已输入 2 / 6 位</output>`,root=>{
  const cells=qa(root,'input');
  const draw=()=>{const n=cells.filter(f=>f.value).length;output(root).textContent=n===6?'已填满 6 位（未验证）':`已输入 ${n} / 6 位`;};
  function fill(i,text){
    const digits=otpDigits(text);
    if(!digits){cells[i].value='';draw();return;}
    [...digits.slice(0,cells.length-i)].forEach((v,j)=>cells[i+j].value=v);
    cells[Math.min(i+digits.length,cells.length-1)].focus();draw();
  }
  cells.forEach((cell,i)=>{
    cell.onfocus=()=>cell.select();
    cell.oninput=()=>fill(i,cell.value);
    cell.onpaste=e=>{e.preventDefault();const text=otpDigits(e.clipboardData.getData('text'));if(text)fill(text.length===6?0:i,text);};
    cell.onkeydown=e=>{
      if(e.key==='Backspace'&&!cell.value&&i>0){e.preventDefault();cells[i-1].value='';cells[i-1].focus();draw();}
      if(e.key==='ArrowLeft'&&i>0){e.preventDefault();cells[i-1].focus();}
      if(e.key==='ArrowRight'&&i<5){e.preventDefault();cells[i+1].focus();}
    };
  });
}),
Speech: mount(`<div class="stack"><div class="speech-indicator"><span>${icon('mic')}</span><div class="wave" aria-hidden="true">${'<i></i>'.repeat(9)}</div><small>待命</small></div><output aria-live="polite">尚无转写</output><button type="button">${icon('mic')} 模拟开始</button></div>`,root=>{
  let state=0; const lamp=q(root,'.speech-indicator');
  click(root,'button',e=>{
    state=(state+1)%3;lamp.dataset.state=state;
    q(lamp,'small').textContent=['待命','模拟监听','已完成'][state];
    output(root).textContent=['尚无转写','… 正在模拟转写','转写样例：检查今天的设计草稿。'][state];
    e.currentTarget.innerHTML=icon(state===1?'check':'mic')+' '+['模拟开始','结束并转写','重置'][state];
  });
}),
ColorPicker: mount(`<div class="stack"><label class="field">强调色<span class="color-field"><input type="color" value="#245de7"><output>#245DE7</output></span></label><div class="row swatches">${['#245de7','#278c70','#9757c9','#be6231','#e3b932'].map(c=>`<button type="button" data-color="${c}" style="--swatch:${c}" aria-label="颜色 ${c}" aria-pressed="false"></button>`).join('')}</div></div>`,root=>{
  const picker=q(root,'input'), buttons=qa(root,'button');
  const draw=()=>{output(root).textContent=picker.value.toUpperCase();buttons.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.color===picker.value)));};
  picker.oninput=draw;
  buttons.forEach(b=>b.onclick=()=>{picker.value=b.dataset.color;draw();});draw();
}),
Form: mount(id=>`<form class="stack" novalidate><label class="field">项目名称 <input name="name" required placeholder="必填"></label><label class="field">联系人邮箱 <input name="email" type="email" required placeholder="you@example.com"></label><p class="error-text" id="${id}-form-error" role="alert" hidden></p><button type="submit" class="primary">提交本地表单</button><output aria-live="polite"></output></form>`,root=>{
  const form=q(root,'form'), error=q(root,'.error-text');
  const update=()=>{qa(form,'input').forEach(f=>{f.removeAttribute('aria-invalid');f.removeAttribute('aria-describedby');});error.hidden=true;output(root).textContent='';};
  form.oninput=update;
  form.onsubmit=e=>{
    e.preventDefault();update();
    const name=form.elements.namedItem('name'), email=form.elements.namedItem('email');
    const invalid=!name.value.trim()?name:(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.value)?email:null);
    if(invalid){invalid.setAttribute('aria-invalid','true');invalid.setAttribute('aria-describedby',error.id);error.textContent=invalid===name?'请输入项目名称。':'请输入完整的邮箱地址。';error.hidden=false;invalid.focus();return;}
    output(root).textContent='本地校验通过：'+name.value.trim();
  };
}),
};
