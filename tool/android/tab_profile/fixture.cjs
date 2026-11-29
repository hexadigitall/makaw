// Only serves two owned documents on loopback. Counts main document GETs, not
// WebView allocations. No request logging, filesystem access or persistence.
const http = require('node:http');
function fixture() {
  const counts = { original: 0, target: 0 };
  return http.createServer((req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET' && req.url === '/counts') {
      res.setHeader('Content-Type', 'application/json');
      return res.end(JSON.stringify(counts));
    }
    const page = req.url === '/original' ? 'original' : req.url === '/target' ? 'target' : null;
    if (req.method !== 'GET' || !page) { res.writeHead(404); return res.end(); }
    counts[page]++;
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.end('<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">' +
      '<title>Tab QA: ' + page + '</title><h1>Tab QA: ' + page + '</h1>' +
      '<button onclick="this.textContent=&quot;Marked in this document&quot;">Mark this document</button>');
  });
}
module.exports = { fixture };
if (require.main === module) fixture().listen(8787, '127.0.0.1', () => console.log('TB1 loopback fixture ready on port 8787'));
