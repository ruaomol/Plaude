#!/usr/bin/env python3
"""Keep local build identity stable without installing a system trust anchor."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import secrets
import shlex
import ssl
import subprocess
import tempfile


def command(args, secret=''):
    result=subprocess.run(args,capture_output=True,text=True,timeout=30)
    if result.returncode:
        message=result.stderr.replace(secret,'[private]') if secret else result.stderr
        raise RuntimeError(Path(args[0]).name+': '+message.strip()[:1200])
    return result.stdout


def fingerprint(certificate):
    return hashlib.sha1(ssl.PEM_cert_to_DER_cert(certificate.read_text())).hexdigest().upper()


def initialize(folder):
    metadata=folder/'identity.json'
    keychain=folder/'Plaude.keychain-db'
    password_file=folder/'keychain-password';certificate=folder/'certificate.pem'
    if any(p.is_symlink() for p in [metadata,keychain,password_file,certificate]):
        raise ValueError('Signing inputs must not be links')
    if metadata.exists():
        data=json.loads(metadata.read_text())
        if not all(p.is_file() and not p.is_symlink() for p in [keychain,password_file,certificate]) or data['sha1']!=fingerprint(certificate):
            raise ValueError('Plaude signing identity changed; restore it instead of rotating permissions')
        return keychain,password_file.read_text(),data['sha1']
    if any(p.exists() for p in [keychain,password_file,certificate]):
        raise ValueError('Incomplete local signing identity; keep it for recovery')
    password=secrets.token_hex(32)
    password_file.write_text(password);password_file.chmod(0o600)
    search=shlex.split(command(['security','list-keychains','-d','user']))
    try:
        with tempfile.TemporaryDirectory(prefix='sign-',dir=folder) as scratch:
            scratch=Path(scratch);config=scratch/'certificate.conf'
            config.write_text('[req]\ndistinguished_name=dn\nx509_extensions=extensions\nprompt=no\n[dn]\nCN=Plaude Local Development\nO=Plaude Local\n[extensions]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n')
            command(['/usr/bin/openssl','req','-x509','-newkey','rsa:3072','-sha256','-nodes','-days','3650','-config',str(config),'-keyout',str(scratch/'key.pem'),'-out',str(certificate)])
            certificate.chmod(0o600)
            command(['/usr/bin/openssl','pkcs12','-export','-inkey',str(scratch/'key.pem'),'-in',str(certificate),'-out',str(scratch/'identity.p12'),'-passout','file:'+str(password_file)])
            command(['security','create-keychain','-p',password,str(keychain)],password)
            keychain.chmod(0o600)
            command(['security','unlock-keychain','-p',password,str(keychain)],password)
            command(['security','set-keychain-settings','-l','-u','-t','300',str(keychain)])
            command(['security','import',str(scratch/'identity.p12'),'-k',str(keychain),'-P',password,'-T','/usr/bin/codesign'],password)
            command(['security','set-key-partition-list','-S','apple-tool:,apple:,codesign:','-s','-k',password,str(keychain)],password)
        sha1=fingerprint(certificate)
        metadata.write_text(json.dumps(dict(version=1,sha1=sha1,identity='Plaude Local Development'),indent=2)+'\n');metadata.chmod(0o600)
        return keychain,password,sha1
    finally:
        command(['security','list-keychains','-d','user','-s',*search])
        if keychain.exists():command(['security','lock-keychain',str(keychain)])


def sign(app,folder,image=None):
    info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    if info.get('CFBundleIdentifier')!='app.plaude.community':
        raise ValueError('This signer only signs the Plaude application')
    if image is not None:
        if image.name != 'Plaude.dmg' or image.is_symlink() or not image.is_file():
            raise ValueError('Expected a Plaude disk image')
        command(['/usr/bin/codesign','--verify','--deep','--strict',str(app)])
    if folder.is_symlink():raise ValueError('Signing directory must not be a link')
    folder.mkdir(parents=True,exist_ok=True,mode=0o700);folder.chmod(0o700)
    with (folder/'signing.lock').open('a+b') as lock:
        os.chmod(lock.name,0o600);fcntl.flock(lock,fcntl.LOCK_EX)
        keychain,password,sha1=initialize(folder)
        try:
            command(['security','unlock-keychain','-p',password,str(keychain)],password)
            if image is not None:
                command(['/usr/bin/codesign','--force','--sign',sha1,'--keychain',str(keychain),
                         '--timestamp=none','--identifier',info['CFBundleIdentifier']+'.dmg',str(image)])
                command(['/usr/bin/codesign','--verify','--strict',str(image)])
                return
            helper=app/'Contents/Helpers/Cuet.app'
            if helper.exists():
                sender=info['CFBundleIdentifier']+'.cuet-notifications'
                helper_info=plistlib.loads((helper/'Contents/Info.plist').read_bytes())
                if helper.is_symlink() or helper_info.get('CFBundleIdentifier')!=sender:
                    raise ValueError('Unexpected Cuet notification sender identity')
                helper_requirement='designated => identifier "'+sender+'" and certificate leaf = H"'+sha1+'"'
                command(['/usr/bin/codesign','--force','--sign',sha1,'--keychain',str(keychain),
                         '--timestamp=none','--requirements','='+helper_requirement,str(helper)])
                command(['/usr/bin/codesign','--verify','--strict',str(helper)])
            requirement='designated => identifier "app.plaude.community" and certificate leaf = H"'+sha1+'"'
            command(['/usr/bin/codesign','--force','--sign',sha1,'--keychain',str(keychain),'--timestamp=none','--requirements','='+requirement,str(app)])
            command(['/usr/bin/codesign','--verify','--deep','--strict',str(app)])
            print('Signed Plaude with its fixed local certificate; private material stays outside the application')
        finally:command(['security','lock-keychain',str(keychain)])


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app',type=Path)
    identity=Path.home()/'Library/Application Support/Plaude Community/Signing'
    parser.add_argument('--state-dir',type=Path,default=identity)
    parser.add_argument('--image',type=Path,help='Sign the packaged disk image instead of the app')
    args=parser.parse_args()
    sign(args.app.resolve(strict=True),args.state_dir.absolute(),args.image)
