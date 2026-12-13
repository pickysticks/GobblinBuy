"""Offline checks. Run from the repository root with Python 3."""
import ctypes as c
from pathlib import Path
import runpy
import shutil
import subprocess
import sys

tests = sorted(Path("tests").glob("*.lua"))
lua = shutil.which("lua5.1") or shutil.which("lua")
if lua:
    for file in tests:
        subprocess.run([lua, str(file)], check=True)
else:
    if sys.platform != "win32":
        raise SystemExit("Install Lua 5.1")
    dll = c.CDLL(r"C:\Program Files\obs-studio\bin\64bit\lua51.dll")
    dll.luaL_newstate.restype = c.c_void_p
    dll.lua_tolstring.restype = c.c_char_p
    for file in tests:
        state = c.c_void_p(dll.luaL_newstate())
        try:
            dll.luaL_openlibs(state)
            status = dll.luaL_loadfile(state, str(file).encode()) or dll.lua_pcall(state, 0, 0, 0)
            if status:
                raise SystemExit(dll.lua_tolstring(state, -1, None).decode())
        finally:
            dll.lua_close(state)
runpy.run_path("tests/history.py")
print(f"PASS {len(tests)} Lua suites + Python history")
