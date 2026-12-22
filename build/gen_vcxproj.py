#!/usr/bin/env python3
"""vcproj (VS2003 / v7.10) -> vcxproj (VS2022 / v143) for the RAN EP7 client.

The generated projects must live inside the extracted source tree (next to the
original .vcproj) so that every relative path in the project keeps working, and the
solution must sit in the source root so $(SolutionDir) expands correctly.

Output: build/<Name>.vcxproj (one Release|Win32 configuration) + build/ep3client.sln
        + build/copymap.json  (project file -> directory inside the source tree)
"""
import argparse, json, os, re
import xml.etree.ElementTree as ET

CFG_SRC = 'Release|Win32'
CFG_OUT = 'Release|Win32'

MFC = {'0': 'false', '1': 'Static', '2': 'Dynamic'}
CHARSET = {'0': 'NotSet', '1': 'Unicode', '2': 'MultiByte'}  # VCBuild: 2 = MultiByte
RT = {'0': 'MultiThreaded', '1': 'MultiThreadedDebug',
      '2': 'MultiThreadedDLL', '3': 'MultiThreadedDebugDLL'}
OPT = {'0': 'Disabled', '1': 'MinSpace', '2': 'MaxSpeed', '3': 'Full'}
SUBSYS = {'0': 'NotSet', '1': 'Windows', '2': 'Console', '3': 'Native'}

EXTRA_DEFINES = ['_CRT_SECURE_NO_WARNINGS', '_CRT_NONSTDC_NO_DEPRECATE',
                 '_WINSOCK_DEPRECATED_NO_WARNINGS', '_CRT_SECURE_NO_DEPRECATE',
                 '_HAS_ITERATOR_DEBUGGING=0', 'BOOST_ALL_NO_LIB',
                 '_SILENCE_STDEXT_HASH_DEPRECATION_WARNINGS',
                 '_SILENCE_CXX17_CODECVT_HEADER_DEPRECATION_WARNING',
                 'BOOST_ALLOW_DEPRECATED_HEADERS', 'BOOST_BIND_GLOBAL_PLACEHOLDERS',
                 'WIN32_LEAN_AND_MEAN', '_SCL_SECURE_NO_WARNINGS',
                 'TBB_USE_EXCEPTIONS=0',
                 # keep std::bind2nd / std::mem_fun / CTime::* adaptors alive (C++14/17 removals)
                 '_HAS_AUTO_PTR_ETC=1']
DISABLE_WARN = ['4996', '4267', '4244', '4305', '4311', '4312', '4800', '4100',
                '4700', '4701', '4702', '4703', '4706', '4211', '4355', '4018',
                '4623', '4625', '4626', '4571', '4838', '4456', '4457', '4458',
                '4459', '4189', '4127', '4297', '4334', '4995', '4250']
# _dxsdk9 holds ONLY the d3dx9* headers copied out of =DX_Include; pulling in the whole
# =DX_Include folder collides with the Win10 SDK (old DXGI.h vs dxgiformat.h).
EXTRA_INCS = ['$(SolutionDir)_dxsdk9', '$(SolutionDir)=Include',
              '$(SolutionDir)=ZLIB', '$(SolutionDir)=boost',
              '$(SolutionDir)=TbbLib\\include', '$(SolutionDir)=Vorbislib',
              # EngineUILib\GUInterface\UIEditBox_Dx9.h includes "UITextControl.h", which
              # only exists in RanClientUILib\Interface.
              '$(SolutionDir)RanClientUILib\\Interface',
              # EngineUILib pulls "DxResponseMan.h" & friends straight out of enginelib\
              '$(SolutionDir)enginelib']
EXTRA_LIBDIRS = ['$(SolutionDir)=Library', '$(SolutionDir)=DX_Lib\\x86',
                 '$(SolutionDir)=ZLIB', '$(SolutionDir)=TbbLib\\lib',
                 '$(SolutionDir)=boost\\lib', '$(SolutionDir)=Include',
                 '$(SolutionDir)_bin\\$(Configuration)']
AUTHOR_PATHS = [r'D:\smtm', r'C:\smtm', r'D:\Ran', r'C:\Ran', r'E:\smtm']


