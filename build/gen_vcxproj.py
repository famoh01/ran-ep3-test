#!/usr/bin/env python3
"""vcproj (VS2003/v7.10) -> vcxproj (VS2022/v143) converter for the RAN EP7 client.

Only one configuration is emitted: Release|Win32, taken from the source project's
"Release|Win32" configuration (the source readme says: build Release only).

Paths are emitted absolute under --srcroot because the source tree is extracted to
a fixed location on the Windows runner (C:\\src\\ep7) and the generated project
files live in the git repo somewhere else entirely.
"""
import argparse, os, re, sys, uuid
import xml.etree.ElementTree as ET

CFG_SRC = 'Release|Win32'
CFG_OUT = 'Release|Win32'

# vcproj enum -> vcxproj
MFC = {'0': 'false', '1': 'Static', '2': 'Dynamic'}
CHARSET = {'0': 'NotSet', '1': 'MultiByte', '2': 'Unicode'}
RT = {'0': 'MultiThreaded', '1': 'MultiThreadedDebug',
      '2': 'MultiThreadedDLL', '3': 'MultiThreadedDebugDLL'}
OPT = {'0': 'Disabled', '1': 'MinSpace', '2': 'MaxSpeed', '3': 'Full'}
SUBSYS = {'0': 'NotSet', '1': 'Windows', '2': 'Console', '3': 'Native'}

EXTRA_DEFINES = ['_CRT_SECURE_NO_WARNINGS', '_CRT_NONSTDC_NO_DEPRECATE',
                 '_WINSOCK_DEPRECATED_NO_WARNINGS', '_CRT_SECURE_NO_DEPRECATE',
                 'NOMINMAX', '_HAS_ITERATOR_DEBUGGING=0', 'BOOST_ALL_NO_LIB',
                 'BOOST_ALLOW_DEPRECATED_HEADERS', 'BOOST_BIND_GLOBAL_PLACEHOLDERS',
                 'WIN32_LEAN_AND_MEAN', '_SCL_SECURE_NO_WARNINGS',
                 'TBB_USE_EXCEPTIONS=0', '_SILENCE_ALL_CXX17_DEPRECATION_WARNINGS']
DISABLE_WARN = ['4996', '4267', '4244', '4305', '4311', '4312', '4800', '4100',
                '4700', '4701', '4702', '4703', '4706', '4211', '4355', '4018',
                '4623', '4625', '4626', '4571', '4838', '4456', '4457', '4458',
                '4459', '4189', '4127', '4297', '4334', '4995']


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
    toolroot = c.find('Tools')
    if toolroot is not None:
        cand += list(toolroot)
    cand += c.findall('Tool')
    for t in cand:
        if t.get('Name'):
            out[t.get('Name')] = t
    return out


AUTHOR_DIRS = ['D:\\smtm', 'C:\\smtm', 'D:\\Ran', 'C:\\Ran']


def sub(v, srcroot, base):
    """rewrite $(SolutionDir)/$(ProjectDir), remap author paths, absolutise relatives"""
    if not v:
        return ''
    parts = []
    for piece in re.split(r'[;]', v):
        p = piece.strip().strip('"')
        if not p:
            continue
        p = p.replace('$(SolutionDir)', srcroot).replace('$(ConfigurationName)', 'Release')
        p = p.replace('$(ProjectDir)', base)
        for a in AUTHOR_DIRS:
            if p.lower().startswith(a.lower()):
                p = srcroot + p[len(a):]
        if not (p.startswith('$(') or re.match(r'^[A-Za-z]:', p)):
            p = os.path.normpath(os.path.join(base, p))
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


def xml_escape(s):
    return (s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
             .replace('"', '&quot;'))


