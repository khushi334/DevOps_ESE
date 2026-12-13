#!/usr/bin/env node
// LOCAL blue-green deployment demo (Docker). It mirrors the AWS design in terraform/:
//
//   AWS                                     This demo
//   ALB listener :80   -> LIVE colour       router (nginx) host port 8000 -> LIVE colour
//   ALB listener :8080 -> IDLE colour       router (nginx) host port 8001 -> IDLE colour
//   blue / green Auto Scaling groups        containers bf-blue / bf-green
//   CodeBuild (lint, test, audit, package)  stage 2 + 3 below (same npm scripts, same package)
//   CodeDeploy to idle + ValidateService    stage 4 (same checks as deploy/scripts/validate_service.sh)
//   CodeDeploy auto-rollback on failure     failed release is removed, previous idle release restored
//   Manual approval                         stage 5: you type "yes"
//   switch-traffic.sh (pipeline / rollback) stage 6 / `rollback`: pre-check, switch, verify, auto-revert
//
// Usage (from the project folder):
//   node local-demo/bluegreen.mjs release [--version 1.1.0] [--unhealthy] [--skip-checks] [--yes]
//   node local-demo/bluegreen.mjs approve      switch LIVE traffic to the idle colour
//   node local-demo/bluegreen.mjs rollback     switch LIVE traffic back to the previous colour
//   node local-demo/bluegreen.mjs status
//   node local-demo/bluegreen.mjs down [--images]
//
// No AWS access and no credentials are used. Ports: BF_LIVE_PORT (default 8000), BF_TEST_PORT (8001).
import { execSync, spawnSync } from 'node:child_process'
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import process from 'node:process'
import { createInterface } from 'node:readline/promises'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('..', import.meta.url))
const NETWORK = 'bf-demo-net'
const ROUTER = 'bf-router'
const ROUTER_IMAGE = 'nginx:stable-alpine'
const ROUTER_CONF = '/etc/nginx/conf.d/default.conf'
const APP_IMAGE = 'bf-app'
const LIVE_PORT = Number(process.env.BF_LIVE_PORT || 8000)
const TEST_PORT = Number(process.env.BF_TEST_PORT || 8001)
const LIVE_URL = `http://localhost:${LIVE_PORT}`
const TEST_URL = `http://localhost:${TEST_PORT}`

const args = process.argv.slice(2)
const command = args[0]
const hasFlag = name => args.includes(name)
const optionValue = name => {
  const i = args.indexOf(name)
  return i >= 0 ? args[i + 1] : undefined
}

// ---------- output helpers ----------
const useColor = process.stdout.isTTY && !process.env.NO_COLOR
const paint = (code, text) => (useColor ? `\x1b[${code}m${text}\x1b[0m` : text)
const colorName = c => paint(c === 'blue' ? '1;34' : '1;32', c.toUpperCase())
const stage = (n, title) => console.log(`\n${paint('1;36', `=== Stage ${n}: ${title} ===`)}`)
const info = msg => console.log(`  ${msg}`)
const ok = msg => console.log(`  ${paint('32', 'OK')}  ${msg}`)
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
const other = color => (color === 'blue' ? 'green' : 'blue')

class DemoError extends Error {}

// ---------- docker helpers ----------
function docker(argv, { input, allowFail = false } = {}) {
  const result = spawnSync('docker', argv, {
    input,
    encoding: 'utf8',
    stdio: [input === undefined ? 'ignore' : 'pipe', 'pipe', 'pipe'],
  })
  if (result.error) throw new DemoError(`Cannot run docker (${result.error.message}). Is Docker Desktop running?`)
  const out = (result.stdout || '').trim()
  const err = (result.stderr || '').trim()
  if (result.status !== 0 && !allowFail) throw new DemoError(`docker ${argv[0]} failed: ${err || out}`)
  return { ok: result.status === 0, out, err }
}

function appContainer(color) {
  const r = docker(['inspect', '--format', '{{json .Config.Labels}}|{{.State.Running}}', `bf-${color}`], { allowFail: true })
  if (!r.ok) return null
  const [labels, running] = r.out.split('|')
  const parsed = JSON.parse(labels || '{}') || {}
  return { version: parsed['bf.version'], running: running === 'true' }
}