def load(p):
    raw = open(p, 'rb').read()
    try:
        txt = raw.decode('cp949')
    except UnicodeDecodeError:
        txt = raw.decode('cp949', 'replace')
    return ET.fromstring(txt)


def cfg_of(root):
    for c in root.iter('Configuration'):
        if (c.get('Name') or '').strip() == CFG_SRC:
            return c
    return None


def tools_of(c):
    out = {}
    cand = []
    tr = c.find('Tools')
    if tr is not None:
        cand += list(tr)
    cand += c.findall('Tool')
    for t in cand:
        if t.get('Name'):
            out[t.get('Name')] = t
    return out


def norm(v):
    """keep macros, fix separators, strip quotes, drop author-machine absolute paths"""
    if not v:
        return ''
    parts = []
    for piece in re.split(r'[;]', v):
        p = piece.strip().strip('"')
        if not p:
            continue
        for a in AUTHOR_PATHS:
            if p.lower().startswith(a.lower()):
                p = '$(SolutionDir)' + p[len(a):]
        parts.append(p.replace('/', '\\'))
    return ';'.join(parts)


def collect_files(node, out, excluded):
    for child in node:
        if child.tag == 'File':
            rel = (child.get('RelativePath') or '').strip()
            per = None
            for fc in child.findall('FileConfiguration'):
                if (fc.get('Name') or '').strip() != CFG_SRC:
                    continue
                for tl in fc.findall('Tool'):
                    if tl.get('Name') == 'VCCLCompilerTool':
                        per = tl
            if per is not None and (per.get('ExcludedFromBuild') or '').lower() in ('true', '1'):
                excluded.add(rel)
            elif rel:
                out.append((rel, per))
            collect_files(child, out, excluded)
        elif child.tag == 'Filter':
            collect_files(child, out, excluded)


def esc(s):
    return (s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
             .replace('"', '&quot;'))


def load_excludes():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'exclude.json')
    if os.path.exists(path):
        return json.load(open(path))
    return {}


