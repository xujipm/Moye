import test from 'node:test'
import assert from 'node:assert/strict'
import '../Vendor/render.min.js'
const render=globalThis.moyeRender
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