// ---------- router (plays the role of the ALB listeners) ----------
function routerConfig(live) {
  const idle = other(live)
  // When the colour has no running release, nginx itself answers 502. Show a clear page instead
  // of a bare "502 Bad Gateway" (the status stays 502, so checks still see it as down).
  const location = (color, role) => `
  error_page 502 504 /__no-release;
  location = /__no-release {
    internal;
    default_type text/html;
    return 502 '<!doctype html><meta charset="utf-8"><title>${color.toUpperCase()}: no release</title><body style="font-family:sans-serif;padding:3rem;line-height:1.5"><h1>${color.toUpperCase()} environment: no release running</h1><p>This is the <b>${role}</b> port. Nothing is deployed on ${color.toUpperCase()} yet (or it is restarting).</p><p>${role === 'TEST' ? 'The next release is deployed here for testing before approval.' : 'Run a release and approve it to make it live.'}</p></body>';
  }

  location / {
    set $target bf-${color};
    proxy_pass http://$target:3001;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_connect_timeout 2s;
    add_header X-Environment ${color} always;
  }`
  return `# Managed by local-demo/bluegreen.mjs -- LIVE=${live} IDLE=${idle}
# Docker's internal DNS; names are looked up per request, so a missing environment gives 502
# instead of stopping the router.
resolver 127.0.0.11 valid=2s ipv6=off;

server {
  listen 80;      # LIVE (host port ${LIVE_PORT}), like ALB listener :80
${location(live, 'LIVE')}
}

server {
  listen 8080;    # TEST (host port ${TEST_PORT}), like ALB listener :8080
${location(idle, 'TEST')}
}
`
}

async function setLive(live) {
  const previous = docker(['exec', ROUTER, 'cat', ROUTER_CONF], { allowFail: true }).out
  docker(['exec', '-i', ROUTER, 'sh', '-c', `cat > ${ROUTER_CONF}`], { input: routerConfig(live) })
  const test = docker(['exec', ROUTER, 'nginx', '-t'], { allowFail: true })
  if (!test.ok) {
    docker(['exec', '-i', ROUTER, 'sh', '-c', `cat > ${ROUTER_CONF}`], { input: previous })
    throw new DemoError(`Router rejected the new configuration: ${test.err}`)
  }
  // nginx reloads gracefully: requests in progress finish, new requests use the new colour.
  for (let attempt = 1; ; attempt++) {
    if (docker(['exec', ROUTER, 'nginx', '-s', 'reload'], { allowFail: true }).ok) return
    if (attempt === 20) throw new DemoError('Router did not accept the reload')
    await sleep(500)
  }
}

function liveColor() {
  const r = docker(['exec', ROUTER, 'cat', ROUTER_CONF], { allowFail: true })
  const match = r.ok && r.out.match(/LIVE=(blue|green)/)
  return match ? match[1] : null
}

async function ensureInfrastructure() {
  if (!docker(['network', 'inspect', NETWORK], { allowFail: true }).ok) {
    docker(['network', 'create', NETWORK])
    info(`Created network ${NETWORK}`)
  }
  const state = docker(['inspect', '--format', '{{.State.Running}}', ROUTER], { allowFail: true })
  if (!state.ok) {
    const run = docker(['run', '-d', '--name', ROUTER, '--network', NETWORK,
      '-p', `${LIVE_PORT}:80`, '-p', `${TEST_PORT}:8080`, '--restart', 'unless-stopped', ROUTER_IMAGE], { allowFail: true })
    if (!run.ok) {
      docker(['rm', '-f', ROUTER], { allowFail: true })
      throw new DemoError(`Could not start the router on ports ${LIVE_PORT}/${TEST_PORT}: ${run.err}\n` +
        '  If a port is in use, set BF_LIVE_PORT / BF_TEST_PORT to free ports and try again.')
    }
    info(`Started router: LIVE ${LIVE_URL}  TEST ${TEST_URL}`)
  } else if (state.out !== 'true') {
    docker(['start', ROUTER])
  }
  if (!liveColor()) {
    await setLive('blue') // like the AWS setup: blue starts as LIVE (empty), green is idle
    info(`Initial routing: LIVE -> ${colorName('blue')} (nothing deployed yet), TEST -> ${colorName('green')}`)
  }
}

