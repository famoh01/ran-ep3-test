#!/usr/bin/env python3
"""Source patches applied to the extracted EP7 tree before building (Option A).

Everything here is idempotent and *verified*: if an anchor is missing the script
exits non-zero so the CI job fails loudly instead of silently building the old code.
"""
import os
import sys

OK = 0
FAILED = []


def patch(path, old, new, note, count=1, marker=None):
    global OK
    with open(path, 'rb') as f:
        raw = f.read()
    txt = raw.decode('cp949', 'replace') if any(b > 0x7f for b in raw[:4096]) else raw.decode('utf-8', 'replace')
    encoding = 'cp949' if any(b > 0x7f for b in raw[:4096]) else 'utf-8'
    if marker and marker in txt:
        print('  [skip] already patched: %s (%s)' % (note, os.path.basename(path)))
        return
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



def dedupe_statics(path):
    """DxStaticMeshSaveLoad.cpp declares s_fStartTime/s_fEndTime twice in the same
    function body (once unconditionally, once again inside #ifndef NDEBUG).
    Modern MSVC rejects the redefinition -> drop the copies inside the #ifndef block."""
    with open(path, 'rb') as f:
        raw = f.read()
    txt = raw.decode('cp949', 'replace')
    lines = txt.split('\r\n')
    out, i, dropped = [], 0, 0
    while i < len(lines):
        out.append(lines[i])
        if lines[i].strip() == '#ifndef  NDEBUG':
            j = i + 1
            while j < len(lines) and lines[j].strip() == '':
                out.append(lines[j]); j += 1
            k = j
            while k < len(lines) and lines[k].lstrip().startswith('static float s_f'):
                dropped += 1; k += 1
            i = k
            continue
        i += 1
    if dropped:
        with open(path, 'wb') as f:
            f.write('\r\n'.join(out).encode('cp949', 'replace'))
        print('  [ok]   dropped %d duplicate static declarations (%s)' % (dropped, os.path.basename(path)))
    else:
        print('  [skip] no duplicate statics (%s)' % os.path.basename(path))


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

    # BugTrap's InPlaceNew.h re-implements placement new/delete, which <new> already
    # declares on every modern toolchain (C2084 / C3615).
    ipn = os.path.join(root, 'BugTrap', 'InPlaceNew.h')
    if os.path.exists(ipn):
        patch(ipn, '#ifndef _NEW_',
              '#if 0 // [ep3build] <new> already provides placement new/delete',
              'InPlaceNew.h placement new disabled')

    # tmschema.h disappeared from the Windows SDK; vssym32.h is its successor.
    txp = os.path.join(root, 'BugTrap', 'ThemeXP.h')
    if os.path.exists(txp):
        patch(txp, '#include <tmschema.h>', '#include <vssym32.h>',
              'tmschema.h -> vssym32.h')

    # HashCommon.h typedefs QWORD as signed __int64 while windef.h already defines it
    # as unsigned __int64 (C2371). Reuse the platform type.
    hashc = os.path.join(root, 'enginelib', 'Hash', 'HashCommon.h')
    if os.path.exists(hashc):
        patch(hashc,
              'typedef __int64 QWORD, *LPQWORD;',
              '#ifdef _WINDEF_\r\n'
              'typedef QWORD *LPQWORD; // [ep3build] QWORD already comes from windef.h\r\n'
              '#else\r\n'
              'typedef unsigned __int64 QWORD, *LPQWORD;\r\n'
              '#endif',
              'HashCommon QWORD typedef guarded')

    # implicit-int / missing-type leftovers that the 2007 compiler tolerated
    club = os.path.join(root, 'RanClientLib', 'DbActionLogicClub.cpp')
    if os.path.exists(club):
        patch(club, 'CAddClubMember::Execute(CServer* pServer)',
              'int CAddClubMember::Execute(CServer* pServer)', 'CAddClubMember::Execute return type')
    pet = os.path.join(root, 'RanClientLib', 'DbActionLogicPet.cpp')
    if os.path.exists(pet):
        patch(pet, 'CSetPetDualSkill::Execute(CServer* pServer)',
              'int CSetPetDualSkill::Execute(CServer* pServer)', 'CSetPetDualSkill::Execute return type')
    expc = os.path.join(root, 'RanClientLib', 'G-Logic', 'GLogixExPC.cpp')
    if os.path.exists(expc):
        # header declares the last parameter as `const int dwDivCount`
        patch(expc, '\tconst dwDivCount)\r\n', '\tconst int dwDivCount)\r\n',
              'dwDivCount missing type', count=3)

    # editor-only helpers in the client library still open a CFileDialog
    for name, sub in (('GLCrowData.cpp', 'G-Logic'), ('GLItemMan.cpp', 'G-Logic'), ('GLSkill.cpp', 'G-Logic')):
        f = os.path.join(root, 'RanClientLib', sub, name)
        if os.path.exists(f):
            patch(f, '#include "stdafx.h"', '#include "stdafx.h"\r\n#include <afxdlgs.h> // [ep3build] CFileDialog',
                  'afxdlgs.h for CFileDialog (%s)' % name)

    # the club alliance set only hands out const references
    cu = os.path.join(root, 'RanClientUILib', 'Interface', 'ClubUnion.cpp')
    if os.path.exists(cu):
        patch(cu,
              'GLCLUBALLIANCE& sClubAlliance = *iter;',
              'const GLCLUBALLIANCE& sClubAlliance = *iter; // [ep3build] set holds const refs',
              'ClubUnion const alliance ref', count=2)

    # DxResponseMan keeps the back-buffer description private and the UI edit boxes ask for
    # it through a getter that the 2007 sources never declared.
    drm = os.path.join(root, 'enginelib', 'DxResponseMan.h')
    if os.path.exists(drm):
        patch(drm,
              'protected:\r\n\tDxResponseMan(void);',
              'public:\r\n'
              '\tconst D3DSURFACE_DESC* GetD3DSurfaceDesc() { return &m_d3dsdBackBuffer; } // [ep3build]\r\n'
              'protected:\r\n\tDxResponseMan(void);',
              'DxResponseMan::GetD3DSurfaceDesc getter', marker='GetD3DSurfaceDesc')

    # this DXUT revision renders a dialog from the elapsed time alone
    for name in ('UIEditBox_Dx9.cpp', 'UIEditBoxIME_Dx9.cpp'):
        f = os.path.join(root, 'EngineUILib', 'GUInterface', name)
        if os.path.exists(f):
            patch(f,
                  'V_RETURN( m_EditUI.OnRender( pd3dDevice, m_fElapsedTime ) );',
                  'V_RETURN( m_EditUI.OnRender( m_fElapsedTime ) ); // [ep3build] DXUT signature',
                  'CDXUTDialog::OnRender arity (%s)' % name)

    # SAnimation.cpp uses for_each(bind2nd(mem_fun(...), x)); both bind2nd and mem_fun are
    # gone from the modern standard library. Replace the two lines with plain loops.
    ani = os.path.join(root, 'enginelib', 'Meshs', 'SAnimation.cpp')
    if os.path.exists(ani):
        patch(ani,
              '\t\tstd::for_each(m_listAniUPBODY.begin(),m_listAniUPBODY.end(),std::bind2nd(std::mem_fun(&SAnimation::SetMix),fCurMixTime));',
              '\t\tfor ( SANILIST_ITER _itA = m_listAniUPBODY.begin(); _itA != m_listAniUPBODY.end(); ++_itA ) (*_itA)->SetMix(fCurMixTime); // [ep3build] bind2nd/mem_fun removed',
              'SAnimation UPBODY SetMix loop')
        patch(ani,
              '\t\tstd::for_each(m_listAnimation.begin(),m_listAnimation.end(),std::bind2nd(std::mem_fun(&SAnimation::SetMix),fCurMixTime));',
              '\t\tfor ( SANILIST_ITER _itB = m_listAnimation.begin(); _itB != m_listAnimation.end(); ++_itB ) (*_itB)->SetMix(fCurMixTime); // [ep3build] bind2nd/mem_fun removed',
              'SAnimation SetMix loop')

    # DebugSet.cpp formats cCurTime.GetDay without the call parentheses (C3867).
    dbg = os.path.join(root, 'enginelib', 'DxCommon', 'DebugSet.cpp')
    if os.path.exists(dbg):
        patch(dbg, 'cCurTime.GetDay,', 'cCurTime.GetDay(),',
              'CTime::GetDay missing parentheses')

    dsm = os.path.join(root, 'enginelib', 'DxEffect', 'DxStaticMeshSaveLoad.cpp')
    if os.path.exists(dsm):
        dedupe_statics(dsm)

    if FAILED:
        print('\nPATCH FAILURES:')
        for f in FAILED:
            print('  ' + f)
        return 1
    print('\nall source patches applied')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else r'C:\src\ep7'))
