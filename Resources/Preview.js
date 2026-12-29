(() => {
  const root=document.documentElement, paper=document.querySelector('article')
  let ticket=0
  const send = (kind,value) => window.webkit.messageHandlers.moye.postMessage({kind,value,ticket})
  const codeTools=installCodeTools(paper,send)
  let revision=0, points=[], lines=0, syncing=false, suppress=0, lastPosition=null
  let pendingItem=null
  // Only mask the marker at the active, empty list item in split view. The
  // item still occupies a line, so entering the first character can't move
  // the next paragraph. In particular, never renumber ordered lists.
  window.moyePendingItem=line=>{
    pendingItem?.removeAttribute('data-pending')
    pendingItem=null
    if(Number.isInteger(line) && line>=0){
      pendingItem=paper.querySelector('li[data-line="'+line+'"]:empty')
      pendingItem?.setAttribute('data-pending','')
    }
  }
  let assets=Promise.resolve(), cache=new Map(), previousFolder='', opening=null
  // Loading a local image replaces its URL with data. Compare against the small
  // original template so unrelated typing doesn't remove and decode it again.
  const imageBlocks=new WeakMap(), imageJobs=new WeakMap()
  const limit = () => Math.max(0,root.scrollHeight-innerHeight)
  const viewport={width:innerWidth,height:innerHeight,offset:0,range:0}
  const resized=()=>viewport.width!==innerWidth || viewport.height!==innerHeight
  // Reading mode can mark all visible sections without changing the scroll
  // pin used to return to the editor. Reuse the existing source-line map.
  let watching=false, lastPage=null, headingBoxes=[]
  // The current section can start well above the screen. Use heading
  // rectangles, not a scroll percentage, to identify the titles in view.
  // This is two binary searches over the render pass, no DOM reads on scroll.
  function firstBeyond(edge,axis){
    let lo=0, hi=headingBoxes.length
    while(lo<hi){
      const mid=(lo+hi)>>1
      if(headingBoxes[mid][axis]<=edge) lo=mid+1
      else hi=mid
    }
    return lo
  }
  let rail=false
  function reportPage(y,manual=false){
    if(rail) send('rail',[y,innerHeight,viewport.range+innerHeight,
      Math.floor(interpolate(y+Math.min(160,innerHeight/3),1)),Number(manual)])
    if(!watching && !manual && !lastPage) return
    const start=Math.floor(interpolate(y+4,1))
    // Source points are anchored 28px above each block. Use the same
    // bottom edge as the heading rectangles, including partial titles.
    const end=Math.floor(interpolate(y+innerHeight-4-28,1))
    const first=firstBeyond(y+4,1), after=firstBeyond(y+innerHeight-4,0)
    const page=[start,Math.max(start,end),first,Math.max(first,after),Number(y>0 && y>=viewport.range-1)]
    // The sync anchor and the measured page must arrive together. Reflow
    // can resize that page without being a new scroll gesture.
    if(!manual && lastPage && page.every((n,i)=>n===lastPage[i])) return
    lastPage=page
    if(manual) send('scroll',readingPin().concat(page))
    else send('pageRange',page)
  }
  window.moyeWatchPage=enabled=>{
    watching=enabled
    lastPage=null
    if(watching) rebuild()
  }
  function rebuild(){
    if(root.classList.contains('adjusting')) return
    // WebKit can scroll during a resize before the new block positions arrive.
    // Map the previous reading position through the old table first.
    const reflow=resized() && points.length>1
    const oldY=viewport.offset, pinned=oldY>1 && oldY>=viewport.range-1
    const focus=Math.min(160,viewport.height/3)
    const line=reflow?interpolate(oldY+focus,1):0
    const height=root.scrollHeight, offset=scrollY-28
    points=[[0,0]]
    headingBoxes=[]
    for (const el of paper.querySelectorAll('[data-line]')) {
      const rect=el.getBoundingClientRect()
      const line=Number(el.dataset.line), y=rect.top+offset
      if(/^H[1-6]$/.test(el.tagName)) headingBoxes.push([rect.top+scrollY,rect.bottom+scrollY])
      const last=points[points.length-1]
      if(line>last[0] && y>last[1] && y<height-56) points.push([line,y])
    }
    points.push([lines,Math.max(0,height-56)])
    viewport.width=innerWidth
    viewport.height=innerHeight
    viewport.range=Math.max(0,height-innerHeight)
    if(reflow) position(oldY<=1?0:pinned?viewport.range:interpolate(line,0)-Math.min(160,innerHeight/3))
    else reportPage(scrollY)
  }
  function interpolate(value,axis){
    if(points.length<2) return 0
    let lo=0, hi=points.length-1
    while(hi-lo>1) {
      const mid=(lo+hi)>>1
      if(points[mid][axis]<value) lo=mid
      else hi=mid
    }
    const j=1-axis, a=points[lo], b=points[hi]
    const t=Math.min(1,Math.max(0,value-a[axis])/Math.max(0.001,b[axis]-a[axis]))
    return a[j]+(b[j]-a[j])*t
  }
  function position(y){
    suppress=performance.now()+110
    const target=Math.min(limit(),Math.max(0,y))
    lastPosition=viewport.offset=target
    scrollTo(0,target)
    reportPage(target)
  }
  window.moyeUseRails=enabled=>{
    rail=enabled
    root.toggleAttribute('data-ink-rail',rail)
    rebuild()
  }
  window.moyeSeek=ratio=>{
    if(!Number.isFinite(ratio)) return
    resumeInput()
    scrollTo(0,ratio*limit())
    reflectScroll()
  }
  window.moyeSetSync=enabled=>{syncing=enabled}
  window.moyeScroll=(line,ratio,force=false,restore=false)=>{
    if(!syncing&&!force&&!restore) return
    if(!watching) lastPage=null
    opening=null
    if(force) position(interpolate(line,0))
    else if (ratio<0.001 || ratio>0.999) position(ratio*limit())
    else {
      const nominal=ratio*limit()
      const anchored=interpolate(line,0)-ratio*Math.max(0,innerHeight-56)
      const blend=Math.min(1,limit()/innerHeight,ratio*12,(1-ratio)*12)
      position(nominal+(anchored-nominal)*blend)
    }
  }
  // WebKit already coalesces scroll events. A second animation frame can be
  // suspended when the window is occluded and must not gate the editor bridge.
  function readingPin(){
    const ratio=Math.max(0,Math.min(1,scrollY/limit()))
    return [interpolate(scrollY+ratio*Math.max(0,innerHeight-56),1),ratio]
  }
  // A mode change may arrive before the scroll event. Only hand off a
  // movement which the native pane hasn't already sent or received.
  window.moyePendingPosition=()=>{
    if(!syncing || limit()<=0 || Math.abs(scrollY-viewport.offset)<1) return null
    if(lastPosition!==null && Math.abs(scrollY-lastPosition)<1) return null
    return readingPin()
  }
  function reflectScroll(){
    if(resized()) {rebuild();return}
    if(limit()<=0) return
    if(lastPosition!==null && Math.abs(scrollY-lastPosition)<1) return
    // Only split view needs a grace period to prevent a scroll echo.
    // In preview a second scroll may arrive immediately after a jump.
    // The exact target was already filtered out above.
    if(!watching && performance.now()<suppress) return
    if(Math.abs(scrollY-viewport.offset)<0.01) return
    lastPosition=opening=null
    viewport.offset=scrollY
    reportPage(scrollY,true)
  }
  window.addEventListener('scroll',reflectScroll,{passive:true})
  // Occluded WebKit windows can coalesce the final scroll indefinitely.
  // On return only report an actual movement, never echo an editor pin.
  function resumeScroll(){
    if(Math.abs(scrollY-viewport.offset)<1) return
    suppress=0
    reflectScroll()
  }
  document.addEventListener('visibilitychange',()=>{if(!document.hidden) resumeScroll()})
  window.addEventListener('focus',resumeScroll)
  function resumeInput(){suppress=0;lastPosition=opening=null}
  window.addEventListener('wheel',resumeInput,{passive:true})
  window.addEventListener('pointerdown',resumeInput,{passive:true})
  window.addEventListener('keydown',event=>{
    if(['PageUp','PageDown','Home','End','ArrowUp','ArrowDown',' '].includes(event.key)) resumeInput()
  })
  new ResizeObserver(rebuild).observe(paper)
  window.addEventListener('resize',rebuild)
  const reading=installReadingWidth(root,paper,send,position,rebuild)
  let previousType=null
  const pictures=installPictures(paper,send,rebuild)
  function showImage(img) {
    const path=img.dataset.path
    img.removeAttribute('src')
    if (!cache.has(path)) cache.set(path,send('image',path).catch(()=>''))
    return cache.get(path).then(data=>{
      if (data) img.src=data
      else {
        cache.delete(path)
        const el=document.createElement('span')
        el.className='missing'
        el.textContent=(/^https?:/i.test(path)?'未载入远程图片':'未找到图片')+' · '+(img.alt||path)
        if (img.alt && !/^https?:/i.test(path)){
          const file=document.createElement('small')
          file.textContent=path
          el.append(file)
        }
        el.title=path
        img.replaceWith(el)
      }
    })
  }
  window.moyeUpdate=(source,opts)=>{
    pictures.reset()
    const current=++revision
    ticket=opts.ticket
    if(watching || opts.trackOutline) lastPage=null
    watching=opts.trackOutline
    if(opts.opening) opening=opts.opening
    syncing=opts.sync
    rail=opts.inkRail
    root.toggleAttribute('data-ink-rail',rail)
    // A type change can move a paragraph by several screenfuls. Save its
    // fraction before touching CSS. Ordinary typing keeps the cheaper pixel path.
    const reflow=previousType && ['theme','size','bodyFont','headingFont','codeFont','leading','css']
      .some(key=>opts[key]!==previousType[key])
    const mark=reflow && !opening ? reading.anchor() : null
    previousType=opts
    if(root.dataset.theme!==opts.theme) root.dataset.theme=opts.theme
    if(root.dataset.dark!==String(opts.dark)) root.dataset.dark=String(opts.dark)
    if(root.style.getPropertyValue('--size')!==opts.size+'px') root.style.setProperty('--size',opts.size+'px')
    const leading=String(opts.leading || 1.82)
    if(root.style.getPropertyValue('--leading')!==leading) root.style.setProperty('--leading',leading)
    const family=(name,base)=>name && name!=='system' ? JSON.stringify(name)+','+base:base
    const prose=family(opts.bodyFont,'-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif')
    const mono=family(opts.codeFont,'ui-monospace,"SF Mono",Menlo,monospace')
    const heading=opts.headingFont===opts.bodyFont ? prose : family(opts.headingFont,prose)
    for(const [key,font] of [['--body',prose],['--head',heading],['--mono',mono]]){
      if(root.style.getPropertyValue(key)!==font) root.style.setProperty(key,font)
    }
    const custom=document.getElementById('custom')
    if(custom.textContent!==opts.css) custom.textContent=opts.css
    const reloadImages=previousFolder!==opts.folder || opts.reload
    if(reloadImages || cache.size>30) cache.clear()
    previousFolder=opts.folder
    const y=scrollY
    const result=window.moyeRender(source,opts.external)
    lines=source.split('\n').length
    suppress=performance.now()+130
    const staging=document.createElement('template')
    staging.innerHTML=result.html
    codeTools.prepare(staging.content)
    for(const table of staging.content.querySelectorAll('table')){
      const wrap=document.createElement('div')
      wrap.className='table-wrap'
      if(table.rows[0]?.cells.length>=5) table.classList.add('wide')
      if(table.rows[0]?.cells.length>=8) table.classList.add('dense')
      table.replaceWith(wrap)
      wrap.append(table)
    }
    window.moyePendingItem(-1)
    const incoming=[...staging.content.childNodes]
    const before=[...paper.childNodes]
    for(let i=0;i<incoming.length;i++){
      const old=before[i], next=incoming[i]
      const template=imageBlocks.get(old)
      if(old && !(template && reloadImages) && next.isEqualNode(template||old)) continue
      if(next.querySelector?.('img[data-path]')) imageBlocks.set(next,next.cloneNode(true))
      if(old) old.replaceWith(next)
      else paper.append(next)
    }
    for(let i=incoming.length;i<before.length;i++) before[i].remove()
    const jobs=[...paper.querySelectorAll('img')].map(img=>{
      if(!imageJobs.has(img)) {
        const request=img.hasAttribute('data-path')?showImage(img):Promise.resolve()
        imageJobs.set(img,request.then(()=>img.isConnected?img.decode().catch(()=>{}):undefined))
      }
      return imageJobs.get(img)
    })
    if(!opts.previewOnly) window.moyePendingItem(opts.pendingItem)
    paper.classList.toggle('blank',opts.previewOnly && !source.length)
    rebuild()
    if(mark && (!mark.el || mark.el.isConnected)) reading.restore(mark)
    else position(y)
    assets=Promise.all(jobs).then(()=>{
      if(current!==revision) return
      if(jobs.length) rebuild()
      if(opening) window.moyeScroll(opening[0],opening[1],false,true)
    })
    return {headings:result.headings,items:result.items}
  }
  paper.addEventListener('change',e=>{
    if(e.target.matches('input[data-task]')) send('task',Number(e.target.dataset.task))
  })
  paper.addEventListener('click',e=>{
    const a=e.target.closest('a')
    if(!a) return
    e.preventDefault()
    const href=a.getAttribute('href')||''
    if (href.startsWith('#')) {
      try {document.getElementById(decodeURIComponent(href.slice(1)))?.scrollIntoView()} catch {}
    } else if(/^https?:\/\/|^mailto:/i.test(href)) send('link',href)
    else if(/\.(md|markdown|mdown|txt)$/i.test(href)) send('document',href)
  })
  // The input and actions live in the AppKit view above the clicked cell.
  // No editable HTML, temporary markers or controls enter the export.
  let focusedCell=null, cellFrame=0
  function reportCell(cell,kind){
    if(!cell || !cell.parentElement.hasAttribute('data-line')) {send(kind,[]);return}
    const box=cell.getBoundingClientRect()
    const wrap=(cell.closest('.table-wrap')||cell.closest('table')).getBoundingClientRect()
    const scale=window.visualViewport?.scale||1
    const x=window.visualViewport?.offsetLeft||0,y=window.visualViewport?.offsetTop||0
    send(kind,[Number(cell.parentElement.dataset.line),cell.cellIndex,
      (box.left-x)*scale,(box.top-y)*scale,box.width*scale,box.height*scale,
      (wrap.left-x)*scale,(wrap.top-y)*scale,wrap.width*scale,wrap.height*scale])
  }
  window.moyeCell=(line,column,reveal)=>{
    focusedCell=line<0?null:{line,column}
    if(!focusedCell) return
    const cell=paper.querySelector('tr[data-line="'+line+'"]')?.cells[column]
    if(cell && reveal){
      cell.scrollIntoView({block:'nearest',inline:'nearest',behavior:'instant'})
      const wrap=cell.closest('.table-wrap')
      if(wrap && column>0 && wrap.scrollLeft>0){
        const dx=cell.getBoundingClientRect().left-cell.parentElement.cells[0].getBoundingClientRect().right
        if(dx<0) wrap.scrollLeft+=dx-2
      }
    }
    reportCell(cell,'tableFrame')
  }
  function layoutCell(){
    if(!focusedCell||cellFrame) return
    cellFrame=requestAnimationFrame(()=>{
      cellFrame=0
      if(focusedCell) window.moyeCell(focusedCell.line,focusedCell.column,false)
    })
  }
  window.addEventListener('scroll',layoutCell,{capture:true,passive:true})
  window.addEventListener('resize',layoutCell)
  new ResizeObserver(layoutCell).observe(paper)
  paper.addEventListener('pointerover',e=>reportCell(e.target.closest('td,th'),'tableHover'))
  paper.addEventListener('click',e=>{
    if(e.target.closest('a,input,button,img') || e.altKey || e.shiftKey || e.metaKey || getSelection()?.toString()) return
    const cell=e.target.closest('td,th')
    if(cell && cell.parentElement.hasAttribute('data-line')){
      send('table',[Number(cell.parentElement.dataset.line),cell.cellIndex])
    }
  })
  paper.addEventListener('dblclick',e=>{
    if(e.target.closest('a,input,button,img')) return
    const cell=e.target.closest('td,th')
    if(cell && cell.parentElement.hasAttribute('data-line')){
      e.preventDefault()
      getSelection()?.removeAllRanges()
      send('table',[Number(cell.parentElement.dataset.line),cell.cellIndex])
      return
    }
    if(getSelection()?.toString()) return
    const block=e.target.closest('[data-line]')
    if(block) send('jump',Number(block.dataset.line))
  })
  window.moyeReady=async()=>{await assets;return true}
  window.moyeExport=async(title)=>{
    await assets
    const doc=document.implementation.createHTMLDocument(title)
    doc.documentElement.lang='zh-CN'
    doc.documentElement.dataset.theme=root.dataset.theme
    doc.documentElement.dataset.dark='false'
    doc.documentElement.style.setProperty('--size',root.style.getPropertyValue('--size'))
    for(const key of ['--body','--head','--mono','--leading']) doc.documentElement.style.setProperty(key,root.style.getPropertyValue(key))
    doc.head.insertAdjacentHTML('afterbegin','<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="referrer" content="no-referrer">')
    for(const style of document.querySelectorAll('style:not(#reader-layout)')){
      const safe=style.cloneNode(true)
      safe.textContent=safe.textContent.replace(/</g,'\\3c ')
      doc.head.append(safe)
    }
    const body=paper.cloneNode(true)
    codeTools.cleanExport(body)
    pictures.cleanExport(body)
    body.classList.remove('blank')
    body.querySelector('li[data-pending]')?.removeAttribute('data-pending')
    for (const el of body.querySelectorAll('input')) el.disabled=true
    for (const el of body.querySelectorAll('[data-path],[data-line],[data-task],[data-picture]')) {
      for(const k of ['path','line','task','picture']) delete el.dataset[k]
    }
    doc.body.append(body)
    return '<!doctype html>\n'+doc.documentElement.outerHTML
  }
})()

