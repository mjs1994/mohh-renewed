"""iPhone and iPad: an Xcode project and an unsigned .ipa. Only a Mac with Xcode can finish it.

The engine writes the Xcode project. Its own signing step needs a paid team, so it is given an `xcodebuild` that does nothing, and the
app is then built here without a signature. The player signs it: with a sideloading program, or by opening the project in Xcode."""
import json, os, plistlib, re, shutil, subprocess, sys, zipfile
from pathlib import Path

NAME = 'medal-of-honor-heroes-renewed'
ICONS = {'iphone_120x120': 120, 'iphone_180x180': 180, 'ipad_76x76': 76, 'ipad_152x152': 152, 'ipad_167x167': 167, 'app_store_1024x1024': 1024, 'spotlight_40x40': 40, 'spotlight_80x80': 80}
LOCAL_NETWORK = 'Finds and joins matches on your own network.'


def problem():
    """What this computer lacks, or nothing."""
    if sys.platform != 'darwin': return 'iOS can only be built on a Mac: Apple gives its Xcode to no other system.'
    try: found = subprocess.run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired): found = None
    if found is None or found.returncode or not found.stdout.strip():
        return 'iOS needs Xcode from the App Store, opened once so that it installs its iOS parts. Then:  sudo xcode-select -s /Applications/Xcode.app'
    if subprocess.run(['xcodebuild', '-version'], capture_output=True, timeout=120).returncode: return 'Xcode is not ready: open it once and accept its licence.'
    return ''


def make_icons(project):
    from PIL import Image
    folder = project/'platform/artwork/generated/ios'; folder.mkdir(parents=True, exist_ok=True)
    picture = Image.open(project/'platform/artwork/application.png').convert('RGBA')
    ground = Image.new('RGBA', picture.size, (24, 24, 22, 255)); ground.alpha_composite(picture)   # Apple allows no transparency
    for size in set(ICONS.values()): ground.convert('RGB').resize((size, size), Image.LANCZOS).save(folder/f'{size}.png')


def options(template):
    made = {'custom_template/release': str(template).replace('\\', '/'), 'custom_template/debug': '', 'architectures/arm64': True,
            'application/app_store_team_id': 'NOTEAM0000', 'application/name': 'Heroes Renewed', 'application/info': 'Heroes Renewed',
            'application/identifier': 'org.heroes.fieldlab', 'application/short_version': '0.1.0', 'application/version': '1', 'application/signature': '????',
            'application/targeted_device_family': 2, 'application/code_sign_identity_debug': 'Apple Development', 'application/code_sign_identity_release': 'Apple Development',
            'application/export_method_release': 1, 'user_data/accessible_from_files_app': True,
            'orientation/portrait': False, 'orientation/portrait_flipped': False, 'orientation/landscape': True, 'orientation/landscape_flipped': True,
            'storyboard/use_launch_screen_storyboard': True,
            # Our own picture: left empty, the engine shows its logo while iOS starts the app.
            'storyboard/image_scale_mode': 2, 'storyboard/custom_image@2x': 'res://platform/artwork/vita-splash.png', 'storyboard/custom_image@3x': 'res://platform/artwork/vita-splash.png'}
    made.update({'icons/'+name: f'res://platform/artwork/generated/ios/{size}.png' for name, size in ICONS.items()})
    return made


def prepare_project(project):
    """In the private copy only: the engine asks for PVRTC on Apple's phones."""
    settings = project/'project.godot'; text = settings.read_text(encoding='utf8')
    for old, new in (('vram_compression/import_etc=true', 'vram_compression/import_pvrtc=true'), ('window/stretch/mode="2d"', 'window/handheld/orientation="sensor_landscape"')):   # both ways round
        if old not in text: raise RuntimeError('project.godot has changed: '+old)
        text = text.replace(old, old+'\n'+new, 1)
    settings.write_text(text, encoding='utf8')
    make_icons(project)


def idle_xcodebuild(folder, env):
    folder.mkdir(parents=True, exist_ok=True)
    tool = folder/'xcodebuild'; tool.write_text('#!/bin/sh\nexit 0\n'); tool.chmod(0o755)
    return {**env, 'PATH': str(folder)+os.pathsep+env['PATH']}


