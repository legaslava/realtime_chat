'use strict';
// Чат-сервер: WebSocket (кімнати, presence, typing, read receipts) + HTTP upload зображень.
// Запуск: node server.js   (змінна PORT — порт, за замовчуванням 8080)
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const ws = require('./ws');

const PORT = Number(process.env.PORT) || 8080;
const UPLOAD_DIR = path.join(__dirname, 'uploads');
const MAX_UPLOAD = 5 * 1024 * 1024; // 5 МБ
const HISTORY_LIMIT = 200;
const ALLOWED_EXT = new Set(['.png', '.jpg', '.jpeg', '.gif', '.webp']);
const MIME = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
};

fs.mkdirSync(UPLOAD_DIR, { recursive: true });

// ---------- Стан ----------
const rooms = new Map(); // roomId -> { id, name, isPrivate, ownerId, members:Set, createdAt }
const messages = new Map(); // roomId -> [message]
const users = new Map(); // userId -> { userId, username, conns:Set, lastSeen }

function createRoom({ id, name, isPrivate, ownerId }) {
  const room = {
    id: id || crypto.randomUUID(),
    name,
    isPrivate: !!isPrivate,
    ownerId: ownerId || null,
    members: new Set(),
    createdAt: Date.now(),
  };
  rooms.set(room.id, room);
  messages.set(room.id, []);
  return room;
}

createRoom({ id: 'general', name: 'general', isPrivate: false });
createRoom({ id: 'random', name: 'random', isPrivate: false });

// ---------- Допоміжні функції ----------
function roomJson(room) {
  return {
    id: room.id,
    name: room.name,
    isPrivate: room.isPrivate,
    ownerId: room.ownerId,
    members: [...room.members],
    createdAt: room.createdAt,
  };
}

function canSee(room, userId) {
  return !room.isPrivate || room.members.has(userId);
}

function userJson(user) {
  return { userId: user.userId, username: user.username, online: user.conns.size > 0, lastSeen: user.lastSeen };
}

function sendTo(user, payload) {
  const text = JSON.stringify(payload);
  for (const conn of user.conns) conn.send(text);
}

function broadcastAll(payload) {
  for (const user of users.values()) sendTo(user, payload);
}

function broadcastRoom(room, payload, exceptUserId) {
  for (const userId of room.members) {
    if (userId === exceptUserId) continue;
    const user = users.get(userId);
    if (user) sendTo(user, payload);
  }
}

/** Оновлення кімнати отримують ті, хто її бачить (публічні — усі). */
function broadcastRoomInfo(room) {
  const payload = { type: 'room', room: roomJson(room) };
  for (const user of users.values()) {
    if (canSee(room, user.userId)) sendTo(user, payload);
  }
}

function sendHistory(user, room) {
  const list = messages.get(room.id) || [];
  sendTo(user, { type: 'history', roomId: room.id, messages: list.slice(-HISTORY_LIMIT) });
}

function cleanText(value, max) {
  return String(value == null ? '' : value).trim().slice(0, max);
}