// The grip is a sibling of the article. Never persist temporary drag state
// into a file, the exported HTML or the text undo stack.
function installPictures(paper,send,rebuild){
  const handle=document.createElement('button')
  handle.className='picture-grip'
  handle.type='button'
  handle.hidden=true
  handle.title='拖动调整大小，双击还原'
  handle.setAttribute('aria-label','调整图片宽度')
  document.body.appendChild(handle)
  let picture=null, drag=null
  function align(){
    if(!picture?.isConnected) {handle.hidden=true;return}
    const r=picture.getBoundingClientRect()
    handle.style.top=r.bottom-5+'px'
    handle.style.left=r.right-5+'px'
    handle.hidden=!drag && (r.width<30||r.height<22)
  }
  function hover(e){
    if(drag||e.target===handle) return
    const img=e.target.closest?.('img[data-picture]')
    if(img!==picture){
      picture=img?.naturalWidth?img:null
      align()
    }
  }
  function original(img){
    if(!img||!drag) return
    if(drag.before===null) img.removeAttribute('width')
    else img.setAttribute('width',drag.before)
  }
  function finish(cancel){
    if(!drag) return
    const {id,next,initial,line}=drag
    const changed=next!==null && next!==initial
    if(cancel||!changed) original(picture)
    drag=null
    if(handle.hasPointerCapture(id)) handle.releasePointerCapture(id)
    handle.textContent=''
    send('measuring',false)
    if(!cancel && changed) send('picture',[line,next])
    align()
    rebuild()
  }
  function reset(){finish(true);picture=null;handle.hidden=true}
  window.moyeCancelPicture=()=>finish(true)
  document.addEventListener('pointerover',hover)
  document.addEventListener('pointerout',e=>{
    if(!drag && !e.relatedTarget) reset()
  })
  paper.addEventListener('click',e=>{
    const img=e.target.closest('img[data-picture]')
    if(img?.naturalWidth && !img.closest('a')){
      e.preventDefault()
      send('picture',[Number(img.dataset.picture),-1])
    }
  })
  handle.addEventListener('pointerdown',e=>{
    if(!picture||drag||e.button!==0) return
    e.preventDefault()
    drag={id:e.pointerId,x:e.clientX,initial:Math.round(picture.getBoundingClientRect().width),
          max:Math.min(4096,picture.parentElement.clientWidth),next:null,
          before:picture.getAttribute('width'),line:Number(picture.dataset.picture)}
    if(e.isTrusted) handle.setPointerCapture(e.pointerId)
    send('measuring',true)
  })
  handle.addEventListener('pointermove',e=>{
    if(!drag||drag.id!==e.pointerId) return
    const dx=e.clientX-drag.x
    if(drag.next===null && Math.abs(dx)<2) return
    const next=Math.min(drag.max,Math.max(48,Math.round(drag.initial+dx*2)))
    if(next===drag.next) return
    drag.next=next
    picture.setAttribute('width',String(next))
    handle.textContent=next+' px'
    align()
  })
  handle.addEventListener('pointerup',e=>{if(drag?.id===e.pointerId) finish(false)})
  handle.addEventListener('pointercancel',()=>finish(true))
  handle.addEventListener('lostpointercapture',()=>finish(true))
  handle.addEventListener('dblclick',e=>{
    if(picture && !drag){e.preventDefault();send('picture',[Number(picture.dataset.picture),0])}
  })
  handle.addEventListener('keydown',e=>{
    if(!picture||drag) return
    const step=e.key==='ArrowLeft'?-16:e.key==='ArrowRight'?16:0
    if(!step && e.key!=='Enter') return
    e.preventDefault()
    const width=Math.round(picture.getBoundingClientRect().width)
    const next=step?Math.max(48,Math.min(4096,picture.parentElement.clientWidth,width+step)):0
    send('picture',[Number(picture.dataset.picture),next])
  })
  window.addEventListener('keydown',e=>{
    if(e.key==='Escape'&&drag){e.preventDefault();finish(true)}
  })
  window.addEventListener('blur',reset)
  window.addEventListener('resize',reset)
  window.addEventListener('scroll',()=>{if(picture) align()},{passive:true})
  return {reset,cleanExport(body){
    if(drag) original(body.querySelector('img[data-picture="'+drag.line+'"]'))
  }}
}

