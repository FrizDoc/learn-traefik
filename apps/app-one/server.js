const http = require('node:http');
const os = require('node:os');

const APP_NAME = 'App One';
const APP_VERSION = process.env.APP_VERSION || 'v1';
const PORT = Number(process.env.PORT) || 8081;

const escapeHtml = (value) =>
  String(value).replace(/[&<>"']/g, (char) => `&#${char.charCodeAt(0)};`);

const renderPage = (req) => {
  const details = {
    'Version': APP_VERSION,
    'Container': os.hostname(),
    'Container port': PORT,
    'Host': req.headers.host,
    'X-Forwarded-Proto': req.headers['x-forwarded-proto'],
    'X-Forwarded-For': req.headers['x-forwarded-for'],
    'X-Forwarded-Server': req.headers['x-forwarded-server'],
  };

  const rows = Object.entries(details)
    .map(([name, value]) => `<tr><th>${name}</th><td>${escapeHtml(value ?? '-')}</td></tr>`)
    .join('');

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${APP_NAME}</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 40rem; margin: 4rem auto; padding: 0 1rem; color: #1f2937; }
    h1 { color: #2563eb; }
    table { width: 100%; border-collapse: collapse; }
    th, td { padding: .6rem; border-bottom: 1px solid #e5e7eb; text-align: left; overflow-wrap: anywhere; }
  </style>
</head>
<body>
  <h1>${APP_NAME}</h1>
  <p>Traefik routed this request here. This is what the container received:</p>
  <table>${rows}</table>
</body>
</html>`;
};

const server = http.createServer((req, res) => {
  if (req.url === '/health') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ status: 'ok' }));
    return;
  }

  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
  res.end(renderPage(req));
});

server.listen(PORT, () => console.log(`${APP_NAME} listening on port ${PORT}`));
