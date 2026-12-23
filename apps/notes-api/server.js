const http = require('node:http');
const { Pool } = require('pg');

const PORT = Number(process.env.PORT) || 8084;
const MAX_BODY_BYTES = 10_000;
const MAX_NOTE_LENGTH = 500;

const pool = new Pool();

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const sendJson = (res, status, body) => {
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
};

const readJson = async (req) => {
  if (!req.headers['content-type']?.startsWith('application/json')) {
    throw new HttpError(415, 'Content-Type must be application/json');
  }
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) throw new HttpError(413, 'Request is too large');
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString());
  } catch {
    throw new HttpError(400, 'Request body must be valid JSON');
  }
};

const listNotes = async (user) => {
  const { rows } = await pool.query(
    'SELECT id, text, created_at FROM notes WHERE owner = $1 ORDER BY id DESC LIMIT 50',
    [user],
  );
  return rows;
};

const createNote = async (user, body) => {
  const text = typeof body?.text === 'string' ? body.text.trim() : '';
  if (!text || text.length > MAX_NOTE_LENGTH) {
    throw new HttpError(400, `Text must be 1 to ${MAX_NOTE_LENGTH} characters`);
  }
  const { rows } = await pool.query(
    'INSERT INTO notes (owner, text) VALUES ($1, $2) RETURNING id, text, created_at',
    [user, text],
  );
  return rows[0];
};

const handle = async (req, res) => {
  const route = `${req.method} ${req.url.split('?')[0]}`;
  const user = req.headers['x-auth-request-email'];

  if (route === 'GET /health') {
    await pool.query('SELECT 1');
    return sendJson(res, 200, { status: 'ok' });
  }
  if (!user) throw new HttpError(401, 'Not logged in');
  if (route === 'GET /notes') return sendJson(res, 200, { user, notes: await listNotes(user) });
  if (route === 'POST /notes') return sendJson(res, 201, await createNote(user, await readJson(req)));
  throw new HttpError(404, 'Not found');
};

const server = http.createServer((req, res) => {
  handle(req, res).catch((error) => {
    if (!(error instanceof HttpError)) console.error(error);
    sendJson(res, error.status || 500, { error: error.status ? error.message : 'Internal server error' });
  });
});

const start = async () => {
  pool.on('error', (error) => console.error(error));
  await pool.query(`
    CREATE TABLE IF NOT EXISTS notes (
      id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
      owner TEXT NOT NULL,
      text TEXT NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    )
  `);
  server.listen(PORT, () => console.log(`Notes API listening on port ${PORT}`));
};

start().catch((error) => {
  console.error(error);
  process.exit(1);
});