// Reader-only controls. Keep them outside <code> so selection, accessibility,
// copying and export never include button captions, line numbers or markup.
function installCodeTools(paper,send) {
  const lines=new WeakMap()
  const icon='<svg aria-hidden="true" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.45"><rect x="6" y="6" width="9.5" height="9.5" rx="2"/><path d="M11.5 4v-.25c0-.97-.78-1.75-1.75-1.75h-6C2.78 2 2 2.78 2 3.75v6c0 .97.78 1.75 1.75 1.75H4"/></svg>'
  const done='<svg aria-hidden="true" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.7"><path d="M2.5 9.25 7 13.5 15.5 4.5"/></svg>'
  function button(name,kind){
    const b=document.createElement('button')
    b.className=kind
    b.type='button'
    b.title=name
    b.setAttribute('aria-label',name)
    b.innerHTML=icon
    return b
  }
  function prepare(root){
    for(const code of root.querySelectorAll('pre > code')){
      const box=document.createElement('div'),head=document.createElement('div'),label=document.createElement('span')
      const pre=code.parentElement
      box.className='code-sample'
      head.className='code-actions'
      label.className='code-language'
      const language=Array.from(code.classList).find(x=>x.startsWith('language-'))
      label.textContent=language ? language.slice(9) : ''
      const whole=button('复制整段代码','copy-code')
      whole.append('复制代码')
      const one=button('复制此行','copy-line')
      one.hidden=true
      head.append(whole)
      pre.replaceWith(box)
      if(label.textContent) box.append(label)
      box.append(pre,head,one)
    }
  }
  function cleanExport(root){
    for(const box of root.querySelectorAll('.code-sample')) box.replaceWith(box.querySelector('pre'))
  }
  function source(code){
    if(!lines.has(code)) lines.set(code,code.textContent.replace(/\n$/,'').split('\n'))
    return lines.get(code)
  }
  function hover(e){
    const box=e.target.closest('.code-sample')
    if(!box || e.target.closest('.copy-line')) return
    const code=box.querySelector('code'),one=box.querySelector('.copy-line')
    const r=code.getBoundingClientRect()
    const height=parseFloat(getComputedStyle(code).lineHeight)
    const index=Math.floor((e.clientY-r.top)/height)
    if(e.clientY<r.top || e.clientY>=r.bottom || index<0 || index>=source(code).length || !Number.isFinite(index)){
      one.hidden=true
      return
    }
    if(!one.hidden && +one.dataset.index===index) return
    one.innerHTML=icon
    one.dataset.index=String(index)
    one.title='复制第 '+(index+1)+' 行'
    one.setAttribute('aria-label',one.title)
    one.style.top=(r.top-box.getBoundingClientRect().top+(index+0.5)*height)+'px'
    box.classList.add('code-hover')
    one.hidden=false
  }
  paper.addEventListener('pointermove',hover)
  paper.addEventListener('pointerout',e=>{
    const box=e.target.closest('.code-sample')
    if(box && !box.contains(e.relatedTarget)) {
      box.classList.remove('code-hover')
      box.querySelector('.copy-line').hidden=true
    }
  })
  paper.addEventListener('click',async e=>{
    const button=e.target.closest('.copy-code,.copy-line')
    if(!button) return
    e.preventDefault()
    e.stopPropagation()
    const code=button.closest('.code-sample').querySelector('code')
    const all=button.classList.contains('copy-code')
    const value=all ? source(code).join('\n'):source(code)[Number(button.dataset.index)]
    if(value===undefined) return
    const copied=await send('copyCode',value).catch(()=>false)
    if(!copied || !button.isConnected) return
    button.innerHTML=done+(all ? '已复制':'')
    button.classList.add('copied')
    clearTimeout(button._reset)
    button._reset=setTimeout(()=>{
      button.innerHTML=icon+(all ? '复制代码':'')
      button.classList.remove('copied')
    },1200)
  })
  return {prepare,cleanExport}
}
