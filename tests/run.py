from pathlib import Path
from lupa.lua51 import LuaRuntime
import zlib,base64
def runtime():
 l=LuaRuntime(encoding=None)
 l.globals().C_EncodingUtil=l.table_from({b"CompressString":lambda s:zlib.compress(s,6)[2:-4],b"DecompressString":lambda s:zlib.decompress(s,-15),b"EncodeBase64":base64.b64encode,b"DecodeBase64":base64.b64decode})
 return l

if __name__=="__main__":
 for p in Path("AHDBReforged").glob("*.lua"): runtime().compile(p.read_bytes())
 for p in Path("tests").glob("*.lua"):
  runtime().execute(p.read_bytes())
  print(p,"PASS")
