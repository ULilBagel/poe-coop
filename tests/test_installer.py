"""Run with python3 tests/test_installer.py on Linux. pwsh adds Windows script checks."""
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import unittest
from zipfile import ZipFile


SCRIPTS = Path(__file__).resolve().parents[1] / 'scripts'
PLUGIN = Path('BepInEx/plugins/PoECoop/PoECoop.dll')
GAME = 'Pillars of Eternity'


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')


def game(path, binary='PillarsOfEternity.exe'):
    write(path / binary, '')
    write(path / 'PillarsOfEternity_Data/Managed/Assembly-CSharp.dll', '')
    return path


class Installer:
    windows = False

    def setUp(self):
        temp = TemporaryDirectory(prefix='PoE Test ')
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.package = self.home / 'PoECoop'
        self.steam = self.home / ('Programs/Steam' if self.windows else '.local/share/Steam')
        self.other = self.home / 'Library & Games'
        self.default = game(self.steam / 'steamapps/common' / GAME)
        self.custom = game(self.other / 'steamapps/common/Custom PoE')
        write(self.steam / 'steamapps/libraryfolders.vdf',
              f'"libraryfolders"\n{{\n  "0"\n  {{\n    "path"  "{self.other}"\n  }}\n}}\n')
        write(self.other / 'steamapps/appmanifest_291650.acf', '"installdir" "Custom PoE"\n')
        write(self.package / 'plugin/PoECoop.dll', 'new')
        for script in SCRIPTS.glob('*poecoop*'):
            shutil.copy(script, self.package)
        (self.package / 'bepinex').mkdir()
        for platform in ('win', 'linux'):
            with ZipFile(self.package / f'bepinex/BepInEx_{platform}_x64_5.4.23.6.zip', 'w') as archive:
                archive.writestr('BepInEx/core/BepInEx.dll', 'loader')
                archive.writestr('doorstop_config.ini', 'default')
                if platform == 'linux':
                    archive.writestr('run_bepinex.sh', '#!/bin/sh\npwd -P\n')

    def install(self, target=None, success=True, launch=False):
        env = dict(os.environ, HOME=str(self.home), GAME_DIR='', ProgramFiles=str(self.home / 'Programs'))
        env['ProgramFiles(x86)'] = env['ProgramFiles']
        if self.windows:
            # Execute the embedded body only. Never discover the machine's actual registry entries.
            script = self.package / 'install-poecoop.bat'
            env.update(POECOOP_ROOT=str(self.package), POECOOP_SCRIPT=str(script),
                       POECOOP_GAME=str(target or ''))
            command = ['pwsh', '-NoProfile', '-NonInteractive', '-Command',
                       'function Get-ItemProperty {}\n' + script.read_text().split('\n# POWERSHELL\n')[1]]
        else:
            command = ['sh', self.package / ('launch-poecoop.sh' if launch else 'install-poecoop.sh')]
            if target:
                command.append(target)
        result = subprocess.run(command, env=env, cwd=self.home, capture_output=True,
                                text=True, stdin=subprocess.DEVNULL, timeout=30)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def test_upgrade_existing_library(self):
        write(self.custom / PLUGIN, 'old')
        preserved = ['doorstop_config.ini', 'BepInEx/config/poecoop.cfg',
                     'BepInEx/plugins/Other.dll', 'SavedGames/test.savegame']
        for rel in preserved:
            write(self.custom / rel, 'keep')
        self.assertIn('Updating existing', self.install())
        self.assertFalse((self.default / 'BepInEx').exists())
        self.assertEqual((self.custom / PLUGIN).read_text(), 'new')
        self.assertIn('already up to date', self.install())
        backups = list((self.custom / '.poecoop-backups').glob('*/' + str(PLUGIN)))
        self.assertEqual([p.read_text() for p in backups], ['old'])
        for rel in preserved:
            self.assertEqual((self.custom / rel).read_text(), 'keep')

    def test_flat_plugin_and_duplicate(self):
        flat = self.custom / 'BepInEx/plugins/PoECoop.dll'
        write(flat, 'old')
        self.install()
        self.assertEqual(flat.read_text(), 'new')
        self.assertFalse((self.custom / PLUGIN).exists())
        write(self.custom / PLUGIN, 'duplicate')
        self.assertIn('multiple copies', self.install(success=False).lower())
        self.assertEqual((self.custom / PLUGIN).read_text(), 'duplicate')

    def test_ambiguous_and_explicit(self):
        for path in [self.default, self.custom]:
            write(path / PLUGIN, 'old')
        self.install(success=False)
        self.install(self.home / 'invalid', success=False)
        self.assertEqual((self.custom / PLUGIN).read_text(), 'old')
        self.install(self.custom)
        self.assertEqual((self.custom / PLUGIN).read_text(), 'new')
        self.assertEqual((self.default / PLUGIN).read_text(), 'old')

    def test_fresh_install(self):
        (self.custom / 'PillarsOfEternity.exe').unlink()
        self.install()
        self.assertEqual((self.default / PLUGIN).read_text(), 'new')
        self.assertFalse((self.default / '.poecoop-backups').exists())


    def test_linked_plugin(self):
        target = self.home / 'managed-by-another-tool'
        write(target, 'old')
        (self.custom / PLUGIN).parent.mkdir(parents=True)
        (self.custom / PLUGIN).symlink_to(target)
        self.install(success=False)
        self.assertEqual(target.read_text(), 'old')
        self.assertFalse((self.default / 'BepInEx').exists())

    def test_linked_non_plugin_file(self):
        target = self.home / 'linked-bepinex-target'
        write(target, 'outside')
        bepinex_dll = self.custom / 'BepInEx/core/BepInEx.dll'
        bepinex_dll.parent.mkdir(parents=True)
        bepinex_dll.symlink_to(target)
        output = self.install(self.custom, success=False)
        self.assertIn('symbolic link', output.lower())
        self.assertEqual(target.read_text(), 'outside')


class LinuxInstaller(Installer, unittest.TestCase):
    def test_native_launch_and_symlink(self):
        (self.custom / 'PillarsOfEternity.exe').rename(self.custom / 'PillarsOfEternity')
        write(self.custom / PLUGIN, 'old')
        alias = self.home / '.steam/steam'
        alias.parent.mkdir()
        alias.symlink_to(self.steam)
        self.install()
        self.assertIn(str(self.custom), self.install(launch=True))

    def test_launch_rejects_mistyped_game_dir(self):
        (self.custom / 'PillarsOfEternity.exe').rename(self.custom / 'PillarsOfEternity')
        self.install(self.custom)
        output = self.install(self.home / 'does-not-exist', success=False, launch=True)
        self.assertIn('not a pillars of eternity directory', output.lower())

    def test_updater_rejects_invalid_tag(self):
        env = dict(os.environ, HOME=str(self.home), GAME_DIR='')
        result = subprocess.run(
            ['sh', self.package / 'update-poecoop.sh', '--version', '../bad'],
            env=env, cwd=self.home, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=30
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('invalid release tag', (result.stdout + result.stderr).lower())


@unittest.skipUnless(shutil.which('pwsh'), 'PowerShell is optional')
class WindowsInstaller(Installer, unittest.TestCase):
    windows = True


if __name__ == '__main__':
    unittest.main()
