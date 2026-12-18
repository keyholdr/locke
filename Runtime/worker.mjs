import { spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { once } from 'node:events'
import { mkdtemp, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { createInterface } from 'node:readline'
import { setTimeout as delay } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'
import { Agent } from '@earendil-works/pi-agent-core'
import { streamSimple } from '@earendil-works/pi-ai/api/openai-completions'

const root = fileURLToPath(new URL('.', import.meta.url))
const engines = process.env.LOCKE_ENGINES ?? join(root, 'Engines')
const children = new Set()
let active, local, stopping = false
const send = value => process.stdout.write(JSON.stringify(value) + '\n')

function launch(executable, args, options) {
  const child = spawn(executable, args, { stdio: ['pipe','pipe','pipe'], ...options })
  children.add(child)
  child.once('close', () => children.delete(child))
  child.on('error', error => { child.fault = error })
  child.stdin.on('error', () => {})
  child.stderr.resume()
  return child
}

async function stop(child) {
  if (!child || !children.has(child)) return
  const done = new Promise(resolve => child.once('close', resolve))
  child.kill('SIGTERM')
  const timer = setTimeout(() => child.kill('SIGKILL'), 900)
  await done
  clearTimeout(timer)
}

async function shutdown() {
  if (stopping) return
  stopping = true
  active?.abort()
  await Promise.all([...children].map(stop))
  if (local?.dir) await rm(local.dir, { recursive: true, force: true })
  process.exit(0)
}

for (const signal of ['SIGTERM', 'SIGINT', 'SIGHUP']) process.once(signal, shutdown)
process.stdout.on('error', shutdown)

async function portNumber() {
  const server = createServer().listen(0, '127.0.0.1')
  await once(server, 'listening')
  const port = server.address().port
  await new Promise(resolve => server.close(resolve))
  return String(port)
}

async function startupBudget(engine, identifier) {
  // Allow extra cold-load time for large, sharded models on external volumes.
  const base = 90_000
  try {
    let files = [identifier]
    if (engine === 'mlx') {
      files = (await readdir(identifier)).filter(name => name.endsWith('.safetensors'))
        .map(name => join(identifier, name))
    } else if (/-00001-of-\d{5}\.gguf$/.test(identifier)) {
      const prefix = identifier.slice(0, -'00001-of-00000.gguf'.length)
      files = (await readdir(dirname(identifier))).map(name => join(dirname(identifier), name))
        .filter(path => path.startsWith(prefix) && /-\d{5}-of-\d{5}\.gguf$/.test(path))
    }
    const sizes = await Promise.all(files.map(file => stat(file)))
    const bytes = sizes.reduce((total, file) => total + file.size, 0)
    return Math.max(base, Math.min(900_000, bytes / 500_000))
  } catch {
    return base
  }
}

async function loadLocal({ engine, identifier }) {
  if (local?.path === identifier && children.has(local.child)) return local
  if (local) {
    await stop(local.child)
    await rm(local.dir, { recursive: true, force: true })
  }
  const dir = await mkdtemp(join(tmpdir(), 'locke-engine-'))
  const key = randomBytes(32).toString('hex')
  const keyFile = join(dir, 'key')
  await writeFile(keyFile, key, { mode: 0o600 })
  const port = await portNumber()
  const url = 'http://127.0.0.1:' + port
  const child = engine === 'gguf'
    ? launch(join(engines, 'llama-server'), ['--model', identifier, '--host','127.0.0.1','--port',port,
        '--api-key-file',keyFile,'--parallel','1','--ctx-size','8192','--no-webui','--jinja','--reasoning','off',
        '--chat-template-kwargs','{"enable_thinking":false}'], { cwd: dir })
    : launch(join(engines,'python/bin/python3'), ['-B','-s',join(root,'mlx_server.py'),identifier,port,keyFile],
        { cwd: dir, env: { ...process.env, PYTHONPATH: join(engines,'mlx'), HF_HUB_OFFLINE:'1' } })
  child.stdout.resume()
  local = { child, dir, key, url, path: identifier }
  const deadline = Date.now() + await startupBudget(engine, identifier)
  while (Date.now() < deadline && !stopping) {
    if (child.fault || !children.has(child)) break
    try {
      const response = await fetch(url + '/health', {
        signal: AbortSignal.timeout(800), redirect: 'error'
      })
      // Refuse a different service that won a race for this port.
      if (response.ok && children.has(child)) {
        const check = await fetch(url + '/v1/models', {
          headers: { Authorization: 'Bearer ' + key }, signal: AbortSignal.timeout(1500), redirect: 'error'
        })
        if (check.ok && children.has(child)) {
          await rm(keyFile, { force: true })
          return local
        }
      }
    } catch {}
    await delay(150)
  }
  await stop(child)
  throw Error('The local engine could not load this model. Check the file, available memory and engine installation.')
}

// Run directly against the same warm local engine as chat. Only counters
// leave this function. Never use a user's conversation or a remote provider.
async function benchmark({ model, sampling }) {
  if (!['gguf', 'mlx'].includes(model.engine)) throw Error('Only local models can run a speed test.')
  const engine = await loadLocal(model)
  for (let pass = 0; pass <= 3; pass++) {
    if (stopping) throw Error('Speed test stopped.')
    send({ pass })
    const limit = pass === 0 ? 8 : 64
    let timings, usage
    try {
      const response = await fetch(engine.url + '/v1/chat/completions', {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(120_000),
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + engine.key },
        body: JSON.stringify({
          ...sampling, model: 'local', stream: false, max_tokens: limit,
          messages: [{ role: 'user', content: 'Write a detailed 500-word story about a lighthouse keeper on a remote island. Begin with the first paragraph.' }]
        })
      })
      if (response.ok) ({ timings, usage } = await response.json())
    } catch (error) {
      if (error.name === 'TimeoutError') throw Error('The speed test took too long. Close other apps and try again.')
    }
    if (!timings) throw Error('The local model could not complete the speed test.')
    if (pass === 0) continue
    const tokens = timings?.predicted_n
    const milliseconds = timings?.predicted_ms
    if (!Number.isInteger(tokens) || tokens < 16 || tokens > limit ||
        !Number.isFinite(milliseconds) || milliseconds <= 0) {
      throw Error('The model returned too little timing data. Try the speed test again.')
    }
    // Emit at each pass boundary so the host can sample the engine's memory.
    // llama.cpp may reuse cached input. Keep evaluated and total input separate.
    const sample = { tokens, milliseconds }
    if (Number.isSafeInteger(usage?.prompt_tokens) && usage.prompt_tokens > 0)
      sample.inputTokens = usage.prompt_tokens
    if (Number.isSafeInteger(timings.prompt_n) && timings.prompt_n > 0 &&
        Number.isFinite(timings.prompt_ms) && timings.prompt_ms > 0) {
      sample.evaluatedTokens = timings.prompt_n
      sample.promptMilliseconds = timings.prompt_ms
    }
    if (model.engine === 'mlx' && Number.isSafeInteger(timings.peak_bytes) && timings.peak_bytes > 0)
      sample.mlxPeakBytes = timings.peak_bytes
    send({ sample, enginePID: engine.child.pid })
  }
}

// Pi expects full assistant messages even when restoring text-only history.
function conversation(history, model) {
  const timestamp = Date.now()
  return history.flatMap(({ user, assistant }) => [
    { role: 'user', content: user, timestamp },
    {
      role: 'assistant', content: [{ type: 'text', text: assistant }], timestamp,
      api: model.api, provider: model.provider, model: model.id, stopReason: 'stop',
      usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0,
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } }
    }
  ])
}

