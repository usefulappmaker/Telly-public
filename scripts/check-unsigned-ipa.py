#!/usr/bin/env python3
"""Check Telly's unsigned tvOS release without extracting or printing secrets."""
import argparse
from pathlib import PurePosixPath
import plistlib
import re
import struct
import sys
import zipfile

APP_GROUP = 'group.com.example.Telly'
GROUPS_KEY = 'com.apple.security.application-groups'


def der_strings(data):
    """Every string in DER entitlements; any other kind of value is refused."""
    offset = 0
    while offset < len(data):
        tag, length = data[offset], data[offset + 1]
        offset += 2
        if length & 0x80:
            width = length & 0x7f
            length = int.from_bytes(data[offset:offset + width], 'big')
            offset += width
        body = data[offset:offset + length]
        offset += length
        if len(body) != length:
            raise ValueError('Truncated DER.')
        if tag == 0x0c:
            yield body.decode()
        elif tag & 0x20:  # constructed: a dictionary, pair or array
            yield from der_strings(body)
        elif tag != 0x02:  # the format's version number
            raise ValueError('Unexpected DER value.')


def requests_only_app_group(signature):
    """True for an ad-hoc code signature whose entitlements are the public App Group and nothing else."""
    magic, length, count = struct.unpack_from('>III', signature)
    if magic != 0xfade0cc0 or length > len(signature):
        return False
    directory = requested = False
    for index in range(count):
        start = struct.unpack_from('>I', signature, 16 + 8 * index)[0]
        kind, size = struct.unpack_from('>II', signature, start)
        if size < 8 or start + size > length:
            return False
        body = signature[start + 8:start + size]
        if kind == 0xfade0c02:  # code directory: flags must say ad-hoc
            if not struct.unpack_from('>I', body, 4)[0] & 2:
                return False
            directory = True
        elif kind == 0xfade7171:  # entitlements, XML
            if plistlib.loads(body) != {GROUPS_KEY: [APP_GROUP]}:
                return False
            requested = True
        elif kind == 0xfade7172:  # the same entitlements, DER
            if list(der_strings(body)) != [GROUPS_KEY, APP_GROUP]:
                return False
        elif kind == 0xfade0b01:  # CMS wrapper: a certificate signature unless empty
            if body:
                return False
        elif kind != 0xfade0c01:  # requirements
            return False
    return directory and requested


def inspect(path):
    failures = []
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        apps = {name.split('/')[1] for name in names if name.startswith('Payload/') and len(name.split('/')) >= 3 and name.split('/')[1].endswith('.app')}
        if len(apps) != 1:
            return ['Expected exactly one app beneath Payload/.']
        prefix = 'Payload/' + next(iter(apps)) + '/'
        for item in archive.infolist():
            name = item.filename
            parts = PurePosixPath(name).parts
            if name.startswith('/') or '..' in parts:
                failures.append('Unsafe archive path.')
            if '_CodeSignature' in parts or name.endswith(('.mobileprovision', '.provisionprofile', '.p12', '.pfx', '.pem', '.key', '.dSYM')) or '__MACOSX' in parts or any(part.startswith('._') or part == '.DS_Store' for part in parts):
                failures.append('Signing material or platform metadata present.')
            data = archive.read(item)
            patterns = [rb'/(?:Users|home)/[A-Za-z0-9_.-]+/',
                        rb'-----BEGIN (?:RSA |EC |ENCRYPTED )?PRIVATE KEY-----[ \t\r\n]+[A-Za-z0-9+/]{32,}',
                        rb'Apple Development:', rb'iPhone Developer:']
            if any(re.search(pattern, data) for pattern in patterns):
                failures.append('Personal path, private key or developer identity marker present.')
        info = plistlib.loads(archive.read(prefix + 'Info.plist'))
        if info.get('CFBundleSupportedPlatforms') != ['AppleTVOS']:
            failures.append('App is not built for physical tvOS devices.')
        if info.get('CFBundleIdentifier') != 'com.example.Telly':
            failures.append('App does not have the public template bundle identifier.')
        extension_prefix = prefix + 'PlugIns/TellyTopShelf.appex/'
        expected = [(prefix, 'com.example.Telly'), (extension_prefix, 'com.example.Telly.TopShelf')]
        for bundle_prefix, identifier in expected:
            bundle_info = plistlib.loads(archive.read(bundle_prefix + 'Info.plist'))
            if bundle_info.get('CFBundleIdentifier') != identifier:
                failures.append('Unexpected app or Top Shelf bundle identifier.')
            if bundle_info.get('CFBundleSupportedPlatforms') != ['AppleTVOS']:
                failures.append('App or Top Shelf extension is not physical tvOS.')
            if (bundle_info.get('CFBundleShortVersionString'), bundle_info.get('CFBundleVersion')) != (info.get('CFBundleShortVersionString'), info.get('CFBundleVersion')):
                failures.append('App and Top Shelf version/build do not match.')
            if 'TEST' in bundle_info.get('CFBundleDisplayName', '').upper():
                failures.append('TEST display branding remains in public app.')
            data = archive.read(bundle_prefix + bundle_info['CFBundleExecutable'])
            if data[:4] != b'\xcf\xfa\xed\xfe' or len(data) < 32:
                failures.append('Expected a 64-bit little-endian device executable.')
                continue
            if struct.unpack_from('<I', data, 4)[0] != 0x0100000c:
                failures.append('Expected arm64 architecture.')
            offset = 32
            signatures = []
            for _ in range(struct.unpack_from('<I', data, 16)[0]):
                command, size = struct.unpack_from('<II', data, offset)
                if size < 8 or offset + size > len(data):
                    failures.append('Invalid executable load command.')
                    break
                if command == 0x1d:
                    start, length = struct.unpack_from('<II', data, offset + 8)
                    signatures.append(data[start:start + length])
                if command == 0x2c and struct.unpack_from('<I', data, offset + 16)[0] != 0:
                    failures.append('Executable is encrypted.')
                offset += size
            try:
                accepted = len(signatures) == 1 and requests_only_app_group(signatures[0])
            except Exception:  # any malformed signature fails
                accepted = False
            if not accepted:
                failures.append('App or Top Shelf executable must carry only an ad-hoc request for the public App Group.')
        if info.get('CFBundleDisplayName') != 'Telly':
            failures.append('Expected the public Telly display name.')
        schemes = [scheme for kind in info.get('CFBundleURLTypes', []) for scheme in kind.get('CFBundleURLSchemes', [])]
        if schemes != ['telly']:
            failures.append('Expected the public live-channel URL scheme.')
        extension = plistlib.loads(archive.read(extension_prefix + 'Info.plist'))
        if extension.get('NSExtension', {}).get('NSExtensionPointIdentifier') != 'com.apple.tv-top-shelf':
            failures.append('Expected the Top Shelf extension point.')
        if archive.testzip() is not None:
            failures.append('Archive integrity check failed.')
    return sorted(set(failures))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa')
    args = parser.parse_args()
    try:
        failures = inspect(args.ipa)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, struct.error):
        failures = ['Archive is missing required data or is malformed.']
    for failure in failures:
        print('FAIL: ' + failure)
    if failures:
        return 1
    print('PASS: matching public Telly app + Top Shelf; arm64 tvOS; ad-hoc App Group request only; no certificate/profile or detected personal-path/private-key markers. This is not an exhaustive privacy audit.')
    return 0


if __name__ == '__main__':
    sys.exit(main())