def convert(vcproj, out_path, guid, name_override=None, excludes=()):
    root = load(vcproj)
    projname = name_override or root.get('Name')
    projdir = os.path.dirname(os.path.abspath(vcproj))
    c = cfg_of(root)
    if c is None:
        raise SystemExit('no %s config in %s' % (CFG_SRC, vcproj))
    ptype = c.get('ConfigurationType')
    mfc = MFC.get(c.get('UseOfMFC') or '0', 'false')
    # a missing CharacterSet attribute means ANSI (the whole 2007 tree is MultiByte);
    # defaulting to '1' (Unicode) here broke Basic.cpp on every LoadLibrary/MessageBox call
    charset = CHARSET.get(c.get('CharacterSet') or '2', 'MultiByte')
    t = tools_of(c)
    cc, lk, lx = t.get('VCCLCompilerTool'), t.get('VCLinkerTool'), t.get('VCLibrarianTool')

    def a(tool, key, default=''):
        return (tool.get(key) if tool is not None and tool.get(key) is not None else default)

    incs = EXTRA_INCS + [x for x in [norm(a(cc, 'AdditionalIncludeDirectories'))] if x]
    defs = [d for d in a(cc, 'PreprocessorDefinitions').split(';') if d.strip()]
    if mfc == 'Dynamic' and '_AFXDLL' not in defs:
        defs.append('_AFXDLL')
    defs += EXTRA_DEFINES

    libdirs = [x for x in [norm(a(lk, 'AdditionalLibraryDirectories'))] if x] + EXTRA_LIBDIRS

    # the 2007 SDK shipped dxerr9.lib; the SDK we have name it DxErr9.lib (same exports)
    # the 2007 SDK shipped dxerr9.lib; the SDK copy in this tree calls it DxErr9.lib and it
    # is not always present -> the DxErr* entry points are supplied by _ep3stubs.cpp instead
    LIB_RENAMES = {'dxerr9.lib': '', 'dxerr8.lib': ''}

    deps = []
    for d in a(lk, 'AdditionalDependencies').split():
        d = d.strip().strip('"')
        if d:
            d = LIB_RENAMES.get(d.lower(), d)
            if d:
                deps.append(norm(d))

    stdafx = None
    for f in sorted(os.listdir(projdir)):
        if f.lower() == 'stdafx.h':
            stdafx = f
            break

    files, excluded = [], set()
    froot = root.find('Files')
    if froot is not None:
        collect_files(froot, files, excluded)

    outfile = a(lk, 'OutputFile') or a(lx, 'OutputFile')
    targetname = os.path.splitext(re.split(r'[\\/]', outfile.strip())[-1])[0] if outfile else ''

    L = []
    w = L.append
    w('<?xml version="1.0" encoding="utf-8"?>')
    w('<Project DefaultTargets="Build" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">')
    w('  <ItemGroup Label="ProjectConfigurations">')
    w('    <ProjectConfiguration Include="%s">' % CFG_OUT)
    w('      <Configuration>Release</Configuration>')
    w('      <Platform>Win32</Platform>')
    w('    </ProjectConfiguration>')
    w('  </ItemGroup>')
    w('  <PropertyGroup Label="Globals">')
    w('    <ProjectGuid>{%s}</ProjectGuid>' % guid.upper())
    w('    <RootNamespace>%s</RootNamespace>' % projname)
    w('    <Keyword>Win32Proj</Keyword>')
    w('    <WindowsTargetPlatformVersion>10.0</WindowsTargetPlatformVersion>')
    w('    <ProjectName>%s</ProjectName>' % projname)
    w('  </PropertyGroup>')
    w('  <Import Project="$(VCTargetsPath)\\Microsoft.Cpp.Default.props" />')
    w('  <PropertyGroup Condition="\'$(Configuration)|$(Platform)\'==\'%s\'" Label="Configuration">' % CFG_OUT)
    w('    <ConfigurationType>%s</ConfigurationType>' %
      {'1': 'Application', '2': 'DynamicLibrary', '4': 'StaticLibrary'}.get(ptype, 'StaticLibrary'))
    w('    <UseDebugLibraries>false</UseDebugLibraries>')
    w('    <PlatformToolset>v143</PlatformToolset>')
    if mfc != 'false':
        w('    <UseOfMfc>%s</UseOfMfc>' % mfc)
    w('    <CharacterSet>%s</CharacterSet>' % charset)
    w('    <WholeProgramOptimization>false</WholeProgramOptimization>')
    w('  </PropertyGroup>')
    w('  <Import Project="$(VCTargetsPath)\\Microsoft.Cpp.props" />')
    w('  <PropertyGroup>')
    if targetname:
        w('    <TargetName>%s</TargetName>' % targetname)
    w('    <OutDir>$(SolutionDir)_bin\\$(Configuration)\\</OutDir>')
    w('    <IntDir>$(SolutionDir)_obj\\%s\\$(Configuration)\\</IntDir>' % projname)
    w('    <LinkIncremental>false</LinkIncremental>')
    w('    <GenerateManifest>true</GenerateManifest>')
    w('  </PropertyGroup>')
    w('  <ItemDefinitionGroup Condition="\'$(Configuration)|$(Platform)\'==\'%s\'">' % CFG_OUT)
    w('    <ClCompile>')
    w('      <AdditionalIncludeDirectories>%s;%%(AdditionalIncludeDirectories)</AdditionalIncludeDirectories>'
      % esc(';'.join(dict.fromkeys(incs))))
    w('      <PreprocessorDefinitions>%s;%%(PreprocessorDefinitions)</PreprocessorDefinitions>'
      % esc(';'.join(dict.fromkeys(defs))))
    w('      <RuntimeLibrary>%s</RuntimeLibrary>' % RT.get(a(cc, 'RuntimeLibrary', '2'), 'MultiThreadedDLL'))
    w('      <Optimization>%s</Optimization>' % OPT.get(a(cc, 'Optimization', '2'), 'MaxSpeed'))
    w('      <IntrinsicFunctions>true</IntrinsicFunctions>')
    w('      <LanguageStandard>stdcpp14</LanguageStandard>')
    # /MP is incompatible with #import (DaumGameCrypt.h) -> single-processor compiles
    w('      <MultiProcessorCompilation>false</MultiProcessorCompilation>')
    w('      <MinimalRebuild>false</MinimalRebuild>')
    w('      <ExceptionHandling>Sync</ExceptionHandling>')
    w('      <RuntimeTypeInfo>true</RuntimeTypeInfo>')
    w('      <WarningLevel>Level1</WarningLevel>')
    w('      <DisableSpecificWarnings>%s;%%(DisableSpecificWarnings)</DisableSpecificWarnings>'
      % ';'.join(DISABLE_WARN))
    w('      <TreatWarningAsError>false</TreatWarningAsError>')
    w('      <PrecompiledHeader>NotUsing</PrecompiledHeader>')
    force = []
    if stdafx:
        force.append(stdafx)
    force.append('$(SolutionDir)_ep3compat.h')
    w('      <ForcedIncludeFiles>%s;%%(ForcedIncludeFiles)</ForcedIncludeFiles>' % ';'.join(force))
    extra = a(cc, 'AdditionalOptions')
    # /Zc:forScope- : the 2003-era code relies on for-loop variables leaking into the
    # enclosing scope (VS2003 default); _ep3compat.h carries the small ABI shims.
    opts = '/Zc:forScope- /Zc:ternary-'
    if extra:
        opts = extra + ' ' + opts
    w('      <AdditionalOptions>%s %%(AdditionalOptions)</AdditionalOptions>' % esc(opts))
    w('      <SDLCheck>false</SDLCheck>')
    w('      <ConformanceMode>false</ConformanceMode>')
    w('      <DebugInformationFormat>ProgramDatabase</DebugInformationFormat>')
    w('    </ClCompile>')
    w('    <Link>')
    w('      <SubSystem>%s</SubSystem>' % SUBSYS.get(a(lk, 'SubSystem', '1'), 'Windows'))
    w('      <GenerateDebugInformation>true</GenerateDebugInformation>')
    w('      <AdditionalDependencies>%s;%%(AdditionalDependencies)</AdditionalDependencies>'
      % esc(';'.join(dict.fromkeys(deps))))
    w('      <AdditionalLibraryDirectories>%s;%%(AdditionalLibraryDirectories)</AdditionalLibraryDirectories>'
      % esc(';'.join(dict.fromkeys(libdirs))))
    ign = a(lk, 'IgnoreSpecificDefaultLibraries')
    if ign:
        w('      <IgnoreSpecificDefaultLibraries>%s;%%(IgnoreSpecificDefaultLibraries)</IgnoreSpecificDefaultLibraries>' % esc(ign))
    mdf = a(lk, 'ModuleDefinitionFile')
    if mdf:
        w('      <ModuleDefinitionFile>%s</ModuleDefinitionFile>' % norm(mdf).split(';')[0])
    w('      <LargeAddressAware>true</LargeAddressAware>')
    # the 2007 tree still asks for the VC6 LIBC.lib and links pre-SAFESEH zlib objects
    w('      <IgnoreSpecificDefaultLibraries>LIBC.lib;LIBCD.lib;%(IgnoreSpecificDefaultLibraries)</IgnoreSpecificDefaultLibraries>')
    w('      <ImageHasSafeExceptionHandlers>false</ImageHasSafeExceptionHandlers>')
    w('      <OptimizeReferences>true</OptimizeReferences>')
    w('      <EnableCOMDATFolding>true</EnableCOMDATFolding>')
    w('    </Link>')
    w('    <Lib>')
    w('      <AdditionalDependencies>%s;%%(AdditionalDependencies)</AdditionalDependencies>'
      % esc(';'.join(dict.fromkeys(deps))))
    w('    </Lib>')
    w('    <ResourceCompile>')
    w('      <PreprocessorDefinitions>%s;%%(PreprocessorDefinitions)</PreprocessorDefinitions>'
      % esc(';'.join(dict.fromkeys(defs))))
    w('      <AdditionalIncludeDirectories>%s;%%(AdditionalIncludeDirectories)</AdditionalIncludeDirectories>'
      % esc(';'.join(dict.fromkeys(incs))))
    w('    </ResourceCompile>')
    w('  </ItemDefinitionGroup>')

    groups = {'ClCompile': [], 'ClInclude': [], 'ResourceCompile': [], 'Image': [], 'Text': [], 'None': []}
    exlow = [x.lower() for x in excludes]
    skipped = 0
    missing = []
    for rel, per in files:
        if rel in excluded:
            continue
        if exlow and any(x in rel.lower().replace('/', '\\') for x in exlow):
            skipped += 1
            continue
        ext = os.path.splitext(rel)[1].lower()
        if ext in ('.cpp', '.c', '.cxx', '.rc') and not os.path.exists(os.path.join(projdir, rel.replace('\\', '/'))):
            missing.append(rel)
            continue
        tag = 'None'
        if ext in ('.cpp', '.c', '.cxx'):
            tag = 'ClCompile'
        elif ext in ('.h', '.hpp', '.inl', '.ipp', '.vqh'):
            tag = 'ClInclude'
        elif ext == '.rc':
            tag = 'ResourceCompile'
        elif ext in ('.png', '.bmp', '.ico', '.jpg', '.dds', '.tga'):
            tag = 'Image'
        elif ext in ('.txt', '.ini', '.xml', '.cfg'):
            tag = 'Text'
        groups[tag].append((rel.replace('/', '\\'), per, ext))

    if ptype == '1':
        # DxErr9.lib is missing from the SDK copy in this tree; provide the entry points here
        groups['ClCompile'].append(('$(SolutionDir)_ep3stubs.cpp', None, '.cpp'))

    for tag in ('ClCompile', 'ClInclude', 'ResourceCompile', 'Image', 'Text', 'None'):
        items = groups[tag]
        if not items:
            continue
        w('  <ItemGroup>')
        for rel, per, ext in items:
            nopch = False
            if per is not None and (per.get('UsePrecompiledHeader') or '') == '0':
                nopch = True
            if tag == 'ClCompile' and nopch:
                w('    <ClCompile Include="%s"><PrecompiledHeader>NotUsing</PrecompiledHeader>'
                  '<ForcedIncludeFiles>$(SolutionDir)_ep3compat.h;%%(ForcedIncludeFiles)</ForcedIncludeFiles>'
                  '</ClCompile>' % rel)
                continue
            if tag == 'ClCompile' and ext == '.c':
                w('    <ClCompile Include="%s"><CompileAs>CompileAsC</CompileAs></ClCompile>' % rel)
            else:
                w('    <%s Include="%s" />' % (tag, rel))
        w('  </ItemGroup>')

    w('  <Import Project="$(VCTargetsPath)\\Microsoft.Cpp.targets" />')
    w('</Project>')
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    open(out_path, 'w', encoding='utf-8', newline='\r\n').write('\n'.join(L) + '\n')
    return {'name': projname, 'dir': os.path.relpath(projdir, os.path.dirname(os.path.abspath(vcproj_out_root))).replace('\\', '/') if False else '', 'type': ptype,
            'ncompile': len(groups['ClCompile']), 'nfiles': sum(len(v) for v in groups.values()), 'skipped': skipped, 'missing': missing,
            'projdir': projdir}


