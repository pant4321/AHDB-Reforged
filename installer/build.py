# Build on Windows with Python 3 and the system .NET Framework compiler.
import os, pathlib, subprocess, tempfile
from package import package

here = pathlib.Path(__file__).resolve().parent
root = here.parent
csc = pathlib.Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
out = root / "AHDB-Reforged.exe"
with tempfile.TemporaryDirectory() as temp:
    payload = pathlib.Path(temp) / "payload.zip"
    package(payload, "")
    subprocess.run([str(csc),"/nologo","/target:winexe","/optimize+","/out:"+str(out),
        "/win32manifest:"+str(here/"app.manifest"),"/r:System.IO.Compression.dll",
        "/resource:"+str(payload)+",payload.zip",str(here/"Swap.cs")],check=True)
print(out)
