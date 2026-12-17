// Mock Xtream server for the simulator test (behaves like the real one: picky user-agents, 1 connection).
const http = require('http'), fs = require('fs'), path = require('path');
const M = (f) => path.join(__dirname, 'media', f);
const now = Math.floor(Date.now() / 1000);
const R = {
  '': { user_info: { auth: 1, status: 'Active', username: 'demo', exp_date: String(now + 86400 * 200), active_cons: '0', max_connections: '1', allowed_output_formats: ['m3u8', 'ts', 'rtmp'] }, server_info: {} },
  get_live_categories: [{ category_id: '1', category_name: 'India | Gujarati' }, { category_id: '2', category_name: 'Sports' }, { category_id: '3', category_name: 'Gujarati Movies 24x7' }, { category_id: '4', category_name: 'For Adults 18+' }, { category_id: '9', category_name: 'Empty Gujarati' }],
  get_live_streams: Array.from({ length: 300 }, (_, i) => ({ num: i + 1, name: i == 1 ? 'IN: STAR SPORTS 1 HINDI (4K). CRICKET LIVE' : (i % 3 == 0 ? 'Star Gujarati ' : i % 3 == 1 ? 'Sony Sports ' : 'Aaj Tak ') + (i + 1), stream_id: 1000 + i, stream_icon: i < 3 ? 'http://iptv-mock.test:8899/logo.png' : '', category_id: String(i % 3 == 1 ? 2 : i >= 297 ? 4 : i >= 290 ? 3 : 1) })),
  get_vod_categories: [{ category_id: '10', category_name: 'Bollywood' }, { category_id: '11', category_name: 'Hollywood' }],
  get_vod_streams: Array.from({ length: 60 }, (_, i) => ({ name: 'Movie Title ' + (i + 1), stream_id: 5000 + i, stream_icon: '', rating: '7.' + (i % 9), category_id: i % 2 ? '10' : '11', container_extension: 'mkv', added: String(now - i * 1000) })).concat([
    // 1.11: same movie in several qualities (merged into one poster), years, CAM, an mp4 for AirPlay
    ['Scene (2026) (Hindi) 4K', '7.4', 'mkv'], ['Scene (2026) (Hindi) FHD', '7.4', 'mkv'], ['Scene (2026) (Hindi) HDCAM', '7.4', 'mkv'],
    ['Bidaai (2026) (Hindi) HDCAM', '6.1', 'mkv'], ['Anakh (2025) (Hindi) FHD', '8.1', 'mkv'], ['Old Film (2001) (Hindi) MP4', '6.0', 'mp4'],
  ].map(([name, rating, ext], j) => ({ name, stream_id: 5060 + j, stream_icon: '', rating, category_id: '10', container_extension: ext, added: String(now + 100 - j) }))),
  get_series_categories: [{ category_id: '20', category_name: 'Drama' }],
  get_series: Array.from({ length: 20 }, (_, i) => ({ name: 'Series ' + (i + 1), series_id: 700 + i, cover: '', rating: 8, category_id: '20', last_modified: String(now - i) })),
  get_vod_info: { info: { name: 'Movie Title', plot: 'A test movie plot.', genre: 'Drama', rating: '7.5', duration: '00:03:00', cast: 'Actor One, Actor Two', director: 'Some Director' } },
  get_series_info: { info: { name: 'Series 1', plot: 'Series plot', cover: '' }, episodes: { '1': [{ id: '9001', episode_num: 1, title: 'Pilot', container_extension: 'ts', info: { duration_secs: 30 } }, { id: '9002', episode_num: 2, title: 'Two', container_extension: 'ts', info: {} }], '2': [{ id: '9003', episode_num: 1, title: 'S2', container_extension: 'ts', info: {} }] } },
};
let active = 0, lastClose = 0, lastSid = '';
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

