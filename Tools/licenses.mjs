import {readFileSync, readdirSync, writeFileSync} from 'node:fs'
const list = ['markdown-it','highlight.js','entities','linkify-it','mdurl','punycode.js','uc.micro','argparse']
const notices = list.map(name=>{
  const dir = 'node_modules/'+name+'/'
  const {version} = JSON.parse(readFileSync(dir+'package.json'))
  const license = readdirSync(dir).find(x=>/^LICENSE/.test(x))
  return name+' '+version+'\n\n'+readFileSync(dir+license,'utf8')
})
notices.push('Sparkle 2.11.1\n\n'+readFileSync('Vendor/Sparkle-LICENSE.txt','utf8'))
writeFileSync('Vendor/第三方许可.txt',notices.join('\n\n------------------------\n\n'))