// ---------- Обробники подій ----------
const handlers = {
  hello(conn, data) {
    const userId = cleanText(data.userId, 64);
    const username = cleanText(data.username, 30);
    if (!userId || !username) {
      conn.send(JSON.stringify({ type: 'error', message: 'Потрібні userId і username' }));
      return;
    }

    let user = users.get(userId);
    const isNew = !user;
    if (!user) {
      user = { userId, username, conns: new Set(), lastSeen: Date.now() };
      users.set(userId, user);
    }
    user.username = username;
    user.conns.add(conn);
    conn.userId = userId;

    // Новий користувач автоматично потрапляє в #general
    if (isNew) rooms.get('general').members.add(userId);

    const visible = [...rooms.values()].filter((r) => canSee(r, userId)).map(roomJson);
    conn.send(
      JSON.stringify({
        type: 'welcome',
        userId,
        rooms: visible,
        users: [...users.values()].map(userJson),
      })
    );
    for (const room of rooms.values()) {
      if (room.members.has(userId)) sendHistory(user, room);
    }
    broadcastAll({ type: 'presence', ...userJson(user) });
    if (isNew) broadcastRoomInfo(rooms.get('general'));
  },

  create_room(user, data) {
    const name = cleanText(data.name, 40);
    if (name.length < 2) return error(user, 'Назва кімнати мінімум 2 символи');
    const room = createRoom({ name, isPrivate: data.isPrivate, ownerId: user.userId });
    room.members.add(user.userId);
    broadcastRoomInfo(room);
    sendHistory(user, room);
  },

  join(user, data) {
    const room = rooms.get(data.roomId);
    if (!room) return error(user, 'Кімнату не знайдено');
    if (!canSee(room, user.userId)) return error(user, 'Це приватна кімната');
    room.members.add(user.userId);
    broadcastRoomInfo(room);
    sendHistory(user, room);
  },

  leave(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId)) return;
    room.members.delete(user.userId);
    sendTo(user, { type: 'left', roomId: room.id });
    if (room.isPrivate) {
      // Для приватної кімнати оновлення бачать лише її учасники
      broadcastRoom(room, { type: 'room', room: roomJson(room) });
    } else {
      broadcastRoomInfo(room);
    }
  },

  invite(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId)) return error(user, 'Ви не в цій кімнаті');
    const wanted = cleanText(data.username, 30).toLowerCase();
    const target = [...users.values()].find((u) => u.username.toLowerCase() === wanted);
    if (!target) return error(user, `Користувача «${data.username}» не знайдено`);
    room.members.add(target.userId);
    broadcastRoomInfo(room);
    sendHistory(target, room);
  },

  message(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId)) return error(user, 'Ви не в цій кімнаті');

    const id = cleanText(data.id, 64) || crypto.randomUUID();
    const list = messages.get(room.id);
    let msg = list.find((m) => m.id === id);

    if (!msg) {
      const kind = data.kind === 'image' ? 'image' : 'text';
      const text = cleanText(data.text, 2000);
      const imageUrl = kind === 'image' ? cleanText(data.imageUrl, 300) : null;
      if (kind === 'text' && !text) return;
      if (kind === 'image' && !imageUrl) return;

      let replyText = null;
      let replyName = null;
      const replyToId = data.replyToId ? cleanText(data.replyToId, 64) : null;
      if (replyToId) {
        const original = list.find((m) => m.id === replyToId);
        if (original) {
          replyText = original.deleted ? 'Повідомлення видалено' : original.kind === 'image' ? '📷 Зображення' : original.text.slice(0, 80);
          replyName = original.senderName;
        }
      }

      msg = {
        id,
        roomId: room.id,
        senderId: user.userId,
        senderName: user.username,
        text,
        kind,
        imageUrl,
        replyToId,
        replyText,
        replyName,
        createdAt: Date.now(),
        readBy: [],
        deleted: false,
      };
      list.push(msg);
      if (list.length > 500) list.shift();
    }
    // Відправник теж отримує повідомлення — це підтвердження доставки
    broadcastRoom(room, { type: 'message', message: msg });
  },

  typing(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId)) return;
    broadcastRoom(
      room,
      { type: 'typing', roomId: room.id, userId: user.userId, username: user.username, isTyping: !!data.isTyping },
      user.userId
    );
  },

  read(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId) || !Array.isArray(data.messageIds)) return;
    const ids = new Set(data.messageIds);
    const changed = [];
    for (const msg of messages.get(room.id)) {
      if (ids.has(msg.id) && msg.senderId !== user.userId && !msg.readBy.includes(user.userId)) {
        msg.readBy.push(user.userId);
        changed.push(msg.id);
      }
    }
    if (changed.length) {
      broadcastRoom(room, {
        type: 'read',
        roomId: room.id,
        userId: user.userId,
        username: user.username,
        messageIds: changed,
      });
    }
  },

  delete(user, data) {
    const room = rooms.get(data.roomId);
    if (!room || !room.members.has(user.userId)) return;
    const msg = messages.get(room.id).find((m) => m.id === data.messageId);
    if (!msg || msg.senderId !== user.userId) return error(user, 'Видаляти можна лише свої повідомлення');
    msg.deleted = true;
    msg.text = '';
    msg.imageUrl = null;
    broadcastRoom(room, { type: 'deleted', roomId: room.id, messageId: msg.id });
  },

  sync(user, data) {
    const room = rooms.get(data.roomId);
    if (room && room.members.has(user.userId)) sendHistory(user, room);
  },
};