async function runPi({ model, system, history = [], prompt, key, sampling }) {
  const gateway = model.engine === 'gateway'
  const remote = gateway || model.engine === 'venice'
  const engine = remote ? null : await loadLocal(model)
  if (stopping) return
  const baseUrl = gateway ? model.baseURL : remote ? 'https://api.venice.ai/api/v1' : engine.url + '/v1'
  // Pi needs a nonempty token. Omit the Authorization header for keyless servers.
  const gatewayFetch = async (input, init) => {
    const request = new Request(input, init)
    if (request.url !== new URL(baseUrl + '/chat/completions').href) throw Error('Unexpected gateway destination.')
    if (!key) request.headers.delete('authorization')
    return fetch(request, { redirect: 'error' })
  }
  const target = {
    id: remote ? model.identifier : 'local', name: 'Locke', provider: remote ? model.engine : 'locke',
    api: 'openai-completions', baseUrl,
    reasoning: false, input: ['text'], contextWindow: 8192, maxTokens: 1536,
    cost: { input:0, output:0, cacheRead:0, cacheWrite:0 },
    compat: { supportsDeveloperRole:false, supportsStore:false, maxTokensField:'max_tokens' }
  }
  const agent = new Agent({
    initialState: {
      systemPrompt: system, tools: [], thinkingLevel: 'off',
      model: target, messages: conversation(history, target)
    },
    streamFn: (m, ctx, options) => streamSimple(m, ctx, {
      ...options, apiKey: remote ? (key || 'no-key') : engine.key, maxTokens:1536,
      samplingParams: remote ? undefined : sampling,
      ...(gateway ? { fetch: gatewayFetch } : {})
    })
  })
  active = agent
  let visible = ''
  const off = agent.subscribe(event => {
    if (event.type !== 'message_update') return
    const e = event.assistantMessageEvent
    if (e?.type === 'text_delta') {
      visible += e.delta
      send({ delta: e.delta })
    }
  })
  try {
    await agent.prompt(prompt)
    const last = agent.state.messages.at(-1)
    if (last?.role !== 'assistant' || ['error','aborted'].includes(last.stopReason)) {
      if (gateway) throw Error('Your gateway couldn’t reply. Check the address, model ID and API key.')
      throw Error(remote ? 'Venice could not complete the reply. Check the model, key and credits.' :
        'Local inference failed. Try a shorter message or reload the model.')
    }
    if (!visible) send({delta: last.content.filter(c => c.type === 'text').map(c => c.text).join('')})
  } finally {
    off()
    active = undefined
  }
}

