import { test } from 'node:test';
import assert from 'node:assert/strict';
import { compactEvents } from '@ag-ui/client';

function compact(...events) {
  const ids = { threadId: 'orders', runId: 'r' };
  return compactEvents([{ type: 'RUN_STARTED', ...ids }, ...events, { type: 'RUN_FINISHED', ...ids }]);
}

test('parallel tools retain their starting order when the second result comes first', () => {
  const start = (toolCallId) => ({ type: 'TOOL_CALL_START', toolCallId, toolCallName: 'lookup' });
  const end = (toolCallId) => ({ type: 'TOOL_CALL_END', toolCallId });
  const result = compact(start('order'), start('stock'), end('stock'), end('order'));
  const calls = result.filter((e) => e.type === 'TOOL_CALL_START');
  assert.deepEqual(calls.map((e) => e.toolCallId), ['order', 'stock']);
});

test('a message snapshot separates earlier and later text deltas', () => {
  const messageId = 'answer';
  const content = (delta) => ({ type: 'TEXT_MESSAGE_CONTENT', messageId, delta });
  const result = compact(
    { type: 'TEXT_MESSAGE_START', messageId, role: 'assistant' },
    content('old'),
    { type: 'MESSAGES_SNAPSHOT', messages: [{ id: messageId, role: 'assistant', content: 'new' }] },
    content(' tail'),
    { type: 'TEXT_MESSAGE_END', messageId },
  );
  const updates = result.filter((e) => ['TEXT_MESSAGE_CONTENT', 'MESSAGES_SNAPSHOT'].includes(e.type));
  assert.deepEqual(updates.map((e) => e.delta ?? e.messages[0].content), ['old', 'new', ' tail']);
});
