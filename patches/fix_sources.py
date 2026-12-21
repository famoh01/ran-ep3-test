#!/usr/bin/env python3
"""Source patches applied to the extracted EP7 tree before building (Option A).

Everything here is idempotent and *verified*: if an anchor is missing the script
exits non-zero so the CI job fails loudly instead of silently building the old code.
"""
import os
import sys

OK = 0
FAILED = []


def patch(path, old, new, note, count=1):
    global OK
    with open(path, 'rb') as f:
        raw = f.read()
    txt = raw.decode('cp949', 'replace') if any(b > 0x7f for b in raw[:4096]) else raw.decode('utf-8', 'replace')
    encoding = 'cp949' if any(b > 0x7f for b in raw[:4096]) else 'utf-8'
    n = txt.count(old)
    if n == 0:
        if new in txt:
            print('  [skip] already patched: %s (%s)' % (note, os.path.basename(path)))
            return
        FAILED.append('%s :: anchor not found for "%s"' % (path, note))
        return
    if n != count:
        FAILED.append('%s :: anchor "%s" found %d times, expected %d' % (path, note, n, count))
        return
    txt = txt.replace(old, new)
    with open(path, 'wb') as f:
        f.write(txt.encode(encoding, 'replace'))
    print('  [ok]   %s (%s)' % (note, os.path.basename(path)))


def main(root):
    basic = os.path.join(root, 'Basic', 'Basic.cpp')
    wnd = os.path.join(root, 'Basic', 'BasicWnd.cpp')
    for p in (basic, wnd):
        if not os.path.exists(p):
            sys.exit('missing source file: ' + p)

    NODEF = '\treturn TRUE; // [ep3build] HackShield disabled\r\n'

    # 1) never initialise HackShield: _AhnHS_Initialize() is what aborts the client on
    #    modern Windows ("A problem occurred in the hack prevention feature.(4)").
    patch(basic,
          'BOOL CBasicApp::HS_InitializeService()\r\n{\r\n',
          'BOOL CBasicApp::HS_InitializeService()\r\n{\r\n' + NODEF,
          'HS_InitializeService -> return TRUE')

    patch(basic,
          'BOOL CBasicApp::HS_StartService()\r\n{\r\n',
          'BOOL CBasicApp::HS_StartService()\r\n{\r\n' + NODEF,
          'HS_StartService -> return TRUE')

    patch(wnd,
          'BOOL CBasicWnd::HS_StopService()\r\n{\r\n',
          'BOOL CBasicWnd::HS_StopService()\r\n{\r\n' + NODEF,
          'HS_StopService -> return TRUE')

    patch(wnd,
          'BOOL CBasicWnd::HS_UnInit()\r\n{\r\n',
          'BOOL CBasicWnd::HS_UnInit()\r\n{\r\n' + NODEF,
          'HS_UnInit -> return TRUE')

    # the SSE code re-declares the compiler builtin __m128; modern MSVC already has it
    cpu = os.path.join(root, 'enginelib', 'Meshs', 'DxSkinMesh9_CPU.h')
    if os.path.exists(cpu):
        patch(cpu,
              'typedef struct __declspec(intrin_type) __declspec(align(16)) __m128 {\r\n   float m128_f32[4];\r\n} __m128;',
              '/* [ep3build] __m128 is a compiler builtin now; the manual typedef clashes */',
              '__m128 typedef removed')

    if FAILED:
        print('\nPATCH FAILURES:')
        for f in FAILED:
            print('  ' + f)
        return 1
    print('\nall source patches applied')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else r'C:\src\ep7'))
