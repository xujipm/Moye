// An optional, local Sparkle round trip. Uses only disposable copies, a unique
// test bundle ID and an ephemeral signing pair. Does not use the Login keychain.
import { strict as assert } from 'node:assert'
import { generateKeyPairSync, randomUUID } from 'node:crypto'
import { createServer } from 'node:http'
import { execFileSync, spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtempSync, mkdirSync, readFileSync, rmSync } from 'node:fs'
import { resolve, join, basename } from 'node:path'
import { fileURLToPath } from 'node:url'

process.chdir(fileURLToPath(new URL('..', import.meta.url)))
const scratch = mkdtempSync(resolve('.build/sparkle-qa-'))
const tools = resolve('.build/sparkle-tools-2.11.1/bin')
const run = (file, args, options={}) => execFileSync(file, args, {encoding:'utf8', ...options}).trim()
const app = join(scratch,'UpdateTest.app')
const plist = join(app, 'Contents/Info.plist')
const get = name => run('plutil', ['-extract',name,'raw',plist])
const set = (name,value,type='-string') => run('plutil', ['-replace',name,type,String(value),plist])
const requests = []
let feed
const server = createServer((req,res) => {
  const path = new URL(req.url,'http://127.0.0.1').pathname
  requests.push(path)
  if(path !== '/appcast.xml') return res.writeHead(404).end()
  res.writeHead(200, {'Content-Type':'application/xml','Content-Length':feed.length}).end(feed)
})
try {
  const publish = join(scratch,'publish')
  mkdirSync(publish)
  run('ditto', [process.argv[2] || '.build/release/墨页.app', app])
  const {privateKey,publicKey} = generateKeyPairSync('ed25519')
  const seed = Buffer.from(privateKey.export({format:'jwk'}).d, 'base64url').toString('base64')
  set('SUPublicEDKey',Buffer.from(publicKey.export({format:'jwk'}).x,'base64url').toString('base64'))
  set('CFBundleIdentifier','me.xuji.moye.qa.'+randomUUID())
  set('SUEnableAutomaticChecks',false,'-bool')
  set('SUAutomaticallyUpdate',false,'-bool')
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  const base = 'http://127.0.0.1:'+server.address().port+'/'
  set('SUFeedURL',base+'appcast.xml')
  const version = get('CFBundleShortVersionString')
  const build = get('CFBundleVersion')
  const executable = join(app,'Contents/MacOS',get('CFBundleExecutable'))
  const zip = join(publish,'Moye-test-'+version+'.zip')
  run('codesign',['--force','--sign','-',app])
  run('ditto',['-c','-k','--keepParent','--norsrc',app,zip])
  const sign = (file, ...args) => run(join(tools,file),['--ed-key-file','-',...args],{input:seed+'\n'})
  sign('generate_appcast','--download-url-prefix',base,'--embed-release-notes',publish)
  const xml = join(publish,'appcast.xml')
  feed = readFileSync(xml)
  const field = name => run('xmllint',['--xpath','string(//*[local-name()="'+name+'"])',xml])
  assert.equal(field('bundleIdentifier'),get('CFBundleIdentifier'))
  assert.equal(field('version'),build)
  assert.equal(field('shortVersionString'),version)
  sign('sign_update','--verify',xml)
  const signature=run('xmllint',['--xpath','string(//enclosure/@*[local-name()="edSignature"])',xml])
  assert.ok(signature)
  sign('sign_update','--verify',zip,signature)
  console.log('Signed feed and update archive verified in isolation.')
  set('CFBundleVersion',Number(build)-1)
  set('CFBundleShortVersionString','0.0.1')
  run('plutil',['-remove','CFBundleDocumentTypes',plist])
  run('swiftc',['-parse-as-library','-module-cache-path',resolve('.build/modules'),
    '-F',join(app,'Contents/Frameworks'),'-framework','Sparkle','-Xlinker','-rpath',
    '-Xlinker','@executable_path/../Frameworks','Tests/UpdateProbe.swift','-o',executable])
  run('codesign',['--force','--sign','-',app])
  const child=spawn(executable,[],{
    stdio:'inherit',timeout:20000,
    env:{...process.env, TEST_BUILD:build, TEST_VERSION:version, TEST_FILE:base+basename(zip),
         CFFIXED_USER_HOME:scratch,HOME:scratch}
  })
  const [status,signal]=await once(child,'exit')
  assert.equal(status,0,'Sparkle probe failed: '+(signal||status)+' requests='+requests.join(','))
  assert.deepEqual(requests,['/appcast.xml'])
  console.log('Verified update detection. No download or installation requested.')
} finally {
  server.close()
  rmSync(scratch,{recursive:true,force:true})
}
