'use strict';
// Запуск: node --test   (потрібен Node 22+, вбудований WebSocket-клієнт)
const test = require('node:test');
const assert = require('node:assert');
const { server, messages } = require('./server');

let port;
test.before(async () => {
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  port = server.address().port;
});
test.after(() => server.close());

class Client {
  constructor(userId, username) {
    this.userId = userId;
    this.username = username;
    this.events = [];
    this.waiters = [];
  }

  async connect() {
    this.ws = new WebSocket(`ws://127.0.0.1:${port}`);
    this.ws.onmessage = (e) => {
      const data = JSON.parse(e.data);
      this.events.push(data);
      this.waiters = this.waiters.filter((w) => !w(data));
    };
    await new Promise((resolve, reject) => {
      this.ws.onopen = resolve;
      this.ws.onerror = reject;
    });
    this.send({ type: 'hello', userId: this.userId, username: this.username });
    return this.waitFor((e) => e.type === 'welcome');
  }

  send(obj) {
    this.ws.send(JSON.stringify(obj));
  }

  /** Чекає подію, що відповідає умові (перевіряє й уже отримані). */
  waitFor(predicate, ms = 2000) {
    const existing = this.events.find(predicate);
    if (existing) return Promise.resolve(existing);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('timeout')), ms);
      this.waiters.push((data) => {
        if (!predicate(data)) return false;
        clearTimeout(timer);
        resolve(data);
        return true;
      });
    });
  }

  clear() {
    this.events = [];
  }

  close() {
    this.ws.close();
  }
}

test('чат: повідомлення, typing, read, delete, dedupe', async () => {
  const alice = new Client('u-alice', 'alice');
  const bob = new Client('u-bob', 'bob');
  const welcome = await alice.connect();
  assert.ok(welcome.rooms.some((r) => r.id === 'general'));
  await bob.connect();

  // Alice отримує presence Боба
  const presence = await alice.waitFor((e) => e.type === 'presence' && e.userId === 'u-bob' && e.online);
  assert.strictEqual(presence.username, 'bob');

  // Повідомлення доходить обом (відправник отримує підтвердження)
  alice.send({ type: 'message', roomId: 'general', id: 'm1', text: 'Привіт @bob' });
  const received = await bob.waitFor((e) => e.type === 'message' && e.message.id === 'm1');
  assert.strictEqual(received.message.text, 'Привіт @bob');
  assert.strictEqual(received.message.senderName, 'alice');
  await alice.waitFor((e) => e.type === 'message' && e.message.id === 'm1');

  // Дедублікація за id
  alice.send({ type: 'message', roomId: 'general', id: 'm1', text: 'дубль' });
  await new Promise((r) => setTimeout(r, 100));
  assert.strictEqual(messages.get('general').filter((m) => m.id === 'm1').length, 1);

  // Typing бачить лише інший учасник
  alice.clear();
  bob.clear();
  alice.send({ type: 'typing', roomId: 'general', isTyping: true });
  const typing = await bob.waitFor((e) => e.type === 'typing');
  assert.strictEqual(typing.username, 'alice');
  assert.strictEqual(typing.isTyping, true);
  assert.ok(!alice.events.some((e) => e.type === 'typing'));

  // Read receipt
  bob.send({ type: 'read', roomId: 'general', messageIds: ['m1'] });
  const read = await alice.waitFor((e) => e.type === 'read');
  assert.deepStrictEqual(read.messageIds, ['m1']);
  assert.strictEqual(read.userId, 'u-bob');
  assert.deepStrictEqual(messages.get('general').find((m) => m.id === 'm1').readBy, ['u-bob']);

  // Reply
  bob.send({ type: 'message', roomId: 'general', id: 'm2', text: 'Відповідаю', replyToId: 'm1' });
  const reply = await alice.waitFor((e) => e.type === 'message' && e.message.id === 'm2');
  assert.strictEqual(reply.message.replyToId, 'm1');
  assert.strictEqual(reply.message.replyName, 'alice');

  // Видаляти чужі повідомлення не можна
  bob.send({ type: 'delete', roomId: 'general', messageId: 'm1' });
  await bob.waitFor((e) => e.type === 'error');

  // Видалення власного
  alice.send({ type: 'delete', roomId: 'general', messageId: 'm1' });
  const deleted = await bob.waitFor((e) => e.type === 'deleted');
  assert.strictEqual(deleted.messageId, 'm1');
  assert.strictEqual(messages.get('general').find((m) => m.id === 'm1').text, '');

  // Offline presence
  bob.close();
  const offline = await alice.waitFor((e) => e.type === 'presence' && e.userId === 'u-bob' && !e.online);
  assert.strictEqual(offline.online, false);
  alice.close();
});

test('кімнати: публічна, приватна, invite, leave', async () => {
  const carol = new Client('u-carol', 'carol');
  const dave = new Client('u-dave', 'dave');
  await carol.connect();
  await dave.connect();

  carol.send({ type: 'create_room', name: 'secret', isPrivate: true });
  const created = await carol.waitFor((e) => e.type === 'room' && e.room.name === 'secret');
  const roomId = created.room.id;
  assert.strictEqual(created.room.isPrivate, true);

  // Dave не бачить приватну кімнату і не може приєднатись
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(!dave.events.some((e) => e.type === 'room' && e.room.id === roomId));
  dave.send({ type: 'join', roomId });
  await dave.waitFor((e) => e.type === 'error');

  // Запрошення
  carol.send({ type: 'invite', roomId, username: 'DAVE' });
  await dave.waitFor((e) => e.type === 'room' && e.room.id === roomId);
  dave.send({ type: 'message', roomId, id: 'p1', text: 'я тут' });
  await carol.waitFor((e) => e.type === 'message' && e.message.id === 'p1');

  // Публічна кімната: join / leave
  carol.send({ type: 'create_room', name: 'public-room', isPrivate: false });
  const pub = await dave.waitFor((e) => e.type === 'room' && e.room.name === 'public-room');
  dave.send({ type: 'join', roomId: pub.room.id });
  await dave.waitFor((e) => e.type === 'history' && e.roomId === pub.room.id);
  dave.send({ type: 'leave', roomId: pub.room.id });
  await dave.waitFor((e) => e.type === 'left' && e.roomId === pub.room.id);

  // Після leave писати не можна
  dave.clear();
  dave.send({ type: 'message', roomId: pub.room.id, id: 'x1', text: 'не повинно пройти' });
  await dave.waitFor((e) => e.type === 'error');

  carol.close();
  dave.close();
});

test('HTTP upload зображення', async () => {
  const bytes = new Uint8Array([137, 80, 78, 71, 1, 2, 3, 4]);
  const res = await fetch(`http://127.0.0.1:${port}/upload`, {
    method: 'POST',
    headers: { 'X-Filename': 'photo.png', 'Content-Type': 'application/octet-stream' },
    body: bytes,
  });
  assert.strictEqual(res.status, 201);
  const { url } = await res.json();
  assert.match(url, /^\/uploads\/[\w-]+\.png$/);

  const file = await fetch(`http://127.0.0.1:${port}${url}`);
  assert.strictEqual(file.status, 200);
  assert.strictEqual(file.headers.get('content-type'), 'image/png');
  assert.deepStrictEqual(new Uint8Array(await file.arrayBuffer()), bytes);

  const bad = await fetch(`http://127.0.0.1:${port}/upload`, {
    method: 'POST',
    headers: { 'X-Filename': 'virus.exe' },
    body: bytes,
  });
  assert.strictEqual(bad.status, 400);
});
