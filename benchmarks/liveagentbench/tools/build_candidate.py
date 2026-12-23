"""Build a signed benchmark candidate without installing or launching the daily app."""
import argparse
import fcntl
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

from core.run import ROOT, candidate_path, check_stop

REPO = ROOT.parents[1]


def reserve_slot(tmp):
    # Never replace an operator's selection, even if the file is malformed.
    with (tmp / 'candidate-slot').open('x') as marker:
        marker.write('candidate\n')


def verify(app, requirement):
    if app.resolve() != app or not app.is_dir():
        raise RuntimeError('invalid candidate bundle')
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '-R=' + requirement, app], check=True)
    lines = subprocess.check_output(['/usr/bin/codesign', '-dr-', app], stderr=subprocess.STDOUT, text=True).splitlines()
    if ('designated => ' + requirement).lower() not in [line.lower() for line in lines]:
        raise RuntimeError('unexpected designated requirement')


def publish(staged, target, requirement):
    # Both paths are on the same filesystem. Keep the old signed bundle until
    # the new one passes verification at its final path, even on interruption.
    verify(staged, requirement)
    previous = staged.parent / 'previous.app'
    if target.exists():
        verify(target, requirement)
        target.rename(previous)
    try:
        staged.rename(target)
        verify(target, requirement)
    except BaseException:
        if not staged.exists() and target.exists():
            target.rename(staged)
        if previous.exists():
            previous.rename(target)
        raise
    if previous.exists():
        print('Previous candidate retained at:', previous)


def build():
    target = candidate_path()
    target.parent.mkdir(mode=0o700, exist_ok=True)
    home = Path.home()
    signing = home / 'Library/Application Support/Glide/LocalSigning'
    cert = signing / 'identity.der'
    if signing.is_symlink() or not cert.is_file():
        raise RuntimeError('existing local signing identity required; see install-local.sh --setup')
    sign = [signing / 'LocalSign', home / 'Library/Keychains/login.keychain-db', cert]
    subprocess.run([*sign, 'check'], check=True)
    subprocess.run(['/usr/bin/openssl', 'x509', '-inform', 'DER', '-in', cert, '-checkend', '0', '-noout'], check=True)
    pin = hashlib.sha1(cert.read_bytes()).hexdigest()
    requirement = f'identifier "dev.glide.macos.local" and certificate leaf = H"{pin}"'
    if target.exists():
        verify(target, requirement)
    stage = Path(tempfile.mkdtemp(prefix='.staging-', dir=target.parent))
    app = stage / 'Glide.app'
    env = {k: v for k, v in os.environ.items() if k in ('HOME','USER','LOGNAME','TMPDIR','DEVELOPER_DIR')}
    env['PATH'] = '/usr/bin:/bin:/usr/sbin:/sbin'
    subprocess.run([REPO / 'build.sh', app], cwd=REPO, env=env, check=True)
    subprocess.run(['/usr/libexec/PlistBuddy', '-c', 'Set :CFBundleIdentifier dev.glide.macos.local',
                    '-c', 'Set :CFBundleDisplayName Glide', app / 'Contents/Info.plist'], check=True)
    subprocess.run([*sign, app], check=True)
    check_stop()
    if candidate_path() != target or subprocess.run(['/usr/bin/pgrep','-qx','Glide']).returncode != 1:
        raise RuntimeError('candidate path changed, Glide running or unable to verify idle state')
    publish(app, target, requirement)
    if not any(stage.iterdir()):
        stage.rmdir()
    print('Candidate:', target)
    print('LIVEAGENTBENCH_CERT_SHA1=' + pin)
    print('LIVEAGENTBENCH_APP_SHA256=' + hashlib.sha256((target / 'Contents/MacOS/Glide').read_bytes()).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--init', action='store_true', help='Reserve the default slot once in a new checkout')
    args = parser.parse_args()
    os.umask(0o077)
    tmp = ROOT / 'tmp'
    if tmp.is_symlink():
        raise RuntimeError('refusing linked benchmark tmp')
    tmp.mkdir(exist_ok=True)
    with os.fdopen(os.open(tmp / 'desktop.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), 'r+') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        check_stop()
        if args.init:
            reserve_slot(tmp)
        build()


if __name__ == '__main__':
    main()
