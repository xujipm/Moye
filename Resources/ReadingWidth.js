// These controls live outside <article>. The exported document keeps its own
// responsive layout, independent of the desktop's reading width.
function installReadingWidth(root,paper,send,position,rebuild) {
  const style=document.createElement('style')
  style.id='reader-layout'
  style.textContent=`
  :root {overflow-anchor:none}
  :root[data-ink-rail] {scrollbar-width:none}
  :root[data-ink-rail]::-webkit-scrollbar {width:0;display:none}
  li[data-pending]:empty::marker {color:transparent}
  :root article :is(a[href],input[type=checkbox],.code-sample button) {cursor:var(--moye-action,pointer)}
  img[data-picture] {cursor:zoom-in}
  article :is(th,td){cursor:text}
  article :is(th,td):hover {outline:1px solid color-mix(in srgb,var(--accent) 40%,transparent);outline-offset:-1px}
  .picture-grip {
    position:fixed;z-index:2147483647;transform:translate(-100%,-100%);
    border:0;border-radius:7px;background:rgba(0,0,0,.43);color:white;
    height:22px;min-width:22px;line-height:22px;text-align:center;
    cursor:ew-resize;padding:0;user-select:none;-webkit-user-select:none;touch-action:none;
    font:500 11.5px/22px -apple-system,sans-serif;font-variant-numeric:tabular-nums
  }
  .picture-grip:empty::after {display:block;content:"";margin:0 auto;transform:rotate(-45deg);
    width:12px;height:3px;border-top:1.5px solid white;border-bottom:1.5px solid white}
  .picture-grip:not(:empty) {min-width:68px;background:var(--title);color:var(--paper)}
  :root[data-measure] body>article {
    box-sizing:border-box!important;
    width:100%!important;
    max-width:calc(var(--measure) + 52px)!important;
    margin-inline:auto!important;
    padding-inline:26px!important
  }
  .reading-edge {
    position:fixed;z-index:2147483646;top:0;bottom:0;
    cursor:ew-resize;user-select:none;-webkit-user-select:none;
    touch-action:none;background:transparent;outline:none;
    --grip-y:50%;
  }
  .reading-edge::after {
    position:absolute;content:"";background:var(--ink);opacity:0;
    width:2px;height:24px;top:clamp(6px,calc(var(--grip-y) - 12px),100% - 30px);
    pointer-events:none;border-radius:2px;
    mask-image:linear-gradient(transparent,#000 35%,#000 56%,transparent)
  }
  .reading-edge.left::after {right:9px}
  .reading-edge.right::after {left:9px}
  html:not(.adjusting) .reading-edge:hover::after {opacity:.28}
  html.adjusting .reading-edge.active::after {background:var(--accent);opacity:.46}
  html:not(.adjusting) .reading-edge:focus-visible::after {opacity:.85;background:var(--accent)}
  html.adjusting,html.adjusting * {cursor:ew-resize!important; user-select:none!important;-webkit-user-select:none!important}
  .measure-readout {
    position:fixed;top:8px;pointer-events:none;z-index:2147483647;
    padding:2px 6px;border-radius:5px;border:1px solid var(--line);white-space:nowrap;
    font:500 11px/1.5 -apple-system,sans-serif;font-variant-numeric:tabular-nums;
    color:var(--muted);background:var(--paper)
  }
  @media (prefers-contrast:more) {
    :root article :is(a[href],input[type=checkbox],.code-sample button) {cursor:pointer}
    .reading-edge::after {width:3px;mask-image:none}
    html:not(.adjusting) .reading-edge:is(:hover,:focus-visible)::after,
    html.adjusting .reading-edge.active::after {opacity:1}
    .measure-readout {color:var(--ink)}
  }
  @media print{.reading-edge,.measure-readout{display:none!important}}
  `
  document.head.append(style)
  let size=0,drag=null,raf=0
  const badge=document.createElement('div')
  badge.className='measure-readout'
  badge.hidden=true
  document.body.append(badge)
  const grips=[]
  const max=()=>Math.max(144,root.clientWidth-52)
  const min=()=>Math.min(300,Math.max(144,max()-120))
  function bounds() {
    const box=paper.getBoundingClientRect(),css=getComputedStyle(paper)
    const left=box.left+parseFloat(css.paddingLeft),right=box.right-parseFloat(css.paddingRight)
    return {left,right,width:Math.round(right-left)}
  }
  function align() {
    const {left,right,width}=bounds()
    const viewport=root.clientWidth
    for (const grip of grips) {
      const isLeft=grip.dataset.side==='left'
      const space=isLeft?left:viewport-right
      const reserve=!isLeft && root.hasAttribute('data-ink-rail') ? 18 : 9
      const hot=Math.max(0,Math.min(82,space-reserve))
      grip.style.width=hot+'px'
      grip.style.left=(isLeft?left-hot-2:right+2)+'px'
      grip.setAttribute('aria-valuemin',String(min()))
      grip.setAttribute('aria-valuemax',String(max()))
      grip.setAttribute('aria-valuenow',String(width))
      grip.setAttribute('aria-valuetext',size===-1?'铺满预览区':width+' 像素')
    }
    if (drag?.moved) {
      badge.textContent=size===-1?'铺满':width+' px'
      badge.style.left=drag.direction<0?'12px':'auto'
      badge.style.right=drag.direction>0?'12px':'auto'
      badge.hidden=false
    }
  }
  function set(value) {
    size=value
    if(size===0) {
      delete root.dataset.measure
      root.style.removeProperty('--measure')
    } else {
      root.dataset.measure='custom'
      root.style.setProperty('--measure',size===-1?'100%':size+'px')
    }
    align()
  }
  function anchor() {
    if(scrollY<=1) return {y:0}
    if(scrollY+innerHeight>=root.scrollHeight-1) return {bottom:true}
    // Store the position within a paragraph, not its absolute pixel offset.
    // Long paragraphs can grow substantially as the column gets narrower.
    const x=root.clientWidth/2
    for(let y=Math.min(innerHeight/3,160);y>=0;y-=12) {
      const el=document.elementFromPoint(x,y)?.closest('[data-line]')
      if(!el) continue
      const box=el.getBoundingClientRect()
      if(box.height>0) return {el,y,part:(y-box.top)/box.height}
    }
    return {y:scrollY}
  }
  function change(value,mark) {
    if(value===size) return
    set(value)
    restore(mark)
  }
  function restore(mark) {
    if(mark.bottom) position(root.scrollHeight)
    else if(mark.el?.isConnected) {
      const box=mark.el.getBoundingClientRect()
      position(scrollY+box.top+box.height*mark.part-mark.y)
    } else if(!mark.el) position(mark.y)
  }
  function applyDrag() {
    raf=0
    if(!drag || !drag.moved) return
    const desired=Math.round(drag.width+drag.direction*2*(drag.x-drag.origin))
    if(desired===drag.width) {change(drag.original,drag.anchor);return}
    change(desired>=max()-2?-1:Math.max(min(),desired),drag.anchor)
  }
  function finish(cancel=false) {
    if(!drag) return
    if(raf) {cancelAnimationFrame(raf);raf=0}
    if(cancel) change(drag.original,drag.anchor)
    else if(drag.moved) {
      applyDrag()
      if(size!==drag.original) send('readingWidth',size)
    }
    const {grip,pointer}=drag
    drag=null
    if(grip.hasPointerCapture(pointer)) grip.releasePointerCapture(pointer)
    grip.classList.remove('active')
    badge.hidden=true
    root.classList.remove('adjusting')
    send('measuring',false)
    rebuild()
  }
  function commit(value) {
    change(value,anchor())
    send('readingWidth',value)
  }
  for(const side of ['left','right']) {
    const grip=document.createElement('div')
    const sign=side==='left'?-1:1
    grip.className='reading-edge '+side
    grip.dataset.side=side
    grip.setAttribute('role','separator')
    grip.setAttribute('aria-orientation','vertical')
    grip.setAttribute('aria-label',(sign===1?'右':'左')+'侧预览正文宽度')
    grip.setAttribute('aria-description','拖动或按方向键调整，双击恢复默认，Esc 取消')
    grip.tabIndex=0
    function track(e) {
      if(!drag || grip===drag.grip) grip.style.setProperty('--grip-y',Math.round(e.clientY)+'px')
    }
    function follow(e) {
      track(e)
      drag.x=e.clientX
      if(!drag.moved && Math.abs(drag.x-drag.origin)>=3) {
        drag.moved=true
        root.classList.add('adjusting')
        grip.classList.add('active')
        align()
      }
    }
    grip.addEventListener('pointerenter',track)
    grip.addEventListener('focus',()=>grip.style.removeProperty('--grip-y'))
    grip.addEventListener('pointerdown',e=>{
      if(e.button!==0 || drag) return
      e.preventDefault()
      if(e.detail===2) return
      const first=bounds()
      drag={grip,pointer:e.pointerId,origin:e.clientX,x:e.clientX,width:first.width,
        direction:sign,original:size,anchor:anchor(),moved:false}
      if(e.isTrusted) grip.setPointerCapture(e.pointerId)
      track(e)
      send('measuring',true)
    })
    grip.addEventListener('pointermove',e=>{
      if(!drag) {track(e);return}
      if(e.pointerId!==drag.pointer) return
      const firstMove=!drag.moved
      follow(e)
      if(!drag.moved) return
      if(firstMove || document.hidden) applyDrag()
      else if(!raf) raf=requestAnimationFrame(applyDrag)
    })
    grip.addEventListener('pointerup',e=>{
      if(drag && e.pointerId===drag.pointer) {
        follow(e)
        finish()
      }
    })
    grip.addEventListener('dblclick',e=>{e.preventDefault();commit(0)})
    grip.addEventListener('pointercancel',()=>finish(true))
    grip.addEventListener('lostpointercapture',()=>finish())
    grip.addEventListener('keydown',e=>{
      const step=e.shiftKey?80:16
      if(e.key==='Enter' || e.key==='Home') commit(0)
      else if(e.key==='End') commit(-1)
      else if(e.key==='ArrowRight'||e.key==='ArrowLeft'){
        const desired=bounds().width+sign*(e.key==='ArrowRight'?step:-step)
        commit(desired>=max()?-1:Math.max(min(),desired))
      } else return
      e.preventDefault()
    })
    document.body.append(grip)
    grips.push(grip)
  }
  window.addEventListener('keydown',e=>{if(e.key==='Escape'&&drag){finish(true);e.preventDefault()}})
  window.moyeCancelMeasure=()=>{finish(true);window.moyeCancelPicture?.()}
  window.addEventListener('blur',()=>finish(true))
  window.addEventListener('resize',align)
  new ResizeObserver(align).observe(paper)
  window.moyeMeasure=value=>{if(!drag) change(value,anchor())}
  window.moyeStepMeasure=delta=>{
    if(drag) return
    const width=bounds().width
    if((delta>0 && width>=max()) || (delta<0 && width<=min())) return
    commit(width+delta>=max()?-1:Math.max(min(),width+delta))
  }
  align()
  return {anchor,restore}
}