// Pass private prompts through stdin or an owner-only temporary file, never through shell interpolation.
async function runOfficial({ model, system, history = [], prompt }) {
  const dir = await mkdtemp(join(tmpdir(), 'locke-turn-'))
  // These CLI harnesses accept a single text input.
  const transcript = history.map(({user, assistant}) => 'user: ' + user + '\nassistant: ' + assistant)
  const text = [system, ...transcript, 'Latest request:\n' + prompt].join('\n\n')
  const output = join(dir,'answer')
  const input = join(dir,'request.txt')
  const cli = model.engine
  const args = {
    codex: ['exec','--ephemeral','--ignore-user-config','--ignore-rules','--skip-git-repo-check',
      '--sandbox','read-only','--output-last-message',output,'-'],
    claude: ['-p','--output-format','text','--no-session-persistence','--strict-mcp-config',
      '--setting-sources','','--tools','','--permission-mode','dontAsk'],
    antigravity: ['--mode=default','-p','Read request.txt here and answer it as text. Use no other tools.']
  }
  try {
    if (cli === 'antigravity') await writeFile(input, text, { mode:0o600 })
    const child = launch(cli === 'antigravity' ? 'agy' : cli, args[cli], { cwd:dir })
    let reply = ''
    child.stdout.setEncoding('utf8').on('data', chunk => { reply += chunk })
    child.stdin.end(cli === 'antigravity' ? '' : text)
    const [status] = await once(child,'close')
    if (status !== 0) throw Error('Check that the official app is installed and signed in, then retry.')
    send({ delta: cli === 'codex' ? await readFile(output,'utf8') : reply })
  } finally {
    await rm(dir, { recursive:true, force:true })
  }
}

const lines = createInterface({ input:process.stdin, crlfDelay:Infinity })
lines.on('close', shutdown)
for await (const line of lines) {
  try {
    const request = JSON.parse(line)
    if (request.benchmark) {
      await benchmark(request)
      send({ done: true })
      continue
    }
    if (['gguf','mlx','venice','gateway'].includes(request.model.engine)) await runPi(request)
    else await runOfficial(request)
    send({ done:true })
  } catch (error) {
    send({ error:error.code === 'ENOENT' ? 'Install and sign in to the official provider app first.' : error.message })
  }
}