def convert(vcproj, out_path, srcroot, guid, extra_defines, extra_libdirs,
            extra_incs, extra_deps, name_override=None, args_src=None):
    root = load(vcproj)
    projname = name_override or root.get('Name')
    projrel = os.path.relpath(os.path.dirname(os.path.abspath(vcproj)), os.path.abspath(args_src))
    projdir = os.path.normpath(os.path.join(srcroot, projrel))
    c = cfg_of(root)
    if c is None:
        raise SystemExit('no config %s in %s' % (CFG_SRC, vcproj))
    ptype = c.get('ConfigurationType')
    mfc = MFC.get(c.get('UseOfMFC') or '0', 'false')
    charset = CHARSET.get(c.get('CharacterSet') or '1', 'MultiByte')
    t = tools_of(c)
    cc = t.get('VCCLCompilerTool')
    lk = t.get('VCLinkerTool')
    lx = t.get('VCLibrarianTool')

    def a(tool, key, default=''):
        return (tool.get(key) if tool is not None and tool.get(key) is not None else default)

    incs = [x for x in [sub(a(cc, 'AdditionalIncludeDirectories'), srcroot, projdir)] if x]
    incs += [x for x in extra_incs if x]
    incs.append(srcroot + '\\=DX_Include')
    incs.append(srcroot + '\\=Include')
    incs.append(srcroot + '\\=ZLIB')
    incs.append(srcroot + '\\=boost')
    incs.append(srcroot + '\\=TbbLib\\include')
    incs.append(srcroot + '\\=Vorbislib')

    defs = [d for d in a(cc, 'PreprocessorDefinitions').split(';') if d.strip()]
    if mfc == 'Dynamic' and '_AFXDLL' not in defs:
        defs.append('_AFXDLL')
    defs += extra_defines

    # the VS2003 projects saved with UsePrecompiledHeader="3"; rather than fight the
    # PCH mechanics we force-include the project's own precompiled header in every TU
    stdafx = None
    for cand in ('stdafx.h', 'StdAfx.h', 'stdafx.hxx'):
        for f in os.listdir(os.path.dirname(vcproj)):
            if f.lower() == cand.lower():
                stdafx = os.path.join(projdir, f).replace('/', '\\')
                break
        if stdafx:
            break

    libdirs = [x for x in [sub(a(lk, 'AdditionalLibraryDirectories'), srcroot, projdir)] if x]
    libdirs += [srcroot + '\\_bin\\Release']
    libdirs += [x for x in extra_libdirs if x]

    deps = []
    for d in a(lk, 'AdditionalDependencies').split():
        d = d.strip().strip('"')
        if not d:
            continue
        if ('/' in d or '\\' in d or d.lower().endswith('.lib')) and ('.' in d):
            if '/' in d or '\\' in d:
                d = sub(d, srcroot, projdir)
        deps.append(d)
    deps += extra_deps

    files = []
    excluded = set()
    froot = root.find('Files')
    if froot is not None:
        collect_files(froot, files, excluded)

    # ---- write vcxproj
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
    outfile = a(lk, 'OutputFile') or a(lx, 'OutputFile')
    targetname = ''
    if outfile:
        of = outfile.replace('$(SolutionDir)', srcroot).replace('$(ProjectDir)', projdir)
        of = of.replace('$(OutDir)', srcroot + '\\_bin\\Release')
        targetname = os.path.splitext(re.split(r'[\\/]', of.strip())[-1])[0]
    w('  <PropertyGroup>')
    if targetname:
        w('    <TargetName>%s</TargetName>' % targetname)
    w('    <OutDir>%s\\_bin\\$(Configuration)\\</OutDir>' % srcroot)
    w('    <IntDir>%s\\_obj\\%s\\$(Configuration)\\</IntDir>' % (srcroot, projname))
    w('    <LinkIncremental>false</LinkIncremental>')
    w('    <GenerateManifest>true</GenerateManifest>')
    w('  </PropertyGroup>')
    w('  <ItemDefinitionGroup Condition="\'$(Configuration)|$(Platform)\'==\'%s\'">' % CFG_OUT)
    w('    <ClCompile>')
    w('      <AdditionalIncludeDirectories>%s;%%(AdditionalIncludeDirectories)</AdditionalIncludeDirectories>'
      % xml_escape(';'.join(dict.fromkeys(incs))))
    w('      <PreprocessorDefinitions>%s;%%(PreprocessorDefinitions)</PreprocessorDefinitions>'
      % xml_escape(';'.join(dict.fromkeys(defs))))
    w('      <RuntimeLibrary>%s</RuntimeLibrary>' % RT.get(a(cc, 'RuntimeLibrary', '2'), 'MultiThreadedDLL'))
    w('      <Optimization>%s</Optimization>' % OPT.get(a(cc, 'Optimization', '2'), 'MaxSpeed'))
    w('      <InlineFunctionExpansion>AnySuitable</InlineFunctionExpansion>')
    w('      <IntrinsicFunctions>true</IntrinsicFunctions>')
    w('      <FavorSizeOrSpeed>Speed</FavorSizeOrSpeed>')
    w('      <LanguageStandard>stdcpp14</LanguageStandard>')
    w('      <MultiProcessorCompilation>true</MultiProcessorCompilation>')
    w('      <MinimalRebuild>false</MinimalRebuild>')
    w('      <ExceptionHandling>Sync</ExceptionHandling>')
    w('      <RuntimeTypeInfo>true</RuntimeTypeInfo>')
    w('      <WarningLevel>Level1</WarningLevel>')
    w('      <DisableSpecificWarnings>%s;%%(DisableSpecificWarnings)</DisableSpecificWarnings>'
      % ';'.join(DISABLE_WARN))
    w('      <TreatWarningAsError>false</TreatWarningAsError>')
    w('      <PrecompiledHeader>NotUsing</PrecompiledHeader>')
    if stdafx:
        w('      <ForcedIncludeFiles>%s;%%(ForcedIncludeFiles)</ForcedIncludeFiles>' % stdafx.replace('/', '\\'))
    pch = a(cc, 'PrecompiledHeaderThrough', 'stdafx.h')
    if pch:
        w('      <PrecompiledHeaderFile>%s</PrecompiledHeaderFile>' % pch)
    extra = a(cc, 'AdditionalOptions')
    if extra:
        w('      <AdditionalOptions>%s %%(AdditionalOptions)</AdditionalOptions>' % xml_escape(extra))
    w('      <SDLCheck>false</SDLCheck>')
    w('      <ConformanceMode>false</ConformanceMode>')
    w('      <DebugInformationFormat>ProgramDatabase</DebugInformationFormat>')
    w('      <ObjectFileName>$(IntDir)%(RelativeDir)</ObjectFileName>')
    w('    </ClCompile>')
    w('    <Link>')
    w('      <SubSystem>%s</SubSystem>' % SUBSYS.get(a(lk, 'SubSystem', '1'), 'Windows'))
    w('      <GenerateDebugInformation>true</GenerateDebugInformation>')
    w('      <AdditionalDependencies>%s;%%(AdditionalDependencies)</AdditionalDependencies>'
      % xml_escape(';'.join(dict.fromkeys(deps))))
    w('      <AdditionalLibraryDirectories>%s;%%(AdditionalLibraryDirectories)</AdditionalLibraryDirectories>'
      % xml_escape(';'.join(dict.fromkeys(libdirs))))
    ign = a(lk, 'IgnoreSpecificDefaultLibraries')
    if ign:
        w('      <IgnoreSpecificDefaultLibraries>%s;%%(IgnoreSpecificDefaultLibraries)</IgnoreSpecificDefaultLibraries>' % xml_escape(ign))
    if a(lk, 'ModuleDefinitionFile'):
        w('      <ModuleDefinitionFile>%s</ModuleDefinitionFile>' % sub(a(lk, 'ModuleDefinitionFile'), srcroot, projdir).split(';')[0])
    w('      <LargeAddressAware>true</LargeAddressAware>')
    w('      <OptimizeReferences>true</OptimizeReferences>')
    w('      <EnableCOMDATFolding>true</EnableCOMDATFolding>')
    w('    </Link>')
    w('    <Lib>')
    w('      <AdditionalDependencies>%s;%%(AdditionalDependencies)</AdditionalDependencies>'
      % xml_escape(';'.join(dict.fromkeys(deps))))
    w('    </Lib>')
    w('    <ResourceCompile>')
    w('      <PreprocessorDefinitions>%s;%%(PreprocessorDefinitions)</PreprocessorDefinitions>'
      % xml_escape(';'.join(dict.fromkeys(defs))))
    w('      <AdditionalIncludeDirectories>%s;%%(AdditionalIncludeDirectories)</AdditionalIncludeDirectories>'
      % xml_escape(';'.join(dict.fromkeys(incs))))
    w('    </ResourceCompile>')
    w('  </ItemDefinitionGroup>')

    groups = {'ClCompile': [], 'ClInclude': [], 'ResourceCompile': [], 'None': [], 'Image': [], 'Text': []}
    for rel, per in files:
        if rel in excluded:
            continue
        full = os.path.normpath(os.path.join(srcroot, rel.replace('\\', '/'))).replace('/', '\\')
        ext = os.path.splitext(rel)[1].lower()
        tag = 'None'
        if ext in ('.cpp', '.c', '.cxx'):
            tag = 'ClCompile'
        elif ext in ('.h', '.hpp', '.inl', '.ipp'):
            tag = 'ClInclude'
        elif ext == '.rc':
            tag = 'ResourceCompile'
        elif ext in ('.png', '.bmp', '.ico', '.jpg', '.dds', '.tga'):
            tag = 'Image'
        elif ext in ('.txt', '.ini', '.xml', '.cfg'):
            tag = 'Text'
        groups[tag].append((full, per, ext))

    for tag in ('ClCompile', 'ClInclude', 'ResourceCompile', 'Image', 'Text', 'None'):
        items = groups[tag]
        if not items:
            continue
        w('  <ItemGroup>')
        for full, per, ext in items:
            if tag == 'ClCompile':
                note = ''
                if per is not None:
                    pchf = per.get('UsePrecompiledHeader')
                    if pchf == '1':
                        note = '<PrecompiledHeader>Use</PrecompiledHeader><PrecompiledHeaderFile>%s</PrecompiledHeaderFile>' % a(cc, 'PrecompiledHeaderThrough', 'stdafx.h')
                    elif pchf == '0':
                        note = '<PrecompiledHeader>NotUsing</PrecompiledHeader>'
                if ext == '.c':
                    note += '<CompileAs>CompileAsC</CompileAs>'
                if note:
                    w('    <ClCompile Include="%s">%s</ClCompile>' % (full, note))
                else:
                    w('    <ClCompile Include="%s" />' % full)
            else:
                w('    <%s Include="%s" />' % (tag, full))
        w('  </ItemGroup>')

    w('  <Import Project="$(VCTargetsPath)\\Microsoft.Cpp.targets" />')
    w('</Project>')
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    open(out_path, 'w', encoding='utf-8', newline='\r\n').write('\n'.join(L) + '\n')
    return {'name': projname, 'type': ptype,
            'nfiles': sum(len(v) for v in groups.values()),
            'ncompile': len(groups['ClCompile']), 'defines': defs, 'incs': incs,
            'deps': deps, 'out': out_path}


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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', default='/home/user/.cache/ep3/src/x')
    ap.add_argument('--out', default='/home/user/ci2/build')
    ap.add_argument('--srcroot', default=r'C:\src\ep7')
    ap.add_argument('--only', default='')
    args = ap.parse_args()
    srcroot = args.srcroot

    extra_libdirs = [srcroot + '\\=Library', srcroot + '\\=DX_Lib\\x86',
                     srcroot + '\\=ZLIB', srcroot + '\\=TbbLib\\lib',
                     srcroot + '\\=boost\\lib', srcroot + '\\=Include']
    only = [x for x in args.only.split(',') if x]
    infos = []
    for name, rel, guid, deps in CHAIN:
        if only and name not in only:
            continue
        vc = os.path.join(args.src, rel)
        out = os.path.join(args.out, name + '.vcxproj')
        info = convert(vc, out, srcroot, guid, EXTRA_DEFINES, extra_libdirs, [], [],
                       name_override=name, args_src=args.src)
        info['guid'] = guid
        info['deps'] = deps
        infos.append(info)
        print('%-16s type=%s files=%4d compile=%4d -> %s' %
              (name, info['type'], info['nfiles'], info['ncompile'], out))

    # solution
    sln = ['Microsoft Visual Studio Solution File, Format Version 12.00',
           '# Visual Studio Version 17',
           'VisualStudioVersion = 17.0.31903.59',
           'MinimumVisualStudioVersion = 10.0.40219.1']
    for name, rel, guid, deps in CHAIN:
        if only and name not in only:
            continue
        sln.append('Project("{8BC9CEB8-8B4A-11D0-8D11-00A0C91BC942}") = "%s", "%s.vcxproj", "{%s}"' % (name, name, guid))
        if deps:
            sln.append('\tProjectSection(ProjectDependencies) = postProject')
            gd = {n: g for n, r, g, d in CHAIN}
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
    print('solution ->', os.path.join(args.out, 'ep3client.sln'))


if __name__ == '__main__':
    main()
