// Builds the single deployment package that CodeDeploy installs on a blue or green EC2 instance.
//
//   node scripts/package.mjs            local run (missing deployment files only warn)
//   node scripts/package.mjs --strict   CI run (missing deployment files fail the build)
//
// Output: artifact/
//   appspec.yml            CodeDeploy instructions (added in part 3)
//   deploy/                lifecycle hook scripts run on the instance (added in part 3)
//   app/
//     src/                 backend code
//     public/              built storefront (frontend/dist)
//     node_modules/        production dependencies only
//     package.json, package-lock.json
//     version.json         exact release: version, commit, build number, time
//
// CodeBuild zips artifact/ and stores it in S3; CodeDeploy downloads and unpacks it.
import { execSync } from 'node:child_process'
import { chmodSync, cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('..', import.meta.url))
const strict = process.argv.includes('--strict')
const out = join(root, 'artifact')
const app = join(out, 'app')

function step(message) {
  console.log(`\n==> ${message}`)
}

function run(command, cwd) {
  execSync(command, { cwd, stdio: 'inherit' })
}

function gitCommit() {
  // In CodeBuild the commit comes from the environment; locally from git.
  const fromCodeBuild = process.env.CODEBUILD_RESOLVED_SOURCE_VERSION
  if (fromCodeBuild) return fromCodeBuild.slice(0, 7)
  try {
    return execSync('git rev-parse --short=7 HEAD', { cwd: root }).toString().trim()
  } catch {
    return 'unknown'
  }
}

step('Cleaning artifact/')
rmSync(out, { recursive: true, force: true })
mkdirSync(app, { recursive: true })

step('Building the storefront (frontend/dist)')
run('npm run build', join(root, 'frontend'))

step('Copying backend code and storefront')
cpSync(join(root, 'backend', 'src'), join(app, 'src'), { recursive: true })
cpSync(join(root, 'backend', 'package.json'), join(app, 'package.json'))
cpSync(join(root, 'backend', 'package-lock.json'), join(app, 'package-lock.json'))
cpSync(join(root, 'frontend', 'dist'), join(app, 'public'), { recursive: true })

step('Installing production dependencies only')
// Installing here means EC2 instances need no npm access at deploy time,
// and dev tools (eslint, etc.) never reach production.
run('npm ci --omit=dev --ignore-scripts --no-audit --no-fund', app)

step('Writing version.json')
const pkg = JSON.parse(readFileSync(join(root, 'backend', 'package.json'), 'utf8'))
const commit = gitCommit()
const buildInfo = {
  version: `${pkg.version}+${commit}`,
  commit,
  buildNumber: process.env.CODEBUILD_BUILD_NUMBER || 'local',
  builtAt: new Date().toISOString(),
}
writeFileSync(join(app, 'version.json'), JSON.stringify(buildInfo, null, 2) + '\n')
console.log(buildInfo)

step('Adding CodeDeploy files (appspec.yml, deploy/)')
const deployFiles = ['appspec.yml', 'deploy']
const missing = deployFiles.filter(name => !existsSync(join(root, name)))
if (missing.length > 0) {
  const message = `Missing deployment files: ${missing.join(', ')}`
  if (strict) {
    console.error(`ERROR: ${message}`)
    process.exit(1)
  }
  console.warn(`WARNING: ${message} (allowed in a local run; required with --strict)`)
}
for (const name of deployFiles.filter(name => !missing.includes(name))) {
  cpSync(join(root, name), join(out, name), { recursive: true })
}
// CodeDeploy executes hook scripts directly, so they must be executable on Linux.
const scriptsDir = join(out, 'deploy', 'scripts')
if (existsSync(scriptsDir)) {
  for (const file of readdirSync(scriptsDir).filter(f => f.endsWith('.sh'))) {
    chmodSync(join(scriptsDir, file), 0o755)
  }
}

console.log(`\nPackage ready: ${out}`)