function error(user, message) {
  sendTo(user, { type: 'error', message });
}

function onMessage(conn, text) {
  let data;
  try {
    data = JSON.parse(text);
  } catch (_) {
    return;
  }
  if (!data || typeof data.type !== 'string') return;

  if (data.type === 'ping') {
    conn.send(JSON.stringify({ type: 'pong' }));
    return;
  }
  if (data.type === 'hello') {
    handlers.hello(conn, data);
    return;
  }
  const user = conn.userId ? users.get(conn.userId) : null;
  if (!user) {
    conn.send(JSON.stringify({ type: 'error', message: 'Спочатку надішліть hello' }));
    return;
  }
  const handler = handlers[data.type];
  if (handler && data.type !== 'hello') handler(user, data);
}

function onClose(conn) {
  const user = conn.userId ? users.get(conn.userId) : null;
  if (!user) return;
  user.conns.delete(conn);
  if (user.conns.size === 0) {
    user.lastSeen = Date.now();
    broadcastAll({ type: 'presence', ...userJson(user) });
  }
}

// ---------- HTTP ----------
function cors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Filename');
}

function json(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(body));
}

const server = http.createServer((req, res) => {
  cors(res);
  const url = new URL(req.url, 'http://localhost');

  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  if (req.method === 'POST' && url.pathname === '/upload') {
    const ext = path.extname(String(req.headers['x-filename'] || '')).toLowerCase();
    if (!ALLOWED_EXT.has(ext)) return json(res, 400, { error: 'Дозволені лише png, jpg, gif, webp' });

    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_UPLOAD) {
        json(res, 413, { error: 'Файл більший за 5 МБ' });
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (res.writableEnded) return;
      if (size === 0) return json(res, 400, { error: 'Порожній файл' });
      const name = `${crypto.randomUUID()}${ext}`;
      fs.writeFile(path.join(UPLOAD_DIR, name), Buffer.concat(chunks), (err) => {
        if (err) return json(res, 500, { error: 'Не вдалося зберегти файл' });
        json(res, 201, { url: `/uploads/${name}` });
      });
    });
    return;
  }

  if (req.method === 'GET' && url.pathname.startsWith('/uploads/')) {
    const name = path.basename(url.pathname);
    const type = MIME[path.extname(name).toLowerCase()];
    const file = path.join(UPLOAD_DIR, name);
    if (!type || !fs.existsSync(file)) return json(res, 404, { error: 'Не знайдено' });
    res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'public, max-age=86400' });
    fs.createReadStream(file).pipe(res);
    return;
  }

  if (req.method === 'GET' && url.pathname === '/') {
    return json(res, 200, { status: 'ok', rooms: rooms.size, users: users.size });
  }

  json(res, 404, { error: 'Не знайдено' });
});

server.on('upgrade', (req, socket) => {
  ws.accept(req, socket, { onMessage, onClose });
});

// Heartbeat: розірвати зʼєднання, що не відповідає
const allConns = () => [...users.values()].flatMap((u) => [...u.conns]);
setInterval(() => {
  for (const conn of allConns()) {
    if (!conn.alive) {
      conn.socket.destroy();
      continue;
    }
    conn.alive = false;
    conn.ping();
  }
}, 30000).unref();

if (require.main === module) {
  server.listen(PORT, '0.0.0.0', () => {
    console.log(`Chat server: ws://localhost:${PORT}  (HTTP upload: http://localhost:${PORT}/upload)`);
    for (const list of Object.values(os.networkInterfaces())) {
      for (const net of list || []) {
        if (net.family === 'IPv4' && !net.internal) {
          console.log(`  у локальній мережі: ws://${net.address}:${PORT}`);
        }
      }
    }
  });
}

module.exports = { server, rooms, messages, users };