CHAIN = [
    ('MfcExLib', 'MfcExLib/MfcExLib.vcproj', '49AB9727-9DEB-4B3E-889D-67A8810EB14C', []),
    ('EngineLib', 'enginelib/enginelib.vcproj', '1B7E9F95-3027-4194-BCA6-DE1D940C12E9', ['MfcExLib']),
    ('NetClientLib', 'netclientLib/netclientLib.vcproj', 'B0D7D4D5-5245-463D-8F76-9822AC752E71', ['MfcExLib']),
    ('EngineUILib', 'EngineUILib/EngineUILib.vcproj', '06500F3B-6B55-42FC-B009-4E525C25B404', ['MfcExLib', 'EngineLib']),
    ('EngineSoundLib', 'EngineSoundLib/EngineSoundLib.vcproj', 'DD642AD2-FD38-4171-9432-3EFE08EC7CAD', ['MfcExLib', 'EngineLib']),
    ('RanClientUILib', 'RanClientUILib/RanClientUILib.vcproj', '393C882A-748C-4AB7-809D-7B437FBB7AF3', ['MfcExLib', 'EngineUILib', 'EngineLib']),
    ('RanClientLib', 'RanClientLib/RanClientLib.vcproj', '36F1AF73-B733-41ED-9DC2-F35DA5A1D073', ['MfcExLib', 'RanClientUILib', 'EngineLib', 'NetClientLib']),
    ('BugTrap', 'BugTrap/BugTrap.vcproj', 'E8CF1ADA-264A-4127-86C2-FD7057D3792C', ['MfcExLib']),
    ('Basic', 'Basic/Basic.vcproj', '6FAC775F-87A3-4C20-9EE6-4713C2C9A6E9',
     ['MfcExLib', 'EngineLib', 'NetClientLib', 'RanClientLib', 'EngineUILib', 'EngineSoundLib', 'BugTrap', 'RanClientUILib']),
]

