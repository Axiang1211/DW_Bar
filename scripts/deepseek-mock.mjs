import http from 'node:http';
http.createServer((q, r) => {
  const good = q.headers.authorization === 'Bearer sk-test0123456789abcdef';
  console.log(q.method, q.url, good ? 200 : 401);
  r.writeHead(good ? 200 : 401, { 'content-type': 'application/json' });
  r.end(JSON.stringify(good ? { is_available: true, balance_infos: [{ currency: 'CNY', total_balance: '110.00', granted_balance: '10.00', topped_up_balance: '100.00' }, { currency: 'USD', total_balance: '0.00', granted_balance: '0.00', topped_up_balance: '0.00' }] } : { error: { message: 'Authentication Fails' } }));
}).listen(8798, '127.0.0.1');