// ---------- HTTP checks (same checks as deploy/scripts/validate_service.sh) ----------
async function get(url) {
  const res = await fetch(url, { signal: AbortSignal.timeout(3000), headers: { 'cache-control': 'no-cache' } })
  const text = await res.text()
  let body = text
  try { body = JSON.parse(text) } catch { /* not JSON (storefront page) */ }
  return { status: res.status, body }
}

async function validate(base, color, version, { healthAttempts = 30 } = {}) {
  let last = 'no response'
  let healthy = false
  for (let attempt = 1; attempt <= healthAttempts; attempt++) {
    try {
      const r = await get(`${base}/health`)
      if (r.status === 200) { healthy = true; break }
      last = `HTTP ${r.status}`
    } catch (e) {
      last = e.cause?.code || e.message
    }
    await sleep(1000)
  }
  if (!healthy) throw new DemoError(`/health did not return 200 (last result: ${last})`)
  ok('/health returns 200')

  const v = (await get(`${base}/api/version`)).body
  if (v.version !== version) throw new DemoError(`version is '${v.version}', expected '${version}'`)
  if (v.color !== color) throw new DemoError(`colour is '${v.color}', expected '${color}'`)
  ok(`/api/version reports ${version} on ${color}`)

  const products = (await get(`${base}/api/products`)).body
  if (!(products.count > 0)) throw new DemoError('/api/products returned no products')
  ok(`/api/products returns ${products.count} products`)

  const page = (await get(`${base}/`)).body
  if (typeof page !== 'string' || !page.includes('<div id="root">')) throw new DemoError('storefront page not served')
  ok('storefront page is served')
}

// ---------- pipeline stages ----------
function run(cmd, cwd = root) {
  info(`$ ${cmd}${cwd === root ? '' : `   (in ${cwd.replace(root, '')})`}`)
  try {
    execSync(cmd, { cwd, stdio: 'inherit' })
  } catch {
    throw new DemoError(`Build stopped: "${cmd}" failed (see output above). Nothing was deployed.`)
  }
}

function buildAndTest() {
  const backend = join(root, 'backend')
  const frontend = join(root, 'frontend')
  const gitleaks = spawnSync('gitleaks', ['version'], { encoding: 'utf8' })
  if (gitleaks.status === 0) run('gitleaks dir . --redact --no-banner')
  else info('gitleaks is not installed locally: secret scan skipped here (it runs in CodeBuild)')
  run('npm audit --audit-level=high', backend)
  run('npm run lint', backend)
  run('npm run test:ci', backend)
  run('npm audit --audit-level=high', frontend)
  run('npm run lint', frontend)
}

function packageRelease(versionOverride) {
  run('node scripts/package.mjs --strict')
  const built = JSON.parse(readFileSync(join(root, 'artifact', 'app', 'version.json'), 'utf8'))
  const version = versionOverride || built.version
  const releaseEnv = readFileSync(join(root, 'artifact', 'deploy', 'release.env'), 'utf8')
  const flag = releaseEnv.match(/^FORCE_UNHEALTHY=(true|false)\s*$/m)
  if (!flag) throw new DemoError('deploy/release.env must contain FORCE_UNHEALTHY=true or FORCE_UNHEALTHY=false')
  const unhealthy = hasFlag('--unhealthy') || flag[1] === 'true'
  const image = `${APP_IMAGE}:${version.replace(/[^A-Za-z0-9_.-]/g, '-')}`
  info(`$ docker build -f local-demo/Dockerfile -t ${image} artifact/app`)
  const build = spawnSync('docker', ['build', '-q', '-f', join(root, 'local-demo', 'Dockerfile'), '-t', image, join(root, 'artifact', 'app')],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] })
  if (build.status !== 0) throw new DemoError('docker build failed')
  ok(`image ${image} built`)
  return { version, image, unhealthy, versionOverride }
}

