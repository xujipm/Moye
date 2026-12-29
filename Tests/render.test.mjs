import test from 'node:test'
import assert from 'node:assert/strict'
import '../Vendor/render.min.js'
const render=globalThis.moyeRender
test('item lines agree in source and split views, ignoring rules and fenced examples',()=>{
  const source=['# 旅程','','- 山水','    - [x] 子项','','12. 收笔','','~~~md','- 例子','~~~','','---','','- '].join('\n')
  const structure=globalThis.moyeStructure(source)
  assert.deepEqual(structure.items,[2,3,5,13])
  const out=render(source)
  assert.deepEqual(out.items,structure.items)
  assert.deepEqual(out.headings,structure.headings)
})
test('image widths preserve alt text and leave scale controls off unsupported references',()=>{
  const html=render('# 图\n\n![海边🌊|320](coast.png "原图")').html
  assert.match(html,/width="320"/)
  assert.match(html,/alt="海边🌊"/)
  assert.match(html,/title="原图"/)
  assert.match(html,/data-picture="2"/)
  for(const md of ['正文 ![嵌入](a.png)','> ![引用](a.png)','![网络](https://example.org/a.png)',
                    '[![链接](a.png)](https://example.org)','![a][id]\n\n[id]: a.png']){
    assert.doesNotMatch(render(md).html,/data-picture=/)
  }
  for(const alt of ['表|列','海|9999','指数|0','表\\|120']){
    assert.doesNotMatch(render('!['+alt+'](a.png)').html,/width=/)
  }
})
test('duplicate and literal heading suffixes remain distinct on repeated renders',()=>{
  const titles=['海','海-1','海','海-1','海-2','海','🌊','section','🌊']
  const input=titles.map(x=>'## '+x).join('\n')
  const ids=md=>Array.from(render(md).html.matchAll(/ id="([^"]*)"/g),m=>m[1])
  const expected=['海','海-1','海-2','海-1-1','海-2-1','海-3','section','section-1','section-2']
  assert.deepEqual(ids(input),expected)
  const repeated=ids('## 周报\n'.repeat(2500))
  assert.equal(repeated.at(-1),'周报-2499')
  assert.equal(new Set(repeated).size,2500)
  assert.deepEqual(ids(input),expected)
})
test('single-pane outline matches preview without rendering HTML',()=>{
  const src='# 海**岛**\n\n## 🌊\n\n标题\n---\n\n~~~\n# 代码\n~~~\n\n> ## 岸边\n\n## '
  assert.deepEqual(globalThis.moyeOutline(src),render(src).headings)
})
test('outline maps lines, duplicate headings, fenced heading',()=>{
  const src='# 海\n\n## 海\n\n```\n# 代码\n```'
  const out=render(src)
  assert.deepEqual(out.headings.map(h=>h.line),[0,2])
  assert.match(out.html,/id="海-1"/)
})
test('tables, tasks and highlighted code',()=>{
  const {html}=render('|A|B|\n|---|---|\n|1|2|\n\n- [x] 结束\n\n```js\nconst x=1\n```')
  assert.match(html,/<table/)
  assert.match(html,/data-task="4" checked/)
  assert.match(html,/hljs-keyword/)
})
test('HTML and script URLs never become active elements',()=>{
  const {html}=render('<script>alert(1)</script>\n\n[x](javascript:alert(1))\n\n<img onerror="x">')
  assert.doesNotMatch(html,/<script|href="javascript|<img/)
})
test('remote pictures require explicit switch',()=>{
  assert.doesNotMatch(render('![x](https://example.com/a.png)').html,/src="https:/)
  assert.match(render('![x](https://example.com/a.png)',true).html,/src="https:/)
  assert.doesNotMatch(render('![x](http://example.com/a.png)',true).html,/src="http:/)
})
test('asset list counts references and ignores examples, definitions, and remote sources',()=>{
  const md=['![一次](<图 片.png>) ![二][island]','','![三](<图 片.png>)','',
    '| 图 | 位置 |','| - | - |','| ![四](east.png) | 东岸 |','','~~~md','![例](nothing.png)','~~~',
    '','`![空](blank.png)`','![外](https://example.org/1.jpg)','',
    '[island]: images/island.png "岛"','[unused]: unused.png'].join('\n')
  assert.deepEqual(globalThis.moyeImageSources(md),[
    {path:encodeURIComponent('图 片.png'),line:0,count:2},
    {path:'images/island.png',line:0,count:1},{path:'east.png',line:6,count:1}])
})
test('native and web tokenization share UTF-16 positions across multiline comments and escaped entities',()=>{
  const source='// 海🌊\nlet title = "<海 & 船>"\nprint(title)'
  const tokens=globalThis.moyeCodeTokens(source,'swift')
  const snippets=tokens.map(([a,n,t])=>[t,source.slice(a,a+n)])
  assert.ok(snippets.some(([k,v])=>k==='keyword' && v==='let'))
  assert.ok(snippets.some(([k,v])=>k==='string' && v==='"<海 & 船>"'))
  assert.deepEqual(globalThis.moyeCodeTokens(source,'unknown-language'),[])
  for(const [language,code] of Object.entries({js:'const ok = true',python:'def ok(): return 2',ts:'let ok: number = 2',go:'func main() {}',shell:'echo "ok"',sql:'SELECT * FROM ships',html:'<div>1</div>',css:'a { color: red }',java:'class One {}',rust:'fn test() {}',json:'{"a":1}',yaml:'a: 2',c:'int x = 4;',cpp:'class Ship {};',kotlin:'fun ok() {}',lua:'local x = 1',ruby:'def ship; end',php:'<?php echo true; ?>',csharp:'public class T {}',md:'# Title',dockerfile:'FROM alpine',diff:'+ added'})) {
    assert.ok(globalThis.moyeCodeTokens(code,language).length>0,language)
  }
})