def finish_project(folder):
    """Leaves the team open and adds what iOS asks of a game that looks for matches on the local network."""
    listing = folder/(NAME+'.xcodeproj')/'project.pbxproj'
    text = listing.read_text(encoding='utf8')
    text, teams = re.subn(r'(DEVELOPMENT_TEAM = |DevelopmentTeam = )"?NOTEAM0000"?;', r'\1"";', text)
    text = text.replace('CODE_SIGN_STYLE = "Manual";', 'CODE_SIGN_STYLE = "Automatic";')
    text = re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 12.0;', text)
    if not teams or 'NOTEAM0000' in text: raise RuntimeError('Unexpected Xcode project')
    listing.write_text(text, encoding='utf8')
    info = folder/NAME/(NAME+'-Info.plist')
    values = plistlib.loads(info.read_bytes())
    values['NSLocalNetworkUsageDescription'] = LOCAL_NETWORK
    values['UIFileSharingEnabled'] = True   # the game's logs, in the Files app
    for key in ('UISupportedInterfaceOrientations', 'UISupportedInterfaceOrientations~ipad'): values[key] = ['UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']
    for key in ('NSCameraUsageDescription', 'NSPhotoLibraryUsageDescription', 'NSMicrophoneUsageDescription'):
        if not values.get(key): values[key] = 'Not used by this game.'
    info.write_bytes(plistlib.dumps(values))
    if not (folder/(NAME+'.pck')).is_file(): raise RuntimeError('The Xcode project has no game data')


def build_app(folder, work, run, log):
    run(['xcodebuild', '-project', folder/(NAME+'.xcodeproj'), '-scheme', NAME, '-configuration', 'Release', '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
         '-derivedDataPath', work, 'ARCHS=arm64', 'ONLY_ACTIVE_ARCH=NO', 'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=', 'build'], log, timeout=1800)
    apps = list((work/'Build/Products/Release-iphoneos').glob('*.app'))
    if len(apps) != 1: raise RuntimeError('Xcode made no app; see '+str(log))
    return apps[0]


def pack_ipa(app, target):
    with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
        for file in sorted(app.rglob('*')):
            if file.is_file():
                info = zipfile.ZipInfo.from_file(file, 'Payload/'+app.name+'/'+file.relative_to(app).as_posix()); info.compress_type = zipfile.ZIP_DEFLATED; info.create_system = 3
                info.external_attr = (0o100755 if file.name == app.stem else 0o100644) << 16
                with file.open('rb') as source, archive.open(info, 'w', force_zip64=True) as out: shutil.copyfileobj(source, out, 1 << 20)


def validate_ipa(path):
    with zipfile.ZipFile(path) as archive:
        if archive.testzip(): raise ValueError('Archive CRC failure')
        names = archive.namelist(); roots = {n.split('/')[1] for n in names if n.startswith('Payload/')}
        if len(roots) != 1: raise ValueError('Invalid IPA inventory')
        root = 'Payload/'+roots.pop()+'/'
        info = plistlib.loads(archive.read(root+'Info.plist'))
        with archive.open(root+info['CFBundleExecutable']) as program: magic = program.read(8)
        if magic != b'\xcf\xfa\xed\xfe\x0c\x00\x00\x01': raise ValueError('Not an arm64 iOS program')
        with archive.open(root+NAME+'.pck') as pack:
            if pack.read(4) != b'GDPC': raise ValueError('Missing game data')
        if 'NSLocalNetworkUsageDescription' not in info: raise ValueError('Missing network description')


def export(stage, project, preset_text, env, config, output, run, logs, project_only=False):
    prepare_project(project)
    (project/'export_presets.cfg').write_text(preset_text)
    folder = stage/'xcode'; folder.mkdir()
    text = run([config['editor'], '--path', project, '--no-window', '--audio-driver', 'Dummy', '--video-driver', 'GLES2', '--export', 'iOS', folder/(NAME+'.ipa')],
               logs/'package_ios.log', idle_xcodebuild(stage/'idle', env), timeout=900)
    if 'SCRIPT ERROR:' in text or not (folder/(NAME+'.xcodeproj')).is_dir(): raise RuntimeError('The engine made no Xcode project; see logs/package_ios.log')
    for rest in list(folder.glob('*.xcarchive'))+list(folder.glob('*.ipa')): shutil.rmtree(rest) if rest.is_dir() else rest.unlink()
    finish_project(folder)
    shutil.rmtree(output/'xcode', ignore_errors=True); output.mkdir(parents=True, exist_ok=True)
    if project_only: return shutil.copytree(folder, output/'xcode', symlinks=True)
    app = build_app(folder, stage/'derived', run, logs/'package_ios_xcode.log')
    ipa = stage/(NAME+'.ipa'); pack_ipa(app, ipa); validate_ipa(ipa)
    shutil.copy2(ipa, output/ipa.name); shutil.copytree(folder, output/'xcode', symlinks=True)
    return output/ipa.name