http.createServer((q, s) => {
  const ua = q.headers['user-agent'] || '';
  const u = new URL(q.url, 'http://x');
  if (u.pathname === '/logo.png') { s.writeHead(200, { 'Content-Type': 'image/png' }); return s.end(fs.readFileSync(path.join(__dirname, 'logo.png'))); }
  // online subtitles (SubDL-like) and TMDB-like answers for the 1.8 tests
  if (u.pathname === '/subdl/api/v1/subtitles') {
    log('subdl search', u.searchParams.get('film_name'), u.searchParams.get('languages'));
    s.setHeader('content-type', 'application/json');
    if (u.searchParams.get('api_key') !== 'testkey') return s.end(JSON.stringify({ status: false, error: 'Invalid API key' }));
    return s.end(JSON.stringify({ status: true, subtitles: [{ release_name: 'Movie.Title.1.2024.1080p.WEB', lang: 'english', url: '/subtitle/1-1.zip', hi: false }, { release_name: 'Movie.Title.1.720p', lang: 'english', url: '/subtitle/1-2.zip' }] }));
  }
  if (u.pathname.startsWith('/subdl-dl/subtitle/')) { log('subdl download', u.pathname); s.writeHead(200, { 'Content-Type': 'application/zip' }); return s.end(fs.readFileSync(M('sub.zip'))); }
  if (u.pathname.startsWith('/tmdb/3/')) {
    const p = u.pathname.slice('/tmdb/3/'.length);
    log('tmdb', p, u.searchParams.get('query') || '');
    s.setHeader('content-type', 'application/json');
    if (u.searchParams.get('api_key') !== 'testkey') { s.statusCode = 401; return s.end('{}'); }
    const T = {
      'search/movie': { results: [{ id: 101, title: 'Movie Title 1' }] },
      'search/tv': { results: [{ id: 202, name: 'Series 1' }] },
      'movie/101': { id: 101, title: 'Movie Title 1', overview: 'A TMDB story for the test movie.', vote_average: 7.8, release_date: '2024-03-01', genres: [{ name: 'Drama' }, { name: 'Action' }], backdrop_path: '/bd.jpg', poster_path: '/p.jpg' },
      'tv/202': { id: 202, name: 'Series 1', overview: 'A TMDB story for the test series.', vote_average: 8.1, first_air_date: '2023-01-01', genres: [{ name: 'Drama' }] },
      'movie/101/credits': { cast: [{ id: 1, name: 'Actor One', character: 'Hero', profile_path: '/a1.jpg' }, { id: 2, name: 'Actor Two', character: 'Friend' }, { id: 3, name: 'Actor Three', character: 'Villain' }] },
      'tv/202/credits': { cast: [{ id: 4, name: 'Series Actor', character: 'Lead' }] },
      'movie/101/videos': { results: [{ site: 'YouTube', type: 'Trailer', key: 'abc123' }] },
      'tv/202/videos': { results: [] },
      'movie/101/recommendations': { results: [{ title: 'Movie Title 5' }, { title: 'Movie Title 9 (2021)' }, { title: 'Not On Server' }] },
      'movie/101/similar': { results: [{ title: 'Movie Title 12' }, { title: 'Movie Title 5' }] },
      'tv/202/recommendations': { results: [{ name: 'Series 3' }] }, 'tv/202/similar': { results: [] },
    };
    if (!T[p]) { s.statusCode = 404; return s.end('{}'); }
    return s.end(JSON.stringify(T[p]));
  }
  if (u.pathname === '/playlist.m3u' || u.pathname === '/get.php') {
    // M3U login: plain playlist (any user-agent) – the get.php form is also an Xtream account
    log('m3u', u.pathname, ua.slice(0, 12));
    const H = 'http://iptv-mock.test:8899';
    const t = ['#EXTM3U',
      '#EXTINF:-1 tvg-id="a" tvg-logo="' + H + '/logo.png" group-title="M3U News",M3U News One', H + '/live/demo/demo/1003.ts',
      '#EXTINF:-1 tvg-logo="" group-title="M3U News",M3U News Two', H + '/live/demo/demo/1004.ts',
      '#EXTINF:-1 group-title="M3U Sports",M3U Sports HD', H + '/live/demo/demo/1006.ts',
      '#EXTINF:-1 group-title="M3U Movies",M3U Film 2024', H + '/movie/demo/demo/5003.mkv', ''].join('\n');
    s.writeHead(200, { 'Content-Type': 'audio/x-mpegurl' }); return s.end(t);
  }
  if (u.pathname.endsWith('player_api.php')) {
    if (!/MAG200|Dalvik/.test(ua)) { log('api 503 bad-UA', ua.slice(0, 20)); s.writeHead(503); return s.end('503'); }
    if (u.searchParams.get('password') !== 'demo') { s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify({ user_info: { auth: 0 } })); }
    const a = u.searchParams.get('action') || '';
    log('api', a || 'login', ua.slice(0, 12));
    s.setHeader('content-type', 'application/json'); return s.end(JSON.stringify(R[a] ?? []));
  }
  const m = u.pathname.match(/^\/(live|movie|series)\/demo\/demo\/(\d+)\.(\w+)$/);
  if (!m) { s.writeHead(404); return s.end(); }
  const [, kind, sid] = m;
  if (!ua.startsWith('VLC/')) { log('stream', sid, '401 bad-UA', ua.slice(0, 20)); s.writeHead(401); return s.end(); }
  const busy = (active > 0 || Date.now() - lastClose < 1000) && lastSid !== sid;
  if (busy) { log('stream', sid, '401 busy'); s.writeHead(401); return s.end(); }
  lastSid = sid;
  const f = kind === 'movie' ? 'movie.mkv' : sid === '1000' ? 'ac3.ts' : sid === '1001' ? 'interlaced.ts' : sid === '1002' ? 'hevc.ts' : 'live.ts';
  active++; let done = false; const rel = () => { if (!done) { done = true; active--; lastClose = Date.now(); log('stream', sid, 'closed'); } };
  s.on('close', rel);
  const st = fs.statSync(M(f));
  if (kind !== 'live') {
    const range = q.headers.range;
    log('stream', sid, 'OK file', f, range || '');
    if (sid === '5064') {
      // "burst then slow" like his server: 120 MB virtual file, each connection gets ~8 MB/s for 12 MB, then 0.4 MB/s
      const SIZE = 120 * 1048576, src = fs.readFileSync(M(f));
      const start = range ? +range.replace('bytes=', '').split('-')[0] : 0;
      log('stream', sid, 'burst-then-slow from', start);
      s.writeHead(range ? 206 : 200, Object.assign({ 'Content-Length': SIZE - start, 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska' }, range ? { 'Content-Range': `bytes ${start}-${SIZE - 1}/${SIZE}` } : {}));
      let pos = start, sent = 0;
      const tick = setInterval(() => {
        if (s.destroyed || pos >= SIZE) { clearInterval(tick); if (!s.destroyed) s.end(); return; }
        const n = Math.min(sent < 12 * 1048576 ? 800 * 1024 : 40 * 1024, SIZE - pos);
        const b = Buffer.alloc(n); for (let k = 0; k < n; k += src.length) src.copy(b, k, 0, Math.min(src.length, n - k));
        pos += n; sent += n; s.write(b);
      }, 100);
      s.on('close', () => clearInterval(tick));
      return;
    }
    if (sid === '5001' || sid === '5002') {
      // slow movie (≈1 MB/s) for the download pause / resume test
      const start = range ? +range.replace('bytes=', '').split('-')[0] : 0;
      s.writeHead(range ? 206 : 200, Object.assign({ 'Content-Length': st.size - start, 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska' }, range ? { 'Content-Range': `bytes ${start}-${st.size - 1}/${st.size}` } : {}));
      const fd = fs.openSync(M(f), 'r'); let pos = start;
      const tick = setInterval(() => {
        if (s.destroyed || pos >= st.size) { clearInterval(tick); if (!s.destroyed) s.end(); return; }
        const n = Math.min((sid === '5002' ? 40 : 100) * 1024, st.size - pos), b = Buffer.alloc(n); fs.readSync(fd, b, 0, n, pos); pos += n; s.write(b);
      }, 100);
      s.on('close', () => { clearInterval(tick); try { fs.closeSync(fd); } catch (e) {} });
      return;
    }
    if (range) { const [a, e] = range.replace('bytes=', '').split('-'); const start = +a, end = e ? +e : st.size - 1; s.writeHead(206, { 'Content-Range': `bytes ${start}-${end}/${st.size}`, 'Accept-Ranges': 'bytes', 'Content-Length': end - start + 1, 'Content-Type': 'video/x-matroska' }); return fs.createReadStream(M(f), { start, end }).pipe(s); }
    s.writeHead(200, { 'Content-Length': st.size, 'Accept-Ranges': 'bytes', 'Content-Type': 'video/x-matroska' }); return fs.createReadStream(M(f)).pipe(s);
  }
  log('stream', sid, 'OK live', f);
  const buf = fs.readFileSync(M(f)), bps = buf.length / 30, chunk = 188 * 100; let pos = Math.min(buf.length, Math.floor(bps * 2)), t;
  s.writeHead(200, { 'Content-Type': 'video/mp2t' }); s.write(buf.subarray(0, pos));
  const send = () => { if (s.destroyed) return; const n = Math.min(chunk, buf.length - pos); s.write(buf.subarray(pos, pos + n)); pos += n; if (pos >= buf.length) pos = 0; t = setTimeout(send, n / bps * 1000); };
  if (sid === '1005') { log('stream 1005 will STALL'); setTimeout(() => clearTimeout(t), 3000); }
  send(); s.on('close', () => clearTimeout(t));
}).listen(8899, '127.0.0.1', () => log('mock on 8899'));