vcproj_out_root = None


def main():
    global vcproj_out_root
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', default='/home/user/.cache/ep3/src/x')
    ap.add_argument('--out', default='/home/user/ci2/build')
    ap.add_argument('--only', default='')
    args = ap.parse_args()
    vcproj_out_root = args.out
    only = [x for x in args.only.split(',') if x]

    excludes = load_excludes()
    copymap = {}
    for name, rel, guid, deps in CHAIN:
        if only and name not in only:
            continue
        vc = os.path.join(args.src, rel)
        info = convert(vc, os.path.join(args.out, name + '.vcxproj'), guid, name_override=name,
                       excludes=excludes.get(name, []))
        subdir = os.path.relpath(info['projdir'], args.src).replace(os.sep, '/')
        copymap[name + '.vcxproj'] = subdir
        print('%-16s type=%s compile=%4d skipped=%d missing=%s -> %s\\%s.vcxproj' %
              (name, info['type'], info['ncompile'], info['skipped'], (','.join(info['missing']) or '-'), subdir, name))

    sln = ['Microsoft Visual Studio Solution File, Format Version 12.00',
           '# Visual Studio Version 17',
           'VisualStudioVersion = 17.0.31903.59',
           'MinimumVisualStudioVersion = 10.0.40219.1']
    gd = {n: g for n, r, g, d in CHAIN}
    for name, rel, guid, deps in CHAIN:
        if only and name not in only:
            continue
        path = (copymap[name + '.vcxproj'] + '/' + name + '.vcxproj').replace('/', '\\')
        sln.append('Project("{8BC9CEB8-8B4A-11D0-8D11-00A0C91BC942}") = "%s", "%s", "{%s}"' % (name, path, guid))
        if deps:
            sln.append('\tProjectSection(ProjectDependencies) = postProject')
            for d in deps:
                sln.append('\t\t{%s} = {%s}' % (gd[d], gd[d]))
            sln.append('\tEndProjectSection')
        sln.append('EndProject')
    sln += ['Global',
            '\tGlobalSection(SolutionConfigurationPlatforms) = preSolution',
            '\t\tRelease|Win32 = Release|Win32', '\tEndGlobalSection',
            '\tGlobalSection(ProjectConfigurationPlatforms) = postSolution']
    for name, rel, guid, deps in CHAIN:
        if only and name not in only:
            continue
        sln.append('\t\t{%s}.Release|Win32.ActiveCfg = Release|Win32' % guid)
        sln.append('\t\t{%s}.Release|Win32.Build.0 = Release|Win32' % guid)
    sln += ['\tEndGlobalSection', 'EndGlobal', '']
    open(os.path.join(args.out, 'ep3client.sln'), 'w', encoding='utf-8', newline='\r\n').write('\n'.join(sln))
    json.dump(copymap, open(os.path.join(args.out, 'copymap.json'), 'w'), indent=1)
    print('solution ->', os.path.join(args.out, 'ep3client.sln'))


if __name__ == '__main__':
    main()
