"""由 WSE2 自带的 Lua DLL 生成 bridge/lua_forwards.h。

用法：python tools/gen_forwards.py bridge/lua_forwards.h <原版 DLL>...
可同时给出多个版本的 lua51.dll 与 lua5164.dll，转发表取导出名称的并集：
某个版本缺少的名称只在被调用时才解析，不影响加载。只依赖标准库。
"""
import hashlib
import struct
import sys

INTERCEPTED = "luaL_openlibs"
EXPORT_DIRECTORY = {0x014C: 96, 0x8664: 112}  # 机器类型 -> 导出目录项在可选头中的偏移


def exports(path, data):
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    machine, section_count = struct.unpack_from("<HH", data, pe + 4)
    if machine not in EXPORT_DIRECTORY:
        sys.exit(f"{path}: unsupported machine 0x{machine:04X}")
    optional_size = struct.unpack_from("<H", data, pe + 20)[0]
    optional = pe + 24
    export_rva = struct.unpack_from("<I", data, optional + EXPORT_DIRECTORY[machine])[0]
    sections = [struct.unpack_from("<IIII", data, optional + optional_size + 40 * i + 8) for i in range(section_count)]

    def offset(rva):
        for virtual_size, address, raw_size, raw in sections:
            if address <= rva < address + max(virtual_size, raw_size):
                return rva - address + raw
        sys.exit(f"{path}: RVA 0x{rva:X} is outside every section")

    name_count, _, names = struct.unpack_from("<3I", data, offset(export_rva) + 24)
    for i in range(name_count):
        start = offset(struct.unpack_from("<I", data, offset(names) + 4 * i)[0])
        yield data[start : data.index(b"\0", start)].decode("ascii")


def main():
    output, sources = sys.argv[1], sys.argv[2:]
    names, digests = set(), []
    for path in sources:
        with open(path, "rb") as file:
            data = file.read()
        names.update(exports(path, data))
        digests.append(hashlib.sha256(data).hexdigest().upper())
    if INTERCEPTED not in names:
        sys.exit(f"{INTERCEPTED} is not exported")
    lines = ["// 由 tools/gen_forwards.py 生成。来源的 SHA256："]
    lines += [f"//   {digest}" for digest in digests]
    lines += ["// 包含前须定义 LUA_ORIGINAL（原版 DLL 的模块名）与 BRIDGE_OPENLIBS（拦截函数的链接名）。", "#pragma once"]
    for name in sorted(names):
        target = "BRIDGE_OPENLIBS" if name == INTERCEPTED else f'LUA_ORIGINAL ".{name}"'
        lines.append(f'#pragma comment(linker, "/export:{name}=" {target})')
    with open(output, "w", encoding="utf-8", newline="\n") as file:
        file.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
