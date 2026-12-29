import MarkdownIt from 'markdown-it'
import hljs from 'highlight.js/lib/core'
import javascript from 'highlight.js/lib/languages/javascript'
import typescript from 'highlight.js/lib/languages/typescript'
import swift from 'highlight.js/lib/languages/swift'
import python from 'highlight.js/lib/languages/python'
import go from 'highlight.js/lib/languages/go'
import bash from 'highlight.js/lib/languages/bash'
import xml from 'highlight.js/lib/languages/xml'
import css from 'highlight.js/lib/languages/css'
import json from 'highlight.js/lib/languages/json'
import java from 'highlight.js/lib/languages/java'
import sql from 'highlight.js/lib/languages/sql'
import yaml from 'highlight.js/lib/languages/yaml'
import rust from 'highlight.js/lib/languages/rust'
import cpp from 'highlight.js/lib/languages/cpp'
import c from 'highlight.js/lib/languages/c'
import csharp from 'highlight.js/lib/languages/csharp'
import php from 'highlight.js/lib/languages/php'
import kotlin from 'highlight.js/lib/languages/kotlin'
import ruby from 'highlight.js/lib/languages/ruby'
import diff from 'highlight.js/lib/languages/diff'
import markdown from 'highlight.js/lib/languages/markdown'
import dockerfile from 'highlight.js/lib/languages/dockerfile'
import lua from 'highlight.js/lib/languages/lua'

for (const [key,language] of Object.entries({javascript,typescript,swift,python,go,bash,xml,css,json,java,sql,yaml,rust,cpp,c,csharp,php,kotlin,ruby,diff,markdown,dockerfile,lua}))
  hljs.registerLanguage(key,language)
hljs.registerAliases(['shell','sh','zsh'],{languageName:'bash'})
function highlight(code,language) {
  if (!language || code.length>60000 || !hljs.getLanguage(language)) return ''
  try { return hljs.highlight(code,{language,ignoreIllegals:true}).value } catch { return '' }
}

// TextKit ranges are UTF-16 offsets, just like JS string positions. Decode
// the highlighter's escaped text one entity at a time and reject any drift.
globalThis.moyeCodeTokens=(code,lang)=>{
  const html=highlight(code,lang), scopes=[], runs=[]
  let pos=0
  for (const token of html.matchAll(/<span class="([^"]+)">|<\/span>|[^<]+/g)){
    if(token[1]) { scopes.push(token[1].split(' ')[0].replace(/^hljs-/,''));continue }
    if(token[0]==='</span>') {scopes.pop();continue}
    const n=token[0].replace(/&(?:lt|gt|amp|quot|#x27|#39);/g,'_').length
    const kind=scopes.at(-1)
    if(kind && n) runs.push([pos,n,kind])
    pos+=n
  }
  return pos===code.length ? runs:[]
}

const md = new MarkdownIt({
  html:false, linkify:true, typographer:false,
  highlight
})

const textOf = t => (t.children||[]).map(x => x.type==='softbreak'?' ':x.content).join('').trim()
function heading(tokens, index) {
  const token=tokens[index]
  const result={line:token.map[0],level:Number(token.tag.slice(1)),title:textOf(tokens[index+1])||'未命名标题'}
  if(token.level>0) result.embedded=true
  return result
}
// Parse actual image tokens, including reference-style images and table cells.
// Do not treat code examples, unused definitions or external URLs as files.
globalThis.moyeImageSources=source=>{
  const paths=new Map()
  let line=-1
  for(const t of md.parse(source,{})){
    if(t.map) line=t.map[0]
    if(t.type!=='inline') continue
    for(const child of t.children){
      if(child.type!=='image') continue
      const path=child.attrGet('src')||''
      if(!path || /^(?:[a-z][a-z0-9+.-]*:|\/)/i.test(path)) continue
      if(!paths.has(path)) paths.set(path,{path,line,count:0})
      paths.get(path).count++
    }
  }
  return Array.from(paths.values())
}
// A hidden preview still supplies the outline. Skip HTML, syntax highlighting,
// image requests and layout until that preview is actually needed.
globalThis.moyeStructure=source=>{
  const tokens=md.parse(source,{}), headings=[], items=[]
  for(let i=0;i<tokens.length;i++) {
    const t=tokens[i]
    if(t.type==='heading_open') headings.push(heading(tokens,i))
    if(t.type==='list_item_open' && t.map) items.push(t.map[0])
  }
  return {headings,items}
}
globalThis.moyeOutline=source=>globalThis.moyeStructure(source).headings
function render(source, external=false) {
  const env = {}, tokens = md.parse(source, env), headings = [], items = [], ids = new Set(), nextSuffix = new Map()
  for (let i=0;i<tokens.length;i++) {
    const t = tokens[i]
    if (t.type==='list_item_open' && t.map) items.push(t.map[0])
    if (t.map && t.nesting>=0 && !t.hidden) t.attrSet('data-line',String(t.map[0]))
    if (t.type==='heading_open') {
      const label = textOf(tokens[i+1])
      const base = label.toLowerCase().replace(/[^\p{Letter}\p{Number}_ -]/gu,'').trim().replace(/ +/g,'-') || 'section'
      // Keep collisions with literal headings like "周报-1" deterministic, but
      // don't rescan every earlier suffix for every repeated heading.
      let id = base, n=nextSuffix.get(base) || 1
      while (ids.has(id)) id=base+'-'+n++
      nextSuffix.set(base,n)
      ids.add(id)
      t.attrSet('id',id)
      headings.push(heading(tokens,i))
    }
    if (t.type!=='inline') continue
    if (tokens[i-2]?.type==='list_item_open' && t.children[0]?.type==='text' && /^\[[xX ]\]\s/.test(t.children[0].content)) {
      const checked = t.children[0].content[1]!==' '
      t.children[0].content=t.children[0].content.slice(4)
      const box=new t.constructor('html_inline','',0)
      box.content='<input type="checkbox" aria-label="切换任务" data-task="'+t.map[0]+'"'+(checked?' checked':'')+'> '
      tokens[i-2].attrSet('class','task'+(checked?' done':''))
      t.children.unshift(box)
    }
    for (const child of t.children) {
      if (child.type!=='image') continue
      const src=child.attrGet('src')||''
      const suffix=/(?:^|[^\\])\|([1-9][0-9]{0,3})$/.exec(child.content)
      const tail=child.children?.at(-1)
      if(suffix && Number(suffix[1])<=4096 && tail?.type==='text' && tail.content.endsWith('|'+suffix[1])){
        tail.content=tail.content.slice(0,-1-suffix[1].length)
        child.attrSet('width',suffix[1])
      }
      if (/^data:image\/(png|gif|jpeg|webp);base64,/i.test(src)) continue
      if (external && /^https:\/\//i.test(src)) continue
      if(t.children.length===1 && t.map && t.map[1]===t.map[0]+1 &&
          tokens[i-1]?.type==='paragraph_open' && tokens[i-1].level===0 &&
          /^ {0,3}!\[.*\]\(.+\)[ \t]*$/.test(t.content) && !/^[a-z]+:/i.test(src)){
        child.attrSet('data-picture',String(t.map[0]))
      }
      child.attrSet('data-path',src)
      child.attrSet('src','')
    }
  }
  return {html:md.renderer.render(tokens,md.options,env),headings,items}
}
globalThis.moyeRender=render
