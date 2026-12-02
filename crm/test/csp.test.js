'use strict';
// CSP do CRM (ZAP: "CSP: style-src unsafe-inline"): <style> e folhas de estilo só do próprio site.
const test = require('node:test');
const assert = require('node:assert/strict');
const { spawn } = require('child_process');
const fs = require('fs');
const os = require('os');
const net = require('net');

const portaLivre = () => new Promise((ok) => { const s = net.createServer().listen(0, () => { const p = s.address().port; s.close(() => ok(p)); }); });
const diretivas = (csp) => Object.fromEntries(csp.split(';').map((x) => x.trim()).filter(Boolean).map((x) => { const [nome, ...v] = x.split(/\s+/); return [nome, v]; }));

test('CSP: script-src e style-src sem unsafe-inline; style="" só pela diretiva de atributo', async (t) => {
  const dir = fs.mkdtempSync(os.tmpdir() + '/crm-csp-');
  const porta = await portaLivre();
  const proc = spawn(process.execPath, [__dirname + '/../server.js'], {
    env: { ...process.env, FM_DATA_DIR: dir, PORT: String(porta), HOST: '127.0.0.1', FM_INSTALL_KEY: 'FM-TEST-CHAV-E123', TRUST_PROXY: 'false' }, stdio: 'ignore'
  });
  t.after(() => { proc.kill(); fs.rmSync(dir, { recursive: true, force: true }); });
  let r = null;
  for (let i = 0; i < 50 && !r; i++) { try { r = await fetch('http://127.0.0.1:' + porta + '/'); } catch (e) { await new Promise((ok) => setTimeout(ok, 100)); } }
  assert.ok(r, 'servidor subiu');
  const d = diretivas(r.headers.get('content-security-policy'));
  assert.deepEqual(d['script-src'], ["'self'"]);
  assert.deepEqual(d['style-src'], ["'self'"]);
  assert.deepEqual(d['style-src-attr'], ["'unsafe-inline'"]);
  assert.ok(!('style-src-elem' in d), 'style-src-elem herda o style-src');
  assert.deepEqual(d['default-src'], ["'self'"]);
});

test('a interface não usa <style>, createElement("style") nem setAttribute("style") (a CSP bloquearia)', () => {
  const arquivos = [];
  const varrer = (p) => { for (const i of fs.readdirSync(p, { withFileTypes: true })) { const q = p + '/' + i.name; if (i.isDirectory()) varrer(q); else if (/\.(html|js)$/.test(i.name)) arquivos.push(q); } };
  varrer(__dirname + '/../public');
  assert.ok(arquivos.length > 5, 'achou os arquivos da interface');
  for (const f of arquivos) {
    const txt = fs.readFileSync(f, 'utf8');
    assert.ok(!/<style[\s>]/i.test(txt), f + ': tem <style>');
    assert.ok(!/createElement\(\s*['"]style['"]/.test(txt), f + ': createElement("style")');
    assert.ok(!/setAttribute\(\s*['"]style['"]/.test(txt), f + ': setAttribute("style")');
  }
});
