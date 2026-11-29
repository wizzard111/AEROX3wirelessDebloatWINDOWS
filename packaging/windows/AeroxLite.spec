# -*- mode: python ; coding: utf-8 -*-
# PyInstaller spec for the Windows build: a folder build\dist\AeroxLite (AeroxLite.exe + _internal).
# A folder starts much faster than a single file, which unpacks itself to %TEMP% on every start.
# Run from the repository root:
#   python -m PyInstaller --distpath build\dist --workpath build\work packaging\windows\AeroxLite.spec
import os

SRC = os.path.abspath(os.path.join(SPECPATH, '..', '..', 'src'))
# Standard-library parts the app never uses (smaller download, faster start, less memory).
EXCLUDES = ['unittest', 'pydoc', 'doctest', 'pdb', 'test', 'tkinter.test', 'idlelib', 'lib2to3',
            'distutils', 'setuptools', 'pip', 'ensurepip', 'venv', 'xmlrpc', 'sqlite3', 'curses',
            'turtle', 'turtledemo', 'PIL.ImageQt', 'numpy',
            # image formats / colour management the app never uses (the AVIF codec alone is ~7.5 MB)
            'PIL._avif', 'PIL.AvifImagePlugin', 'PIL._webp', 'PIL.WebPImagePlugin', 'PIL._imagingcms', 'PIL.ImageCms',
            # no network access: drops OpenSSL (~6 MB); hashlib falls back to its built-in hashes
            'ssl', '_ssl', '_hashlib',
            # never loaded at run time (checked in sys.modules after a full self-test): unicodedata
            # (1.1 MB, only for regex named escapes / IDNA), XML, sockets, mail/HTTP; shutil and zipfile
            # work without bz2/lzma
            'unicodedata', 'xml', 'pyexpat', '_elementtree', 'socket', '_socket', 'select', 'selectors',
            'email', 'http', 'urllib.request', 'ftplib', 'netrc', 'mimetypes',
            'bz2', '_bz2', 'lzma', '_lzma']

# Tcl encodings Windows can use as its ANSI / OEM code page; Tcl's UTF-8 and Unicode are built in.
KEEP_ENC = {'ascii', 'iso8859-1', 'cp437', 'cp737', 'cp775', 'cp850', 'cp852', 'cp855', 'cp857', 'cp860',
            'cp861', 'cp862', 'cp863', 'cp864', 'cp865', 'cp866', 'cp869', 'cp874', 'cp932', 'cp936',
            'cp949', 'cp950'} | {'cp125%d' % i for i in range(9)}
# Tcl/Tk files the app never uses: clock translations and time zones, demo images, test and HTTP packages.
DROP = ('_tcl_data/tzdata', '_tcl_data/msgs/', '_tk_data/images/', 'tcl8/8.5/tcltest', 'tcl8/8.6/http',
        '_tcl_data/http1.0/')


def _needed(dest):
    d = dest.replace('\\', '/')
    if any(x in d for x in DROP):
        return False
    if '_tcl_data/encoding/' in d:
        return os.path.splitext(os.path.basename(d))[0] in KEEP_ENC
    return True


def trim_datas(datas):
    return [d for d in datas if _needed(d[0])]

a = Analysis(
    [os.path.join(SRC, 'aerox_lite.py')],
    pathex=[SRC],
    binaries=[],
    datas=[],
    hiddenimports=['generic', 'generic_ui', 'model_art', 'mascot_art', 'rivalcfg', 'calibration', 'rclick', 'smartbattery', 'helpers', 'PIL._tkinter_finder'],
    hookspath=[],
    hooksconfig={},
    runtime_hooks=[],
    excludes=EXCLUDES,
    noarchive=False,
    optimize=2,
)
a.datas = trim_datas(a.datas)
pyz = PYZ(a.pure)

exe = EXE(
    pyz,
    a.scripts,
    [],
    exclude_binaries=True,
    name='AeroxLite',
    debug=False,
    bootloader_ignore_signals=False,
    strip=False,
    upx=False,
    console=False,
    icon=os.path.join(SPECPATH, 'AeroxLite.ico'),  # the mouse mark of the window header (make_icon.py)
    disable_windowed_traceback=False,
    argv_emulation=False,
    target_arch=None,
    codesign_identity=None,
    entitlements_file=None,
)
coll = COLLECT(exe, a.binaries, a.datas, strip=False, upx=False, upx_exclude=[], name='AeroxLite')
