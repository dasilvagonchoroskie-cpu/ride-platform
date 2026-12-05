'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { buscarVersaoWhatsApp } = require('../src/whatsapp/baileys-channel');

const mudo = { error() {} };
const nova = async () => ({ version: [2, 3000, 2], isLatest: true });
const velha = async () => ({ version: [2, 3000, 1], isLatest: false, error: new Error('sem rede') });
const quebra = async () => { throw new Error('sem rede'); };

test('usa primeiro a versão informada pelo WhatsApp Web', async () => {
  const outra = async () => ({ version: [9, 9, 9], isLatest: true });
  assert.deepStrictEqual(await buscarVersaoWhatsApp({ fetchLatestWaWebVersion: nova, fetchLatestBaileysVersion: outra }, mudo), [2, 3000, 2]);
});

test('se a primeira fonte falhar, usa a segunda', async () => {
  for (const ruim of [velha, quebra, undefined]) {
    assert.deepStrictEqual(await buscarVersaoWhatsApp({ fetchLatestWaWebVersion: ruim, fetchLatestBaileysVersion: nova }, mudo), [2, 3000, 2]);
  }
});

test('não aceita a versão velha embutida nem resposta torta', async () => {
  const torta = async () => ({ version: 'x', isLatest: true });
  assert.strictEqual(await buscarVersaoWhatsApp({ fetchLatestWaWebVersion: velha, fetchLatestBaileysVersion: torta }, mudo), null);
  assert.strictEqual(await buscarVersaoWhatsApp({}, mudo), null);
});

test('fonte que não responde é abandonada no limite de tempo', async () => {
  const presa = ({ signal }) => new Promise((ok, erro) => {
    const t = setTimeout(ok, 5000);
    signal.addEventListener('abort', () => { clearTimeout(t); erro(new Error('tempo esgotado')); });
  });
  assert.deepStrictEqual(await buscarVersaoWhatsApp({ fetchLatestWaWebVersion: presa, fetchLatestBaileysVersion: nova }, mudo, 50), [2, 3000, 2]);
});
