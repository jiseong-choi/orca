"""Assemble a personal arm64 build using the exact signed upstream runtime."""
import hashlib, json, plistlib, re, shutil, struct, subprocess, sys
from pathlib import Path

def run(*args):
    subprocess.run(args,check=True)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def integrity(data, block=4194304):
    return dict(algorithm='SHA256',hash=sha(data),blockSize=block,
                blocks=[sha(data[i:i+block]) for i in range(0,max(len(data),1),block)])

def entry(p):
    if p.is_symlink():
        raise ValueError('Unexpected build output link')
    if p.is_dir():
        return {'files':{f.name:entry(f) for f in sorted(p.iterdir())}}
    data=p.read_bytes()
    return {'size':len(data),'unpacked':True,'integrity':integrity(data)}

def overlay_desktop_bundle(source, destination, entries, payload, updater_pattern):
    updates = 0
    for path in sorted(source.rglob('*')):
        if path.is_symlink():
            raise ValueError(f'Unexpected build output link: {path}')
        if not path.is_file() or path.suffix == '.map':
            continue
        relative = path.relative_to(source)
        parent = entries
        for part in relative.parts[:-1]:
            parent = parent.setdefault(part, {'files': {}})['files']
        previous = parent.get(path.name, {})
        data = path.read_bytes()
        unpacked = previous.get('unpacked') or (
            source.name == 'main'
            and relative.parts[0] == 'chunks'
            and (path.name.startswith('node-') or path.suffix != '.js')
        )
        if updater_pattern and path.suffix == '.js' and relative.parts[0] == 'chunks':
            data, count = updater_pattern.subn(
                b'getAutomaticUpdateMode:()=>"off",getAutomaticUpdates:()=>false,onBeforeQuitFailure:',
                data
            )
            updates += count
        metadata = {'size': len(data), 'integrity': integrity(data)}
        if unpacked:
            target = destination / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            metadata['unpacked'] = True
        else:
            metadata['offset'] = str(len(payload))
            payload.extend(data)
        parent[path.name] = metadata
    return updates

def pack(app,version,revision):
    run('codesign','--verify','--deep','--strict','-R=anchor apple generic and certificate leaf[subject.OU] = "6CX3WHS9HZ"',app)
    info=app/'Contents/Info.plist'
    props=plistlib.loads(info.read_bytes())
    if (props['CFBundleShortVersionString'],props['CFBundleIdentifier'])!=(version,'com.stablyai.orca'):
        raise ValueError('Not the requested Orca build')
    entitlements=app.parent/'entitlements.plist'
    entitlements.write_bytes(subprocess.check_output(['codesign','-d','--entitlements',':-',app],stderr=subprocess.DEVNULL))
    plistlib.loads(entitlements.read_bytes())
    res=app/'Contents/Resources'
    archive=res/'app.asar'
    data=archive.read_bytes()
    raw=data[16:16+struct.unpack_from('<I',data,12)[0]]
    if sha(raw)!=props['ElectronAsarIntegrity']['Resources/app.asar']['hash']:
        raise ValueError('Unexpected upstream header')
    header=json.loads(raw)
    payload=bytearray(data[8+struct.unpack_from('<I',data,4)[0]:])
    out=header['files']['out']['files']
    # Disable automatic updates in the rebuilt desktop bundle.
    updater_pattern=re.compile(
        rb'getAutomaticUpdateMode:\(\)=>[^,]{1,120},getAutomaticUpdates:\(\)=>[^,]{1,120},onBeforeQuitFailure:'
    )
    for component in ('main','preload'):
        build = Path('out') / component
        if not (build / 'index.js').is_file() and component == 'main':
            raise ValueError('Missing rebuilt desktop entry')
        if not build.is_dir():
            raise ValueError(f'Missing rebuilt {component}')
        updates = overlay_desktop_bundle(
            build, res/'app.asar.unpacked/out'/component, out[component]['files'], payload,
            updater_pattern if component == 'main' else None
        )
        if component == 'main' and updates != 1:
            raise ValueError('Unexpected updater in rebuilt bundle. Manual review required.')
    renderer=res/'app.asar.unpacked/out/renderer'
    build=Path('out/renderer')
    for name in ['index.html','popout.html','space.html']:
        shutil.copyfile(build/name,renderer/name)
    shutil.copytree(build/'assets',renderer/'assets',dirs_exist_ok=True,copy_function=shutil.copyfile)
    out['renderer']=entry(renderer)
    raw=json.dumps(header,separators=(',',':'),ensure_ascii=False).encode()
    padded=raw+b'\0'*(-len(raw)%4)
    archive.write_bytes(struct.pack('<IIII',4,len(padded)+8,len(padded)+4,len(raw))+padded+payload)
    props['ElectronAsarIntegrity']['Resources/app.asar']['hash']=sha(raw)
    props['OrcaCustomRevision']=revision
    props['CFBundleDisplayName']='Orca Custom'
    info.write_bytes(plistlib.dumps(props))
    run('codesign','--force','--sign','-','--entitlements',entitlements,app)
    run('codesign','--verify','--strict','--deep',app)

if __name__=='__main__':
    base=json.loads(Path('orca-custom/base.json').read_text())
    version=base['tag'][1:]
    work=Path(sys.argv[1]).resolve()
    work.mkdir(parents=True,exist_ok=True)
    asset='Orca-'+version+'-arm64-mac.zip'
    z=work/'official.zip'
    if not z.exists():
        run('curl','-fsSL','--retry','3','https://github.com/stablyai/orca/releases/download/'+base['tag']+'/'+asset,'-o',z)
    if sha(z.read_bytes())!=base['sha256']:
        raise ValueError('Release checksum mismatch')
    app=work/'Orca Custom.app'
    if app.exists():
        raise FileExistsError(app)
    run('ditto','-x','-k',z,work/'vendor')
    (work/'vendor/Orca.app').rename(app)
    pack(app,version,sys.argv[2])
