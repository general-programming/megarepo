import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import test from 'node:test';
import worker from './index.js';

const env = {
    NETBOX_DOMAIN: 'netbox.example',
    DISCORD_WEBHOOK: 'https://discord.invalid/webhook',
    HOOK_SECRET: 'fixture',
};
const id = '9259c24b-060a-4bd4-9cca-63b78a873926';

async function postEvent(t, context) {
    const body = JSON.stringify({
        event: 'updated',
        object_type: 'dcim.device',
        timestamp: '2026-12-21T12:00:00Z',
        data: { name: 'router' },
        ...context,
    });
    const signature = createHmac('sha512', env.HOOK_SECRET).update(body).digest('hex');
    const request = new Request('https://worker.example/', {
        method: 'POST',
        headers: { 'X-Hook-Signature': signature },
        body,
    });
    const discord = t.mock.method(globalThis, 'fetch', async () => new Response(null, { status: 204 }));
    const response = await worker.fetch(request, env);
    assert.equal(response.status, 200);
    assert.equal(discord.mock.callCount(), 1);
    const [url, options] = discord.mock.calls[0].arguments;
    assert.equal(url, env.DISCORD_WEBHOOK);
    assert.equal(options.method, 'POST');
    return JSON.parse(options.body).embeds[0];
}

for (const [version, context] of [
    ['4.5', { username: 'operator', request_id: id }],
    ['4.7', { request: { user: 'operator', id } }],
]) {
    test(`NetBox ${version} includes the user and links to the request`, async (t) => {
        const embed = await postEvent(t, context);
        assert.equal(embed.fields.find((field) => field.name === 'User').value, 'operator');
        assert.equal(embed.url, `https://netbox.example/core/changelog/?request_id=${id}`);
        assert.equal(embed.footer.text, id);
    });
}

test('events without a request omit the link and footer', async (t) => {
    const embed = await postEvent(t, {});
    assert.equal(embed.fields.find((field) => field.name === 'User').value, 'Unknown');
    assert.equal(embed.url, undefined);
    assert.equal(embed.footer, undefined);
});
