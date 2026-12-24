const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const PORT = 3000;
const HOST = 'localhost';
const ROOT = path.resolve(__dirname, '..');

// Execute the moon CLI with an argv array. spawnSync passes argv directly
// to CreateProcess (no cmd.exe), avoiding the ~8 KB shell command-line
// limit that silently breaks long base64 arguments.
function moonRun(args) {
  const r = spawnSync('moon', ['run', 'cmd/main', '--', ...args], {
    encoding: 'utf8',
    timeout: 60000,
    maxBuffer: 64 * 1024 * 1024,
    cwd: ROOT,
  });
  if (r.error || r.status !== 0) return null;
  return (r.stdout || '').trim();
}

// Parse the payload line from CLI output (skip '#' comment lines).
function parseLastDataLine(output) {
  if (!output) return null;
  const lines = output
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('#'));
  return lines.length ? lines[lines.length - 1] : null;
}

function readBody(req, cb) {
  let body = '';
  req.on('data', (c) => { body += c.toString(); });
  req.on('end', () => cb(body));
}

function json(res, code, obj) {
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(obj));
}

const server = http.createServer((req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');

  if (req.method === 'OPTIONS') {
    res.writeHead(200);
    res.end();
    return;
  }

  // Static pages
  if (req.url === '/' || req.url === '/index.html') {
    try {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(fs.readFileSync(path.join(__dirname, 'index.html'), 'utf8'));
    } catch (e) {
      res.writeHead(500, { 'Content-Type': 'text/plain' });
      res.end('index.html not found');
    }
    return;
  }
  // MoonBit js artifact for the in-browser engine (built with
  // `moon build --target js`); 404 tells the page to fall back.
  if (req.url === '/wasmapi.js') {
    try {
      res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8' });
      res.end(fs.readFileSync(
        path.join(ROOT, '_build/js/release/build/src/wasmapi/wasmapi.js'), 'utf8'));
    } catch (e) {
      res.writeHead(404, { 'Content-Type': 'text/plain' });
      res.end('// artifact not built; run: moon build --target js');
    }
    return;
  }
  if (req.url === '/camera' || req.url === '/camera.html') {
    try {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(fs.readFileSync(path.join(__dirname, 'camera.html'), 'utf8'));
    } catch (e) {
      res.writeHead(500, { 'Content-Type': 'text/plain' });
      res.end('camera.html not found');
    }
    return;
  }

  if (req.method === 'POST' && req.url === '/api/encode-static') {
    readBody(req, (body) => {
      try {
        const { text, ecl } = JSON.parse(body);
        const out = moonRun(['--text', text, '--encode-static', '--ecl', ecl || 'M', '--format', 'hex']);
        json(res, 200, { success: !!out, hex: parseLastDataLine(out), output: out });
      } catch (e) { json(res, 400, { error: e.message }); }
    });
    return;
  }

  if (req.method === 'POST' && req.url === '/api/decode-static') {
    readBody(req, (body) => {
      try {
        const { hex } = JSON.parse(body);
        const out = moonRun(['--decode-static', '--hex', hex]);
        json(res, 200, { success: !!out, output: out });
      } catch (e) { json(res, 400, { error: e.message }); }
    });
    return;
  }

  if (req.method === 'POST' && req.url === '/api/encode-dynamic') {
    readBody(req, (body) => {
      try {
        const { text, frame_size, ecl } = JSON.parse(body);
        const out = moonRun([
          '--text', text, '--encode-dynamic',
          '--frame-size', String(frame_size || 50),
          '--ecl', ecl || 'M', '--format', 'hex',
        ]);
        json(res, 200, { success: !!out, hex: parseLastDataLine(out), output: out });
      } catch (e) { json(res, 400, { error: e.message }); }
    });
    return;
  }

  if (req.method === 'POST' && req.url === '/api/decode-dynamic') {
    readBody(req, (body) => {
      try {
        const { hex } = JSON.parse(body);
        const out = moonRun(['--decode-dynamic', '--hex', hex]);
        json(res, 200, { success: !!out, output: out });
      } catch (e) { json(res, 400, { error: e.message }); }
    });
    return;
  }

  // Self-implemented image decode: write the uploaded base64 image to a
  // temp file and call the CLI file input (no CLI argument length limit),
  // then remove the temp file.
  if (req.method === 'POST' && req.url === '/api/decode-image') {
    readBody(req, (body) => {
      let tmp = null;
      try {
        const { image } = JSON.parse(body);
        const b64 = String(image || '').replace(/^data:image\/\w+;base64,/, '');
        if (!b64) return json(res, 400, { error: 'missing image' });
        const buf = Buffer.from(b64, 'base64');
        if (!buf.length) return json(res, 400, { error: 'invalid image data' });
        tmp = path.join(
          os.tmpdir(),
          'qrflux_' + process.pid + '_' + Date.now() + '_' +
            Math.random().toString(36).slice(2) + '.png',
        );
        fs.writeFileSync(tmp, buf);
        const out = moonRun(['--decode-image-file', tmp]);
        const failed = !out || /^Error/.test(out.trim());
        json(res, 200, {
          success: !failed,
          decoded: failed ? '' : parseLastDataLine(out),
          output: out,
        });
      } catch (e) {
        json(res, 400, { error: e.message });
      } finally {
        if (tmp) {
          try { fs.unlinkSync(tmp); } catch (e) {}
        }
      }
    });
    return;
  }

  res.writeHead(404, { 'Content-Type': 'text/plain' });
  res.end('Not Found');
});

server.listen(PORT, HOST, () => {
  console.log(`QRFlux server running at http://${HOST}:${PORT}/`);
  console.log(`  主页: http://${HOST}:${PORT}/`);
  console.log(`  摄像头: http://${HOST}:${PORT}/camera`);
  console.log('API: /api/encode-static, /api/decode-static, /api/encode-dynamic, /api/decode-dynamic, /api/decode-image');
});