function startApp(name, color, release) {
  const env = ['-e', `DEPLOY_COLOR=${color}`, '-e', `FORCE_UNHEALTHY=${release.unhealthy}`]
  if (release.versionOverride) env.push('-e', `APP_VERSION=${release.version}`)
  docker(['run', '-d', '--name', name, '--network', NETWORK, '--restart', 'unless-stopped',
    '--read-only', '--tmpfs', '/tmp', '--cap-drop', 'ALL', '--security-opt', 'no-new-privileges',
    '--label', `bf.version=${release.version}`, '--label', `bf.color=${color}`, ...env, release.image])
}

async function deployToIdle(release) {
  const live = liveColor()
  const idle = other(live)
  const name = `bf-${idle}`
  const backup = `${name}-previous`
  info(`LIVE is ${colorName(live)}; deploying ${release.version} to the IDLE environment ${colorName(idle)}`)
  if (release.unhealthy) info(paint('33', 'FORCE_UNHEALTHY=true: this release is expected to FAIL validation'))

  docker(['rm', '-f', backup], { allowFail: true })
  const previous = appContainer(idle)
  if (previous) {
    docker(['stop', '-t', '10', name])
    docker(['rename', name, backup])
    info(`Stopped previous idle release ${previous.version}`)
  }
  startApp(name, idle, release)
  info(`Started ${name}; validating through the TEST port ${TEST_URL}`)

  try {
    await validate(TEST_URL, idle, release.version)
  } catch (error) {
    console.log(`  ${paint('31', 'FAIL')} ${error.message}`)
    info('Last application log lines:')
    console.log(docker(['logs', '--tail', '5', name], { allowFail: true }).out.replace(/^/gm, '    '))
    docker(['rm', '-f', name], { allowFail: true })
    if (previous) {
      docker(['rename', backup, name])
      docker(['start', name])
      info(`Automatic rollback: previous idle release ${previous.version} restored on ${colorName(idle)}`)
    } else {
      info(`Automatic rollback: failed release removed (${colorName(idle)} had no earlier release)`)
    }
    throw new DemoError(`Deployment FAILED. Traffic was never switched: LIVE is still ${live.toUpperCase()}.`)
  }
  if (previous) docker(['rm', '-f', backup], { allowFail: true })
  ok(`${release.version} is healthy on ${colorName(idle)} (not live yet). Test it at ${TEST_URL}`)
  return idle
}

async function approval(idle) {
  if (hasFlag('--yes')) { info('--yes given: approved automatically'); return true }
  if (!process.stdin.isTTY) {
    info('No interactive terminal: run `node local-demo/bluegreen.mjs approve` to switch traffic.')
    return false
  }
  info(`Open ${TEST_URL} and check the new release (footer shows the colour and version).`)
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  const answer = await rl.question(`  Approve switching LIVE traffic to ${colorName(idle)}? Type "yes" to approve: `)
  rl.close()
  return answer.trim().toLowerCase() === 'yes'
}

// Same safety rules as pipeline/switch-traffic.sh: refuse an unhealthy target, verify after the
// switch, and switch back automatically if the verification fails.
async function switchTraffic(mode) {
  const live = liveColor()
  if (!live) throw new DemoError('The demo is not running. Start with: node local-demo/bluegreen.mjs release')
  const target = other(live)
  const app = appContainer(target)
  if (!app || !app.running) throw new DemoError(`Nothing is running on ${target.toUpperCase()}: cannot switch to it`)
  info(`${mode === 'rollback' ? 'ROLLBACK' : 'SWITCH'}: LIVE ${colorName(live)} -> ${colorName(target)} (${app.version})`)

  info('Pre-switch check of the target through the TEST port:')
  await validate(TEST_URL, target, app.version, { healthAttempts: 5 })

  await setLive(target)
  info('Router updated; verifying the LIVE port:')
  try {
    let verified = false
    for (let attempt = 1; attempt <= 10 && !verified; attempt++) {
      try {
        const v = (await get(`${LIVE_URL}/api/version`)).body
        verified = v.color === target && v.version === app.version
      } catch { /* old connection closed by the reload; retry */ }
      if (!verified) await sleep(1000)
    }
    if (!verified) throw new DemoError(`LIVE port does not serve ${target} ${app.version}`)
    await validate(LIVE_URL, target, app.version, { healthAttempts: 5 })
  } catch (error) {
    await setLive(live)
    throw new DemoError(`Post-switch verification failed (${error.message}). Traffic switched BACK to ${live.toUpperCase()}.`)
  }
  ok(`LIVE traffic is now on ${colorName(target)} ${app.version} at ${LIVE_URL}`)
  info(`${colorName(live)} is now idle and kept for instant rollback (TEST port ${TEST_URL})`)
}

