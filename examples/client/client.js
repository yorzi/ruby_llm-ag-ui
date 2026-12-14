import { HttpAgent } from '@ag-ui/client';

const byId = (id) => document.getElementById(id);
const query = new URLSearchParams(location.search);
for (const name of ['backend', 'actor', 'scenario']) {
  if ([...byId(name).options].some((o) => o.value === query.get(name))) byId(name).value = query.get(name);
}
const settings = () => Object.fromEntries(['backend', 'actor', 'scenario'].map((n) => [n, byId(n).value]));
let agent, threadId, interrupts = [], lastInput, busy = false, disconnected = false;
let httpStatus, incomplete = false;
const events = [];
const status = (text) => { byId('status').textContent = text; };
function render(messages) {
  byId('messages').replaceChildren(...messages.filter((m) => m.content && m.role !== 'activity').map((m) => {
    const item = document.createElement('li');
    item.textContent = `${m.role}: ${typeof m.content === 'string' ? m.content : JSON.stringify(m.content)}`;
    return item;
  }));
}
function subscriber(replay = false) {
  return {
    onEvent({ event }) {
      events.push(event);
      byId('events').textContent = events.map((e) => JSON.stringify(e)).join('\n');
    },
    onMessagesChanged({ messages }) { if (!replay) render(messages); },
    onRunFinishedEvent({ outcome, interrupts: pending = [] }) {
      interrupts = pending;
      status(replay ? `reconnected: ${outcome}` : outcome);
      byId('approval').hidden = pending.length === 0;
    },
    onRunErrorEvent({ event }) { status(`error: ${event.code}`); },
    onToolCallResultEvent({ event }) { byId('tool').textContent = `Tool result: ${event.content}`; },
    onActivitySnapshotEvent({ event }) {
      byId('progress').textContent = `Tool progress: ${JSON.stringify(event.content)}`;
    },
  };
}
function setBusy(value, live = false) {
  busy = value;
  byId('run').disabled = value || incomplete || interrupts.length > 0;
  for (const id of ['reset', 'backend', 'actor', 'scenario', 'approve', 'deny']) byId(id).disabled = value;
  byId('reconnect').disabled = value || interrupts.length > 0 || !lastInput;
  for (const id of ['cancel', 'disconnect']) byId(id).disabled = !value || !live;
}
function createAgent(initialMessages = [], initialState = {}) {
  const { backend, actor, scenario } = settings();
  return new HttpAgent({
    url: `${location.origin}/${backend === 'rails' ? 'agent' : 'core'}`,
    threadId, initialMessages, initialState,
    headers: { 'X-Demo-Actor': actor, 'X-Demo-Scenario': scenario },
    async fetch(url, init) {
      lastInput = JSON.parse(init.body);
      const response = await fetch(url, init);
      httpStatus = response.status;
      return response;
    },
  });
}
function reset() {
  threadId = crypto.randomUUID();
  agent = createAgent();
  incomplete = false;
  interrupts = []; lastInput = undefined; events.length = 0;
  setBusy(false);
  render([]); status('idle');
  byId('approval').hidden = true;
  byId('reconnect').disabled = true;
  for (const name of ['events', 'tool', 'progress']) byId(name).textContent = '';
}
async function stream(client, options, replay = false) {
  const pending = interrupts;
  const offset = events.length;
  disconnected = false;
  httpStatus = undefined;
  interrupts = [];
  setBusy(true, !replay);
  status(replay ? 'reconnecting' : 'running');
  byId('approval').hidden = true;
  try {
    await client.runAgent(options, subscriber(replay));
  } catch {
    // A transport failure can leave the original producer running.
  } finally {
    const terminal = events.slice(offset).some((e) => e.type === 'RUN_FINISHED' || e.type === 'RUN_ERROR');
    incomplete = !terminal;
    if (disconnected) status('disconnected');
    else if (httpStatus >= 400) {
      if (!replay && httpStatus < 500) {
        interrupts = pending;
        byId('approval').hidden = pending.length === 0;
      }
      status(`HTTP ${httpStatus}: request refused. Check the decision or start a new conversation.`);
    } else if (!terminal) status('Stream incomplete. Reconnect or start a new conversation.');
    setBusy(false);
  }
}
async function execute(resume) {
  if (busy || (!resume && (incomplete || interrupts.length > 0))) return;
  if (resume && interrupts.some((item) => Date.parse(item.expiresAt) <= Date.now())) {
    status('Decision expired. Start a new conversation.');
    byId('approval').hidden = true;
    return;
  }
  if (!resume) agent.addMessage({ id: crypto.randomUUID(), role: 'user', content: byId('prompt').value });
  await stream(agent, { runId: crypto.randomUUID(), ...(resume ? { resume } : {}) });
}
byId('disconnect').onclick = () => { disconnected = true; agent.abortRun(); };
byId('cancel').onclick = async () => {
  if (!busy || !lastInput) return;
  byId('cancel').disabled = true;
  try {
    const response = await fetch('/cancel', { method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Demo-Actor': settings().actor },
      body: JSON.stringify({ threadId, runId: lastInput.runId, messages: [] }),
    });
    if (!response.ok && busy) status(`cancel refused: ${response.status}`);
  } catch (error) { if (busy) status(`cancel failed: ${error.message}`); }
};
byId('turn').addEventListener('submit', (event) => { event.preventDefault(); execute(); });
byId('approve').onclick = () => execute(interrupts.map((i) => ({ interruptId: i.id, status: 'resolved' })));
byId('deny').onclick = () => execute(interrupts.map((i) => ({ interruptId: i.id, status: 'cancelled' })));
byId('reset').onclick = reset;
for (const name of ['backend', 'actor', 'scenario']) byId(name).onchange = reset;
byId('reconnect').onclick = async () => {
  if (busy || !lastInput) return;
  const input = structuredClone(lastInput);
  const replay = createAgent(input.messages, input.state);
  await stream(replay, { runId: input.runId, tools: input.tools, context: input.context,
    forwardedProps: input.forwardedProps, resume: input.resume }, true);
};
window.demo = { get messages() { return agent.messages; }, get events() { return events; }, get threadId() { return threadId; }, get input() { return lastInput; } };
reset();
