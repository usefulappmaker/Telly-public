"""The unsigned-IPA checker against small synthetic Mach-O signatures."""
import importlib.util
from pathlib import Path
import plistlib
import struct
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('unsigned_check', ROOT / 'scripts/check-unsigned-ipa.py')
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


def blob(magic, body):
    return struct.pack('>II', magic, 8 + len(body)) + body


def der(tag, body):
    return bytes([tag, len(body)]) + body


def signature(entitlements=None, flags=2, cms=b'', der_keys=None):
    """A SuperBlob shaped like codesign's: code directory, requirements, entitlements, CMS wrapper."""
    if entitlements is None:
        entitlements = {check.GROUPS_KEY: [check.APP_GROUP]}
    parts = [blob(0xfade0c02, struct.pack('>II', 0x20400, flags)), blob(0xfade0c01, struct.pack('>I', 0))]
    if entitlements:
        pairs = b''.join(der(0x30, der(0x0c, key.encode()) + der(0x30, b''.join(der(0x0c, value.encode()) for value in values)))
                         for key, values in (der_keys or entitlements).items())
        parts += [blob(0xfade7171, plistlib.dumps(entitlements)),
                  blob(0xfade7172, der(0x70, der(0x02, b'\x01') + der(0xb0, pairs)))]
    parts.append(blob(0xfade0b01, cms))
    start = 12 + 8 * len(parts)
    index = b''
    for slot, part in enumerate(parts):
        index += struct.pack('>II', slot, start)
        start += len(part)
    return struct.pack('>III', 0xfade0cc0, start, len(parts)) + index + b''.join(parts)


def executable(signed):
    commands = struct.pack('<IIII', 0x1d, 16, 48, len(signed)) if signed else b''
    header = struct.pack('<8I', 0xfeedfacf, 0x0100000c, 0, 2, 1 if signed else 0, len(commands), 0, 0)
    return header + commands + (signed or b'')


class UnsignedIPATests(unittest.TestCase):
    def failures(self, app, extension):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'synthetic.ipa'
            with zipfile.ZipFile(path, 'w') as archive:
                for prefix, identifier, signed in [('Payload/Telly.app/', 'com.example.Telly', app),
                                                   ('Payload/Telly.app/PlugIns/TellyTopShelf.appex/', 'com.example.Telly.TopShelf', extension)]:
                    archive.writestr(prefix + 'Info.plist', plistlib.dumps({
                        'CFBundleIdentifier': identifier, 'CFBundleExecutable': 'Binary', 'CFBundleDisplayName': 'Telly',
                        'CFBundleSupportedPlatforms': ['AppleTVOS'], 'CFBundleShortVersionString': '1', 'CFBundleVersion': '1',
                        'CFBundleURLTypes': [{'CFBundleURLSchemes': ['telly']}],
                        'NSExtension': {'NSExtensionPointIdentifier': 'com.apple.tv-top-shelf'}}))
                    archive.writestr(prefix + 'Binary', executable(signed))
            return check.inspect(path)

    def test_accepts_an_ad_hoc_app_group_request(self):
        self.assertEqual(self.failures(signature(), signature()), [])

    def test_rejects_anything_else(self):
        group = {check.GROUPS_KEY: [check.APP_GROUP]}
        keychain = {**group, 'keychain-access-groups': ['EXAMPLE123.com.example.Telly']}
        cases = {
            'no signature': None,
            'no entitlements': signature({}),
            'another group': signature({check.GROUPS_KEY: ['group.example.personal']}),
            'a second group': signature({check.GROUPS_KEY: [check.APP_GROUP, 'group.example.personal']}),
            'extra entitlement': signature(keychain),
            'extra DER entitlement': signature(group, der_keys=keychain),
            'certificate': signature(cms=b'synthetic certificate'),
            'not ad-hoc': signature(flags=0),
            'garbage': b'synthetic',
        }
        for name, bad in cases.items():
            for app, extension in [(bad, signature()), (signature(), bad)]:
                with self.subTest(name):
                    self.assertEqual(len(self.failures(app, extension)), 1)


if __name__ == '__main__':
    unittest.main()