// ---------- commands ----------
async function release() {
  const versionOverride = optionValue('--version')
  if (versionOverride !== undefined && !/^[0-9A-Za-z.+-]{1,64}$/.test(versionOverride)) {
    throw new DemoError('--version must look like 1.1.0 (letters, digits, . + - only)')
  }

  stage(1, 'Source')
  const commit = execSync('git rev-parse --short=7 HEAD', { cwd: root }).toString().trim()
  const dirty = execSync('git status --porcelain', { cwd: root }).toString().trim() !== ''
  info(`Commit ${commit} on ${execSync('git branch --show-current', { cwd: root }).toString().trim()}`)
  if (dirty) info(paint('33', 'Note: there are uncommitted changes; they are included in this local build'))

  stage(2, 'Build checks (secret scan, audit, lint, tests)')
  if (hasFlag('--skip-checks')) info('--skip-checks given: skipped')
  else buildAndTest()

  stage(3, 'Package and build image')
  const pkg = packageRelease(versionOverride)

  stage(4, 'Deploy to the IDLE environment and validate')
  await ensureInfrastructure()
  const idle = await deployToIdle(pkg)

  stage(5, 'Manual approval')
  if (!(await approval(idle))) {
    info(`Not approved. The release stays on the idle ${colorName(idle)} environment; LIVE is unchanged.`)
    info('Approve later with: node local-demo/bluegreen.mjs approve')
    return
  }

  stage(6, 'Switch traffic')
  await switchTraffic('pipeline')
}

async function status() {
  const live = liveColor()
  if (!live) { info('The demo is not running. Start with: node local-demo/bluegreen.mjs release'); return }
  for (const [role, color, url] of [['LIVE', live, LIVE_URL], ['TEST', other(live), TEST_URL]]) {
    const app = appContainer(color)
    let health = 'not deployed'
    if (app) {
      try {
        const r = await get(`${url}/health`)
        health = r.status === 200 ? paint('32', 'healthy') : paint('31', `unhealthy (HTTP ${r.status})`)
      } catch { health = paint('31', 'not responding') }
    }
    console.log(`  ${role} ${url}  ->  ${colorName(color).padEnd(useColor ? 16 : 5)}  ${app ? app.version : '-'}  ${health}`)
  }
}

function down() {
  for (const name of ['bf-blue', 'bf-green', 'bf-blue-previous', 'bf-green-previous', ROUTER]) {
    if (!docker(['inspect', name], { allowFail: true }).ok) continue
    docker(['rm', '-f', name])
    info(`Removed ${name}`)
  }
  if (docker(['network', 'rm', NETWORK], { allowFail: true }).ok) info(`Removed network ${NETWORK}`)
  if (hasFlag('--images')) {
    const images = docker(['images', APP_IMAGE, '--format', '{{.Repository}}:{{.Tag}}']).out.split('\n').filter(Boolean)
    for (const image of images) docker(['rmi', image], { allowFail: true })
    info(`Removed ${images.length} ${APP_IMAGE} image(s)`)
  }
}

const commands = {
  release,
  approve: () => switchTraffic('pipeline'),
  rollback: () => switchTraffic('rollback'),
  status,
  down,
}

if (!commands[command]) {
  console.log(readFileSync(fileURLToPath(import.meta.url), 'utf8').split('\n').slice(13, 19).join('\n').replace(/^\/\/ ?/gm, ''))
  process.exit(command ? 1 : 0)
}
if (!existsSync(join(root, 'backend', 'package.json'))) {
  console.error('Run this from the project folder (backend/ not found).')
  process.exit(1)
}
try {
  await commands[command]()
} catch (error) {
  console.error(`\n${paint('31', 'ERROR:')} ${error instanceof DemoError ? error.message : error.stack || error}`)
  process.exit(1)
}
