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

for (const [key,language] of Object.entries({javascript,typescript,swift,python,go,bash,xml,css,json,java,sql,yaml,rust,cpp,c}))
  hljs.registerLanguage(key,language)

const md = new MarkdownIt({
  html:false, linkify:true, typographer:false,
  highlight(code, language) {
    if (!language || code.length>60000 || !hljs.getLanguage(language)) return ''
    try { return hljs.highlight(code,{language,ignoreIllegals:true}).value } catch { return '' }
  }
})

const textOf = t => (t.children||[]).map(x => x.type==='softbreak'?' ':x.content).join('').trim()
function heading(tokens, index) {
  const token=tokens[index]
  return {line:token.map[0],level:Number(token.tag.slice(1)),title:textOf(tokens[index+1])||'未命名标题'}
}
// A hidden preview still supplies the outline. Skip HTML, syntax highlighting,
// image requests and layout until that preview is actually needed.
globalThis.moyeOutline=source=>{
  const tokens=md.parse(source,{}), headings=[]
  for(let i=0;i<tokens.length;i++) if(tokens[i].type==='heading_open') headings.push(heading(tokens,i))
  return headings
}
function render(source, external=false) {
  const env = {}, tokens = md.parse(source, env), headings = [], ids = new Set()
  for (let i=0;i<tokens.length;i++) {
    const t = tokens[i]
    if (t.map && t.nesting>=0 && !t.hidden) t.attrSet('data-line',String(t.map[0]))
    if (t.type==='heading_open') {
      const label = textOf(tokens[i+1])
      const base = label.toLowerCase().replace(/[^\p{Letter}\p{Number}_ -]/gu,'').trim().replace(/ +/g,'-') || 'section'
      let id = base, n=1
      while (ids.has(id)) id=base+'-'+n++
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
      if (/^data:image\/(png|gif|jpeg|webp);base64,/i.test(src)) continue
      if (external && /^https:\/\//i.test(src)) continue
      child.attrSet('data-path',src)
      child.attrSet('src','')
    }
  }
  return {html:md.renderer.render(tokens,md.options,env),headings}
}
globalThis.moyeRender=render
