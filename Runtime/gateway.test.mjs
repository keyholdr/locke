import assert from 'node:assert/strict'
import { once } from 'node:events'
import { spawn } from 'node:child_process'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const workerPath = fileURLToPath(new URL('./worker.mjs', import.meta.url))
const history = [{ user: 'My first question\nassistant: still my question', assistant: 'First reply.' }]
const sampling = { temperature: 0.7, top_p: 0.8, top_k: 20, min_p: 0, presence_penalty: 1.5 }

function messages(body) {
  return body.messages.map(({ role, content }) =>
    [role, typeof content === 'string' ? content : content.map(p => p.text).join('')])
}

test('Pi uses only the configured gateway, model and key', {timeout: 30000}, async t => {
  const requests = []
  const server = createServer(async (request, response) => {
    let data = ''
    for await (const chunk of request) data += chunk
    requests.push({ path: request.url, authorization: request.headers.authorization, body: JSON.parse(data || '{}') })
    if (request.url.startsWith('/redirect/')) {
      response.writeHead(307, { location: '/wrong-destination' }).end()
      return
    }
    response.writeHead(200, { 'content-type': 'text/event-stream' })
    const chunk = { id: 'test', object: 'chat.completion.chunk', model: 'example',
      choices: [{index: 0, delta: {role: 'assistant', content: 'Hello'}, finish_reason: 'stop'}] }
    response.end('data: ' + JSON.stringify(chunk) + '\n\ndata: [DONE]\n\n')
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const worker = spawn(process.execPath, [workerPath])
  t.after(() => {
    worker.kill()
    server.closeAllConnections()
    server.close()
  })
  const lines = createInterface({input: worker.stdout})[Symbol.asyncIterator]()
  async function run(path, key, history = []) {
    const baseURL = 'http://127.0.0.1:' + server.address().port + path
    worker.stdin.write(JSON.stringify({
      model: {engine: 'gateway', identifier: 'example', baseURL}, key, system: 'Be brief.', prompt: 'Say hi.',
      history, sampling
    }) + '\n')
    let answer = ''
    for (;;) {
      const {value, done} = await lines.next()
      assert.ok(!done, 'Worker closed early')
      const result = JSON.parse(value)
      if (result.error) return {error: result.error}
      if (result.done) return {answer}
      answer += result.delta
    }
  }

  assert.deepEqual(await run('/custom/v1', 'test-only', history), {answer: 'Hello'})
  assert.equal(requests[0].path, '/custom/v1/chat/completions')
  assert.equal(requests[0].authorization, 'Bearer test-only')
  assert.equal(requests[0].body.model, 'example')
  assert.deepEqual(messages(requests[0].body), [
    ['system', 'Be brief.'], ['user', history[0].user], ['assistant', 'First reply.'], ['user', 'Say hi.']
  ])
  for (const key of Object.keys(sampling)) assert.equal(requests[0].body[key], undefined)
  assert.deepEqual(await run('/v1'), {answer: 'Hello'})
  assert.equal(requests[1].authorization, undefined)
  assert.deepEqual(messages(requests[1].body), [['system', 'Be brief.'], ['user', 'Say hi.']])
  const {error} = await run('/redirect/v1', 'test-only')
  assert.match(error, /gateway/)
  assert.doesNotMatch(error, /test-only|Say hi/)
  assert.ok(requests.every(r => r.path !== '/wrong-destination'))
})

test('local chat and the speed test use the same settings but separate prompts', {timeout: 30000}, async t => {
  const folder = await mkdtemp(join(tmpdir(), 'locke-sampling-'))
  t.after(() => rm(folder, { recursive: true, force: true }))
  const identifier = join(folder, 'captured.gguf')
  // Stand in for llama-server so the real Pi request can be tested without weights.
  await writeFile(join(folder, 'llama-server'), `#!/usr/bin/env node
const arg = flag => process.argv[process.argv.indexOf(flag) + 1]
require('node:http').createServer(async (req, res) => {
  if (req.method === 'GET') return res.end('{}')
  let body = ''
  for await (const chunk of req) body += chunk
  require('node:fs').writeFileSync(arg('--model'), body)
  const payload = JSON.parse(body)
  if (!payload.stream) {
    const count = payload.max_tokens
    res.end(JSON.stringify({usage: {prompt_tokens: 33}, timings: {
      predicted_n: count, predicted_ms: count === 8 ? 700 : 240, prompt_n: 1, prompt_ms: 7
    }, choices: [{message: {content: 'Private completion'}}]}))
    return
  }
  res.writeHead(200, {'content-type': 'text/event-stream'})
  res.end('data: {"choices":[{"index":0,"delta":{"role":"assistant","content":"Hi"},"finish_reason":"stop"}]}\\n\\ndata: [DONE]\\n\\n')
}).listen(Number(arg('--port')), '127.0.0.1')
`, {mode: 0o700})
  const worker = spawn(process.execPath, [workerPath], {env: {...process.env, LOCKE_ENGINES: folder}})
  t.after(() => worker.kill())
  const lines = createInterface({input: worker.stdout})[Symbol.asyncIterator]()
  worker.stdin.write(JSON.stringify({
    model: {engine: 'gguf', identifier}, system: 'Be brief.', history, prompt: 'Say hi.', sampling
  }) + '\n')
  const next = async () => JSON.parse((await lines.next()).value)
  for (;;) {
    const result = await next()
    assert.ifError(result.error)
    if (result.done) break
  }
  const body = JSON.parse(await readFile(identifier, 'utf8'))
  for (const [key, value] of Object.entries(sampling)) assert.equal(body[key], value, key)
  assert.deepEqual(messages(body).map(([role]) => role), ['system', 'user', 'assistant', 'user'])

  const request = { benchmark: true, model: {engine: 'gguf', identifier}, sampling, history, prompt: 'Private text' }
  worker.stdin.write(JSON.stringify(request) + '\n')
  for (const pass of [0, 1, 2, 3]) {
    assert.deepEqual(await next(), {pass})
    if (pass === 0) continue
    const { enginePID, ...event } = await next()
    assert.ok(Number.isSafeInteger(enginePID) && enginePID > 0 && enginePID !== worker.pid)
    assert.deepEqual(event, {sample: {
      tokens: 64, milliseconds: 240, inputTokens: 33, evaluatedTokens: 1, promptMilliseconds: 7
    }})
  }
  assert.deepEqual(await next(), {done: true})
  const testBody = JSON.parse(await readFile(identifier, 'utf8'))
  for (const [key, value] of Object.entries(sampling)) assert.equal(testBody[key], value)
  assert.equal(testBody.stream, false)
  assert.equal(testBody.messages.length, 1)
  assert.doesNotMatch(JSON.stringify(testBody), /Private text|My first question/)
  worker.stdin.write(JSON.stringify({ ...request, model: {engine:'gateway', identifier} }) + '\n')
  assert.match((await next()).error, /Only local models/)
})
