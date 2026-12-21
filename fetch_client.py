"""Download a large public Google Drive file (handles the virus-scan confirm page)."""
import sys, re, os, urllib.parse, http.cookiejar, urllib.request

fid, out = sys.argv[1], sys.argv[2]
cj = http.cookiejar.CookieJar()
op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
op.addheaders = [('User-Agent', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)')]
url = 'https://drive.usercontent.google.com/download?' + urllib.parse.urlencode({'id': fid, 'export': 'download'})
resp = op.open(url, timeout=120)
ctype = resp.headers.get('Content-Type', '')
if 'text/html' in ctype:
    html = resp.read().decode('utf-8', 'replace')
    params = dict(re.findall(r'<input[^>]*name="([^"]+)"[^>]*value="([^"]*)"', html))
    print('confirm form keys:', list(params), flush=True)
    if not params:
        print(html[:800]); sys.exit(2)
    params.pop('uuid', None)
    resp = op.open('https://drive.usercontent.google.com/download?' + urllib.parse.urlencode(params), timeout=120)
total = int(resp.headers.get('Content-Length') or 0)
print('content-length:', total, flush=True)
done = 0
with open(out, 'wb') as f:
    while True:
        chunk = resp.read(1 << 20)
        if not chunk:
            break
        f.write(chunk); done += len(chunk)
        if done % (200 << 20) < (1 << 20):
            print(f'{done/1048576:.0f} MB', flush=True)
print('wrote', out, os.path.getsize(out), 'bytes')
