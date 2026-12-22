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
function showPending(pending, draft) {
  const first = pending[0];
  const question = first?.reason === 'input_required';
  byId('question').hidden = !question;
  byId('approval').hidden = first?.reason !== 'tool_call_confirmation';
  byId('handoff').hidden = !first || settings().scenario !== 'replacement';
  byId('open').href = '?' + new URLSearchParams({ ...settings(), thread: threadId });
  byId('review').textContent = draft
    ? `Replace order 42 · ${draft.quantity} × ${draft.item} to ${draft.destination}`
    : 'A tool needs your decision.';
  if (!question) return;
  byId('questionText').textContent = first.message;
  const choices = first.responseSchema.enum;
  byId('choice').hidden = !choices;
  byId('details').hidden = Boolean(choices);
  byId('destination').disabled = byId('quantity').disabled = Boolean(choices);
  byId('item').replaceChildren(...(choices || []).map((item) => new Option(item, item)));
}

async function reopen(expectedId) {
  setBusy(true);
  try {
    const response = await fetch('/pending?' + new URLSearchParams({ thread: threadId }), {
      headers: { 'X-Demo-Actor': settings().actor },
    });
    const data = await response.json();
    const first = data.interrupts[0];
    if (!first || (expectedId && first.id !== expectedId)) throw new Error();
    if (first.reason === 'tool_call_confirmation' && !data.draft) throw new Error();
    interrupts = data.interrupts;
    showPending(interrupts, data.draft);
    status('interrupt');
  } catch {
    incomplete = true;
    showPending([]);
    status('No pending request available. Start a new conversation.');
  } finally {
    setBusy(false);
  }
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
      if (settings().scenario !== 'replacement') showPending(pending);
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
  for (const id of ['reset', 'backend', 'actor', 'scenario', 'approve', 'deny', 'answer', 'decline']) byId(id).disabled = value;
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
  showPending([]);
  byId('question').reset();
  byId('prompt').value = settings().scenario === 'replacement' ? 'Replace an item in order 42.' : 'Cancel order 42.';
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
  showPending([]);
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
        showPending(pending);
      }
      status(`HTTP ${httpStatus}: request refused. Check the decision or start a new conversation.`);
    } else if (!terminal) status('Stream incomplete. Reconnect or start a new conversation.');
    if (settings().scenario === 'replacement' && interrupts.length) {
      if (interrupts[0].reason === 'input_required') showPending(interrupts);
      else await reopen(interrupts[0].id);
    }
    setBusy(false);
  }
}
const expired = () => interrupts.some((item) => Date.parse(item.expiresAt) <= Date.now());
const decide = (approved) => execute(interrupts.map((i) => (!approved && expired()
  ? { interruptId: i.id, status: 'cancelled' }
  : { interruptId: i.id, status: 'resolved', payload: { approved } })));
async function execute(resume) {
  if (busy || (!resume && (incomplete || interrupts.length > 0))) return;
  // An expired interrupt takes no answer. Cancelling it still frees the thread.
  if (expired() && resume?.some((entry) => entry.status !== 'cancelled')) {
    status(interrupts[0].reason === 'input_required'
      ? 'Question expired. Decline to abandon it.' : 'Decision expired. Deny to abandon it.');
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
byId('question').onsubmit = (event) => {
  event.preventDefault();
  const payload = byId('details').hidden ? byId('item').value :
    { quantity: byId('quantity').valueAsNumber, destination: byId('destination').value };
  execute([{ interruptId: interrupts[0].id, status: 'resolved', payload }]);
};
byId('decline').onclick = () => execute([{ interruptId: interrupts[0].id, status: 'cancelled' }]);
byId('approve').onclick = () => decide(true);
byId('deny').onclick = () => decide(false);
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
if (settings().scenario === 'replacement' && query.get('thread')) {
  threadId = query.get('thread');
  agent = createAgent();
  reopen();
}
