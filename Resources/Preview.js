(() => {
  const root=document.documentElement, paper=document.querySelector('article')
  let ticket=0
  const send = (kind,value) => window.webkit.messageHandlers.moye.postMessage({kind,value,ticket})
  let revision=0, points=[], lines=0, syncing=false, suppress=0, lastPosition=null
  let assets=Promise.resolve(), cache=new Map(), previousFolder=''
  // Loading a local image replaces its URL with data. Compare against the small
  // original template so unrelated typing doesn't remove and decode it again.
  const imageBlocks=new WeakMap(), imageJobs=new WeakMap()
  const limit = () => Math.max(0,root.scrollHeight-innerHeight)
  const viewport={width:innerWidth,height:innerHeight,offset:0,range:0}
  const resized=()=>viewport.width!==innerWidth || viewport.height!==innerHeight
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
    for (const el of paper.querySelectorAll('[data-line]')) {
      const line=Number(el.dataset.line), y=el.getBoundingClientRect().top+offset
      const last=points[points.length-1]
      if(line>last[0] && y>last[1] && y<height-56) points.push([line,y])
    }
    points.push([lines,Math.max(0,height-56)])
    viewport.width=innerWidth
    viewport.height=innerHeight
    viewport.range=Math.max(0,height-innerHeight)
    if(reflow) position(oldY<=1?0:pinned?viewport.range:interpolate(line,0)-Math.min(160,innerHeight/3))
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
  }
  window.moyeScroll=(line,ratio,force=false)=>{
    if(!syncing&&!force) return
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
  function reflectScroll(){
    if(resized()) {rebuild();return}
    viewport.offset=scrollY
    if(!syncing || limit()<=0) return
    if(lastPosition!==null && Math.abs(scrollY-lastPosition)<1) return
    if(performance.now()<suppress) return
    lastPosition=null
    const ratio=Math.max(0,Math.min(1,scrollY/limit()))
    send('scroll',[interpolate(scrollY+ratio*Math.max(0,innerHeight-56),1),ratio])
  }
  window.addEventListener('scroll',reflectScroll,{passive:true})
  window.addEventListener('wheel',()=>{suppress=0;lastPosition=null},{passive:true})
  new ResizeObserver(rebuild).observe(paper)
  window.addEventListener('resize',rebuild)
  installReadingWidth(root,paper,send,position,rebuild)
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
        el.textContent=(/^https?:/i.test(path)?'远程图片已隐藏':'缺少图片')+' · '+(img.alt||path)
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
    const current=++revision
    ticket=opts.ticket
    syncing=opts.sync
    if(root.dataset.theme!==opts.theme) root.dataset.theme=opts.theme
    if(root.dataset.dark!==String(opts.dark)) root.dataset.dark=String(opts.dark)
    if(root.style.getPropertyValue('--size')!==opts.size+'px') root.style.setProperty('--size',opts.size+'px')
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
    for(const table of staging.content.querySelectorAll('table')){
      const wrap=document.createElement('div')
      wrap.className='table-wrap'
      if(table.rows[0]?.cells.length>=5) table.classList.add('wide')
      if(table.rows[0]?.cells.length>=8) table.classList.add('dense')
      table.replaceWith(wrap)
      wrap.append(table)
    }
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
    paper.classList.toggle('blank',!source.trim())
    rebuild()
    position(y)
    assets=Promise.all(jobs).then(()=>{
      if(jobs.length && current===revision) rebuild()
    })
    return result.headings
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
  paper.addEventListener('dblclick',e=>{
    if(e.target.closest('a,input') || getSelection()?.toString()) return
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
    doc.head.insertAdjacentHTML('afterbegin','<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="referrer" content="no-referrer">')
    for(const style of document.querySelectorAll('style:not(#reader-layout)')){
      const safe=style.cloneNode(true)
      safe.textContent=safe.textContent.replace(/</g,'\\3c ')
      doc.head.append(safe)
    }
    const body=paper.cloneNode(true)
    body.classList.remove('blank')
    for (const el of body.querySelectorAll('input')) el.disabled=true
    for (const el of body.querySelectorAll('[data-path],[data-line],[data-task]')) {
      for(const k of ['path','line','task']) delete el.dataset[k]
    }
    doc.body.append(body)
    return '<!doctype html>\n'+doc.documentElement.outerHTML
  }
})()
