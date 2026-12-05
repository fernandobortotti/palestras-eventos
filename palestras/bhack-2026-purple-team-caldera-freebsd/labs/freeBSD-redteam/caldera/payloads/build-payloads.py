#!/usr/bin/env python3
"""Monta os payloads mysqltool.pyz e smbtool.pyz de forma reproduzível.

Uso: build-payloads.py <dir-fontes> <dir-destino>

O pivô (teampass-web, Alpine) tem python3 mas não tem cliente MySQL nem SMB, e não precisa de
internet: as duas ferramentas vão como zipapps Python puro, entregues pelo próprio Caldera
(payloads das abilities 7 e 8). Este script baixa do PyPI as MESMAS versões usadas no lab da
palestra, confere o SHA256 de cada wheel, junta com o __main__.py de cada ferramenta (fontes/) e
gera o .pyz. Só usa a biblioteca padrão (roda com o python do próprio Caldera).

O zip é montado em ordem fixa, com data e permissões fixas, então o SHA256 do .pyz é o mesmo
em qualquer máquina (os valores esperados estão em ESPERADO, logo abaixo).
"""
import hashlib
import io
import os
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

PYPI = "https://files.pythonhosted.org/packages/"
WHEELS = {
    "pymysql-1.2.4-py3-none-any.whl": (
        PYPI + "a3/60/acffa1e7261fdc68fadf6f196b66058e03dcb3df239f2c0acbfd11165845/",
        "e169bed906168fffd0088925f45b3df024c2775c6fd128da0df773d47c458840"),
    "pysmb-1.2.15-py3-none-any.whl": (
        PYPI + "12/4a/5683a2244e7d8235612217936b33cd1ccded87371606afe4436b09cdc0b3/",
        "f8459400dfcc9f1ec691936fc57d794803c4240516c27cb196024333f4947d7a"),
    "pyasn1-0.6.5-py3-none-any.whl": (
        PYPI + "19/1f/3eefd5c84c35cae44549ce1c7f7e58f7945b34f5a6bce07a135438522073/",
        "4017b0fce125096b8573b39c989fdb1a4b19cf761e683398184550fea0e66587"),
    "tqdm-4.70.1-py3-none-any.whl": (
        PYPI + "a7/03/921a3d3c75785aca9ebfbfcabfbc3a1be12e2ab5265deb026d55a5a3f83e/",
        "c293e525e6fef9c20e8728fd4612df02a0aa31bb5fe91ecd93e123b1b7bffa73"),
}
DATA_FIXA = (2026, 11, 15, 0, 0, 0)   # data da operação da palestra
ESPERADO = {                            # SHA256 do .pyz final, igual em qualquer máquina
    "mysqltool": "aadfdc1a490caf46a18eed6d5c964a8331b43470e6cc33ec6c0099f47db8d154",
    "smbtool": "a9064f7bcf9bb17bf50454bf0a49db2ee4cc21a6ca5502b69a2c8f4c7d9c5101",
}
TOOLS = {
    "mysqltool": ["pymysql-1.2.4-py3-none-any.whl"],
    "smbtool": ["pysmb-1.2.15-py3-none-any.whl", "pyasn1-0.6.5-py3-none-any.whl",
                "tqdm-4.70.1-py3-none-any.whl"],
}


def fetch(name, cache={}):
    if name not in cache:
        base, sha = WHEELS[name]
        with urllib.request.urlopen(base + name, timeout=120) as r:
            data = r.read()
        got = hashlib.sha256(data).hexdigest()
        if got != sha:
            sys.exit(f"SHA256 não confere para {name}: esperado {sha}, veio {got}")
        cache[name] = data
    return cache[name]


def zipapp_deterministico(origem, destino):
    """Equivalente ao zipapp.create_archive, mas reproduzível byte a byte."""
    with open(destino, "wb") as f:
        f.write(b"#!/usr/bin/env python3\n")
        with zipfile.ZipFile(f, "w", compression=zipfile.ZIP_STORED) as z:
            for arq in sorted(Path(origem).rglob("*")):
                if arq.is_file():
                    info = zipfile.ZipInfo(arq.relative_to(origem).as_posix(), DATA_FIXA)
                    info.external_attr = 0o644 << 16
                    z.writestr(info, arq.read_bytes())
    os.chmod(destino, 0o755)


def main():
    src, dst = sys.argv[1:3]
    os.makedirs(dst, exist_ok=True)
    for tool, wheels in TOOLS.items():
        with tempfile.TemporaryDirectory() as tmp:
            shutil.copy(os.path.join(src, tool, "__main__.py"), tmp)
            for w in wheels:
                zipfile.ZipFile(io.BytesIO(fetch(w))).extractall(tmp)
            out = os.path.join(dst, tool + ".pyz")
            zipapp_deterministico(tmp, out)
        with open(out, "rb") as f:
            got = hashlib.sha256(f.read()).hexdigest()
        if ESPERADO.get(tool) and got != ESPERADO[tool]:
            sys.exit(f"{tool}.pyz saiu com SHA256 {got}, esperado {ESPERADO[tool]}")
        print(f"    {tool}.pyz  sha256 {got}" + ("  (confere)" if ESPERADO.get(tool) else ""))


if __name__ == "__main__":
    main()
