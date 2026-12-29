# Build on Windows with Python 3 and the system .NET Framework compiler.
import os, pathlib, subprocess, tempfile, zipfile
here = pathlib.Path(__file__).resolve().parent
root = here.parent
csc = pathlib.Path(os.environ["WINDIR"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
out = root / "AuctionDB-Forever.exe"
rev = subprocess.check_output(["git","rev-parse","--short","HEAD"], cwd=root, text=True).strip()
with tempfile.TemporaryDirectory() as temp:
    payload = pathlib.Path(temp) / "payload.zip"
    with zipfile.ZipFile(payload,"w",zipfile.ZIP_DEFLATED) as z:
        for name in subprocess.check_output(["git","ls-files","AuctionDB"],cwd=root,text=True).splitlines():
            f = root / name
            if f.suffix in (".lua",".blp"):
                z.write(f,f.name)
            elif f.suffix == ".toc":
                toc = f.read_text().replace("@project-version@", "2.8.4-pant4321."+rev)
                toc = toc.replace("mooreatv/AuctionDB/releases","pant4321/AuctionDB/releases")
                z.writestr(f.name,"\n".join(line for line in toc.splitlines()
                    if not line.startswith(("## X-Curse-","## X-WoWI-","## X-Wago-")))+"\n")
        for name in ("LICENSE","README.md"):
            z.write(root/name,name)
    subprocess.run([str(csc),"/nologo","/target:winexe","/optimize+","/out:"+str(out),
        "/win32manifest:"+str(here/"app.manifest"),"/r:System.IO.Compression.dll",
        "/resource:"+str(payload)+",payload.zip",str(here/"Swap.cs")],check=True)
print(out)
