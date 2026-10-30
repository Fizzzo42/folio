// Workers static assets keep the Content-Type from the upload. A part sent as
// application/octet-stream stays that way, and browsers then download HTML.
// This module runs first and sets the type from the path.
const TYPES = {
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.wasm': 'application/wasm',
  '.json': 'application/json',
  '.webmanifest': 'application/manifest+json',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.css': 'text/css; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.csv': 'text/csv; charset=utf-8',
  '.xml': 'application/xml',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
};

function typeFor(pathname) {
  const path = pathname.toLowerCase();
  if (path === '/' || path.endsWith('.html')) {
    return 'text/html; charset=utf-8';
  }
  const dot = path.lastIndexOf('.');
  if (dot === -1) return null;
  return TYPES[path.slice(dot)] || null;
}

export default {
  async fetch(request, env) {
    const response = await env.ASSETS.fetch(request);
    const type = typeFor(new URL(request.url).pathname);
    if (!type) return response;
    const headers = new Headers(response.headers);
    headers.set('content-type', type);
    headers.set('cache-control', 'public, max-age=0, must-revalidate');
    return new Response(response.body, {
      status: response.status,
      statusText: response.statusText,
      headers,
    });
  },
};
