import { test, expect } from '@playwright/test';
import { writeFile } from 'node:fs/promises';

test.beforeEach(async ({ page, baseURL }) => {
  await page.route('**/*', (route) => {
    if (new URL(route.request().url()).origin === baseURL) return route.continue();
    return route.abort('blockedbyclient');
  });
});
test.afterEach(async ({ page }, testInfo) => {
  if (page.isClosed()) return;
  await page.screenshot({ path: testInfo.outputPath(`${testInfo.status}.png`), fullPage: true });
  const events = await page.evaluate(() => window.demo?.events || []);
  await writeFile(testInfo.outputPath('events.json'), JSON.stringify(events, null, 2));
});
async function stats(page, request) {
  const thread = await page.evaluate(() => window.demo.threadId);
  return (await request.get(`/stats?thread=${thread}`, { headers: { 'X-Demo-Actor': 'alice' } })).json();
}
test('plain Ruby rejects changed input before returning a streaming body', async ({ page, request }) => {
  const headers = { 'X-Demo-Actor': 'alice', 'X-Demo-Scenario': 'text', Accept: 'text/event-stream' };
  await page.goto('/?backend=core&scenario=text');
  await page.getByRole('button', { name: 'Run turn', exact: true }).click();
  await expect(page.locator('#status')).toHaveText('success');
  const data = await page.evaluate(() => window.demo.input);
  const post = (overrides = {}) => request.post('/core', { headers, data: { ...data, ...overrides } });
  for (const extra of [{ state: { page: 2 } },
    { runId: 'answer', resume: [{ interruptId: 'unknown', status: 'cancelled' }] }]) {
    const refusal = await post(extra);
    expect(refusal.status()).toBe(409);
    expect(refusal.headers()['content-type']).toContain('text/plain');
    expect(await refusal.text()).not.toContain('data: ');
  }
  expect(await (await post()).text()).toContain('STATE_SNAPSHOT');
  const result = await request.get('/stats?thread=' + data.threadId, { headers });
  expect(await result.json()).toMatchObject({ turns: 1, effects: 0 });
});

