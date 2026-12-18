'use strict';
// Мінімальна реалізація WebSocket (RFC 6455) без зовнішніх залежностей.
const crypto = require('crypto');

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const MAX_PAYLOAD = 1024 * 1024; // 1 МБ

/** Виконує handshake і повертає обʼєкт зʼєднання. */
function accept(req, socket, handlers) {
  const key = req.headers['sec-websocket-key'];
  if (!key) {
    socket.destroy();
    return null;
  }
  const acceptKey = crypto.createHash('sha1').update(key + GUID).digest('base64');
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n' +
      'Upgrade: websocket\r\n' +
      'Connection: Upgrade\r\n' +
      `Sec-WebSocket-Accept: ${acceptKey}\r\n\r\n`
  );

  const conn = {
    socket,
    buffer: Buffer.alloc(0),
    fragments: [],
    fragOpcode: 0,
    alive: true,
    closed: false,
    send(text) {
      if (conn.closed) return;
      writeFrame(socket, 0x1, Buffer.from(text, 'utf8'));
    },
    ping() {
      if (!conn.closed) writeFrame(socket, 0x9, Buffer.alloc(0));
    },
    close(code = 1000) {
      if (conn.closed) return;
      const payload = Buffer.alloc(2);
      payload.writeUInt16BE(code);
      writeFrame(socket, 0x8, payload);
      conn.closed = true;
      socket.end();
    },
  };

  socket.on('data', (chunk) => {
    conn.buffer = Buffer.concat([conn.buffer, chunk]);
    try {
      parse(conn, handlers);
    } catch (e) {
      conn.close(1002);
    }
  });
  socket.on('close', () => {
    if (!conn.closed) conn.closed = true;
    handlers.onClose(conn);
  });
  socket.on('error', () => socket.destroy());
  return conn;
}

function writeFrame(socket, opcode, payload) {
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.from([0x80 | opcode, len]);
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  socket.write(Buffer.concat([header, payload]));
}

function parse(conn, handlers) {
  for (;;) {
    const buf = conn.buffer;
    if (buf.length < 2) return;

    const fin = (buf[0] & 0x80) !== 0;
    const opcode = buf[0] & 0x0f;
    const masked = (buf[1] & 0x80) !== 0;
    let len = buf[1] & 0x7f;
    let offset = 2;

    if (len === 126) {
      if (buf.length < 4) return;
      len = buf.readUInt16BE(2);
      offset = 4;
    } else if (len === 127) {
      if (buf.length < 10) return;
      len = Number(buf.readBigUInt64BE(2));
      offset = 10;
    }
    if (len > MAX_PAYLOAD) {
      conn.close(1009);
      return;
    }

    const total = offset + (masked ? 4 : 0) + len;
    if (buf.length < total) return;

    let payload = buf.subarray(offset + (masked ? 4 : 0), total);
    if (masked) {
      const mask = buf.subarray(offset, offset + 4);
      const out = Buffer.alloc(len);
      for (let i = 0; i < len; i++) out[i] = payload[i] ^ mask[i % 4];
      payload = out;
    }
    conn.buffer = buf.subarray(total);

    switch (opcode) {
      case 0x0: // continuation
      case 0x1: // text
      case 0x2: // binary
        if (opcode !== 0x0) {
          conn.fragments = [];
          conn.fragOpcode = opcode;
        }
        conn.fragments.push(payload);
        if (fin) {
          const full = Buffer.concat(conn.fragments);
          conn.fragments = [];
          if (conn.fragOpcode === 0x1) handlers.onMessage(conn, full.toString('utf8'));
        }
        break;
      case 0x8: // close
        conn.close(1000);
        return;
      case 0x9: // ping -> pong
        writeFrame(conn.socket, 0xa, payload);
        break;
      case 0xa: // pong
        conn.alive = true;
        break;
      default:
        break;
    }
  }
}

module.exports = { accept };