for (const backend of ['core', 'rails']) {
  test(`${backend}: another client resumes a replacement and approves the reviewed draft`, async ({ page, request, browser, baseURL }, testInfo) => {
    await page.goto(`/?backend=${backend}&scenario=replacement`);
    await page.locator('#run').click();
    await expect(page.locator('#question')).toContainText('Which item', { timeout: 2500 });
    await expect(page.locator('#approve')).toBeHidden();
    await page.getByLabel('Item', { exact: true }).selectOption('plate');
    await page.locator('#answer').click();
    await expect(page.getByLabel('Quantity')).toBeVisible();
    await page.screenshot({ path: testInfo.outputPath('details.png'), fullPage: true });
    const link = await page.locator('#open').getAttribute('href');
    const thread = await page.evaluate(() => window.demo.threadId);
    const other = await request.get('/pending?thread=' + thread, { headers: { 'X-Demo-Actor': 'bob' } });
    expect((await other.json()).interrupts).toEqual([]);
    const second = await browser.newPage({ baseURL });
    try {
      await second.route('**/*', (route) => new URL(route.request().url()).origin === baseURL ?
        route.continue() : route.abort('blockedbyclient'));
      await second.goto(link);
      await expect(second.getByLabel('Quantity')).toBeVisible();
      await second.getByLabel('Quantity').fill('2');
      await second.getByLabel('Destination').fill('desk');
      await second.locator('#answer').click();
      await expect(second.locator('#review')).toContainText('2 × plate to desk');
      await expect(second.locator('#question')).toBeHidden();
      expect((await stats(second, request)).effects).toBe(0);
      await second.screenshot({ path: testInfo.outputPath('review.png'), fullPage: true });
      await second.locator('#approve').click();
      await expect(second.locator('#status')).toHaveText('success');
      await second.locator('#reconnect').click();
      await expect(second.locator('#status')).toHaveText('reconnected: success');
      expect(await stats(second, request)).toMatchObject({ turns: 4, effects: 1 });
      const events = await second.evaluate(() => window.demo.events);
      await second.screenshot({ path: testInfo.outputPath('second', 'completed.png') });
      await writeFile(testInfo.outputPath('second', 'events.json'), JSON.stringify(events));
    } finally {
      await second.close();
    }
  });

  test(`${backend}: declining a question never applies an order`, async ({ page, request }) => {
    await page.goto(`/?backend=${backend}&scenario=replacement`);
    await page.locator('#run').click();
    await expect(page.locator('#question')).toBeVisible();
    await page.locator('#decline').click();
    await expect(page.locator('#status')).toHaveText('success');
    expect((await stats(page, request)).effects).toBe(0);
  });

  test(`${backend}: real client streams two turns and reconnects without duplicate text`, async ({ page, request }) => {
    await page.goto(`/?backend=${backend}&scenario=text`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
    await expect(page.getByRole('list', { name: 'Messages' })).toContainText('Hello from the offline Ruby host.');
    await page.getByLabel('Message', { exact: true }).fill('Another turn');
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
    await expect(page.locator('#messages')).toContainText('Follow-up turn 2');
    const before = await page.locator('#messages').textContent();
    await page.getByRole('button', { name: 'Reconnect completed run' }).click();
    await expect(page.locator('#status')).toHaveText('reconnected: success');
    expect(await page.locator('#messages').textContent()).toBe(before);
    expect((await stats(page, request)).turns).toBe(2);
  });

  test(`${backend}: approval resumes the original tool once`, async ({ page, request }, testInfo) => {
    await page.goto(`/?backend=${backend}`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    expect((await stats(page, request)).effects).toBe(0);
    await page.getByRole('button', { name: 'Approve', exact: true }).click();
    await expect(page.locator('#progress')).toContainText('"value":1');
    await expect(page.locator('#status')).toHaveText('running');
    await page.screenshot({ path: testInfo.outputPath('progress-running.png'), fullPage: true });
    await expect(page.locator('#status')).toHaveText('success');
    await expect(page.locator('#tool')).toContainText('[redacted]');
    expect((await stats(page, request)).effects).toBe(1);
    await expect(page.locator('#progress')).toContainText('"value":3');
    const events = await page.evaluate(() => window.demo.events);
    expect(events.filter((e) => e.type === 'TOOL_CALL_START')).toHaveLength(1);
    const progress = events.filter((e) => e.type === 'ACTIVITY_SNAPSHOT');
    expect(progress).toHaveLength(2);
    expect(progress[0].messageId).toBe(progress[1].messageId);
    expect(progress.every((e) => e.replace && e.activityType === 'TOOL_PROGRESS')).toBe(true);
    expect(JSON.stringify(events)).not.toContain('fixture-secret');
    expect(events.find((e) => e.type === 'TOOL_CALL_RESULT').toolCallId)
      .toBe(events.find((e) => e.type === 'TOOL_CALL_START').toolCallId);
    const originalCall = events.find((e) => e.type === 'TOOL_CALL_START').toolCallId;
    const messages = await page.evaluate(() => window.demo.messages);
    expect(messages.flatMap((m) => m.toolCalls || []).filter((c) => c.id === originalCall)).toHaveLength(1);
    expect(messages.filter((m) => m.role === 'tool' && m.toolCallId === originalCall)).toHaveLength(1);
    const visibleBeforeReplay = await page.locator('#messages').textContent();
    await page.getByRole('button', { name: 'Reconnect completed run' }).click();
    await expect(page.locator('#status')).toHaveText('reconnected: success');
    expect(await page.locator('#messages').textContent()).toBe(visibleBeforeReplay);
    expect((await stats(page, request)).effects).toBe(1);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
    expect((await stats(page, request)).effects).toBe(1);
  });

  test(`${backend}: denial never executes the fixture tool on a mobile viewport`, async ({ page, request }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(`/?backend=${backend}`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    await page.getByRole('button', { name: 'Deny', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
    await expect(page.locator('#messages')).toContainText('Order 42 was left alone.');
    expect((await stats(page, request)).effects).toBe(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  });

  test(`${backend}: an interrupt blocks another turn and a new conversation restores controls`, async ({ page }) => {
    await page.goto(`/?backend=${backend}`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    await expect(page.getByRole('button', { name: 'Run turn', exact: true })).toBeDisabled();
    const before = await page.evaluate(() => window.demo.threadId);
    await page.getByRole('button', { name: 'New conversation' }).click();
    await expect(page.locator('#status')).toHaveText('idle');
    await expect(page.getByRole('button', { name: 'Run turn', exact: true })).toBeEnabled();
    expect(await page.evaluate(() => window.demo.threadId)).not.toBe(before);
    await page.getByLabel('Scenario', { exact: true }).selectOption('text');
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
  });

  test(`${backend}: active host cancellation is scoped to the exact run`, async ({ page, request }, testInfo) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(`/?backend=${backend}`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    await page.getByRole('button', { name: 'Approve', exact: true }).click();
    await expect(page.locator('#progress')).toContainText('"value":1');
    const input = await page.evaluate(() => window.demo.input);
    const payload = { threadId: input.threadId, runId: input.runId, messages: [] };
    const otherActor = await request.post('/cancel', { data: payload, headers: { 'X-Demo-Actor': 'bob' } });
    expect(otherActor.status()).toBe(404);
    const otherRun = await request.post('/cancel', { data: { ...payload, runId: 'old-run' },
      headers: { 'X-Demo-Actor': 'alice' } });
    expect(otherRun.status()).toBe(404);
    await page.getByRole('button', { name: 'Cancel server run', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('cancelled');
    await page.screenshot({ path: testInfo.outputPath('cancelled.png'), fullPage: true });
    expect((await stats(page, request)).effects).toBe(0);
    await page.getByRole('button', { name: 'Reconnect completed run' }).click();
    await expect(page.locator('#status')).toHaveText('reconnected: cancelled');
    const inactive = await request.post('/cancel', { data: payload, headers: { 'X-Demo-Actor': 'alice' } });
    expect(inactive.status()).toBe(409);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('success');
    expect((await stats(page, request)).effects).toBe(0);
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  });

  test(`${backend}: HTTP abort leaves the producer running and reconnect never repeats its tool`, async ({ page, request }, testInfo) => {
    await page.goto(`/?backend=${backend}`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    await page.getByRole('button', { name: 'Approve', exact: true }).click();
    await expect(page.locator('#progress')).toContainText('"value":1');
    const input = await page.evaluate(() => window.demo.input);
    const duplicate = await request.post(`/${backend === 'rails' ? 'agent' : 'core'}`, { data: input,
      headers: { 'Accept': 'text/event-stream', 'X-Demo-Actor': 'alice', 'X-Demo-Scenario': 'approval' } });
    expect(duplicate.status()).toBe(409);
    await page.getByRole('button', { name: 'Disconnect stream', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('disconnected');
    await page.screenshot({ path: testInfo.outputPath('disconnected.png'), fullPage: true });
    await expect.poll(async () => (await stats(page, request)).status).toBe('succeeded');
    expect((await stats(page, request)).effects).toBe(1);
    await page.getByRole('button', { name: 'Reconnect completed run' }).click();
    await expect(page.locator('#status')).toHaveText('reconnected: success');
    expect((await stats(page, request)).effects).toBe(1);
    expect((await stats(page, request)).turns).toBe(2);
  });

  test(`${backend}: a refused resume shows the HTTP status and offers recovery`, async ({ page, request }) => {
    await page.goto(`/?backend=${backend}`);
    await page.locator('#run').click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    await page.route(backend === 'rails' ? '**/agent' : '**/core', (route) =>
      route.fulfill({ status: 409, contentType: 'text/plain', body: 'refused' }), { times: 1 });
    await page.locator('#deny').click();
    await expect(page.locator('#status')).toContainText('HTTP 409', { timeout: 2000 });
    await expect(page.locator('#run')).toBeDisabled();
    await expect(page.locator('#approve')).toBeEnabled();
    await expect(page.locator('#approval')).toBeVisible();
    expect((await stats(page, request)).effects).toBe(0);
    await page.locator('#deny').click();
    await expect(page.locator('#status')).toHaveText('success');
    expect((await stats(page, request)).effects).toBe(0);
    await page.locator('#reset').click();
    await expect(page.locator('#run')).toBeEnabled();
  });

  test(`${backend}: an expired decision cannot approve but can be abandoned`, async ({ page, request }) => {
    await page.goto(`/?backend=${backend}`);
    await page.locator('#run').click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    const original = await page.evaluate(() => window.demo.input.runId);
    await page.clock.setFixedTime(new Date(Date.now() + 3600_000));
    await page.locator('#approve').click();
    await expect(page.locator('#status')).toContainText('expired', { timeout: 2000 });
    expect(await page.evaluate(() => window.demo.input.runId)).toBe(original);
    await expect(page.locator('#run')).toBeDisabled();
    await page.locator('#deny').click();
    await expect(page.locator('#status')).toHaveText('success');
    expect(await page.evaluate(() => window.demo.input.resume.map(({ status }) => status))).toEqual(['cancelled']);
    await expect(page.locator('#approval')).toBeHidden();
    await expect(page.locator('#run')).toBeEnabled();
    expect((await stats(page, request)).effects).toBe(0);
  });

  test(`${backend}: Deny sends the approval schema's own refusal and runs no tool`, async ({ page, request }) => {
    await page.goto(`/?backend=${backend}`);
    await page.locator('#run').click();
    await expect(page.locator('#status')).toHaveText('interrupt');
    const schema = await page.evaluate(() => window.demo.events.at(-1).outcome.interrupts[0].responseSchema);
    expect(schema).toMatchObject({ type: 'object', required: ['approved'] });
    await page.locator('#deny').click();
    await expect(page.locator('#status')).toHaveText('success');
    expect(await page.evaluate(() => window.demo.input.resume)).toMatchObject([
      { status: 'resolved', payload: { approved: false } }]);
    expect((await stats(page, request)).effects).toBe(0);
  });

  test(`${backend}: an empty stream releases controls on both run and reconnect`, async ({ page }) => {
    await page.goto(`/?backend=${backend}&scenario=text`);
    const ids = [];
    await page.route(backend === 'rails' ? '**/agent' : '**/core', (route) => {
      ids.push(route.request().postDataJSON().runId);
      return route.fulfill({ status: 200, contentType: 'text/event-stream', body: '' });
    });
    for (const action of ['run', 'reconnect']) {
      await page.locator('#' + action).click();
      await expect(page.locator('#status')).toContainText('incomplete', { timeout: 2000 });
      await expect(page.locator('#reconnect')).toBeEnabled();
      await expect(page.locator('#reset')).toBeEnabled();
    }
    expect(ids).toEqual([ids[0], ids[0]]);
  });

  test(`${backend}: timeout is a sanitized failure`, async ({ page }) => {
    await page.goto(`/?backend=${backend}&scenario=timeout`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('error: transport_timeout');
    await page.getByRole('button', { name: 'Reconnect completed run' }).click();
    await expect(page.locator('#status')).toHaveText('error: transport_timeout');
    expect(JSON.stringify(await page.evaluate(() => window.demo.events))).not.toContain('fixture-secret');
  });

  test(`${backend}: failure is sanitized`, async ({ page }) => {
    await page.goto(`/?backend=${backend}&scenario=failure`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toContainText('error:');
    const events = await page.evaluate(() => window.demo.events);
    expect(events.at(-1).type).toBe('RUN_ERROR');
    expect(JSON.stringify(events)).not.toContain('fixture-secret');
  });

  test(`${backend}: cancellation is a cancelled outcome`, async ({ page }) => {
    await page.goto(`/?backend=${backend}&scenario=cancelled`);
    await page.getByRole('button', { name: 'Run turn', exact: true }).click();
    await expect(page.locator('#status')).toHaveText('cancelled');
  });
}
