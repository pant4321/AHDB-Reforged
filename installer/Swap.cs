using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

internal static class Swap {
    const string Title = "AHDB Reforged";
    static string Join(params string[] parts) { return Path.Combine(parts); }
    static bool Valid(string root) {
        return String.Equals(Path.GetFileName(root), "_forever_", StringComparison.OrdinalIgnoreCase)
            && File.Exists(Join(root,"Wow.exe")) && Directory.Exists(Join(root,"Interface","AddOns"));
    }
    static void Probe(HashSet<string> roots, string dir) {
        if (String.IsNullOrWhiteSpace(dir)) return;
        try {
            dir = Path.GetFullPath(dir).TrimEnd('\\');
            foreach (var path in new[]{dir, Join(dir,"_forever_"), Join(dir,"World of Warcraft","_forever_")})
                if (Valid(path)) roots.Add(path);
        } catch (Exception) { } // Ignore invalid or inaccessible discovery hints.
    }
    internal static string Find() {
        var roots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        Probe(roots,AppDomain.CurrentDomain.BaseDirectory);
        foreach(var key in new[]{@"HKEY_LOCAL_MACHINE\SOFTWARE\Blizzard Entertainment\World of Warcraft",
            @"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft"}) {
            try { Probe(roots,Registry.GetValue(key,"InstallPath",null) as string); } catch (Exception) {}
        }
        foreach(var drive in DriveInfo.GetDrives()) {
            if (drive.DriveType != DriveType.Fixed) continue;
            foreach(var sub in new[]{"","Games","Program Files","Program Files (x86)","Blizzard","Battle.net"})
                Probe(roots,Join(drive.Name,sub));
        }
        if (roots.Count == 1) foreach(var r in roots) return r;
        return null;
    }
    static void CheckFolder(string dir) {
        if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint)!=0)
            throw new IOException("Linked folder detected. No changes made.\n"+dir);
    }
    static bool FilesEqual(string a, string b) {
        var fa = new FileInfo(a); var fb = new FileInfo(b);
        if (!fa.Exists || !fb.Exists || fa.Length != fb.Length) return false;
        var ba = File.ReadAllBytes(a); var bb = File.ReadAllBytes(b);
        for (int i = 0; i < ba.Length; i++) if (ba[i] != bb[i]) return false;
        return true;
    }
    static void CopyDirectory(string source, string target) {
        Directory.CreateDirectory(target);
        foreach (var file in Directory.GetFiles(source)) {
            string destFile = Join(target, Path.GetFileName(file));
            if (FilesEqual(file, destFile)) continue;
            File.Copy(file, destFile, true);
        }
    }
    static bool IsWowRunning(string root) {
        string target = Join(root, "Wow.exe");
        foreach (var p in Process.GetProcessesByName("Wow")) {
            using (p) {
                try {
                    if (String.Equals(p.MainModule.FileName, target, StringComparison.OrdinalIgnoreCase))
                        return true;
                } catch (Exception) { } // Ignore inaccessible or exiting processes.
            }
        }
        return false;
    }
    static void CopySaves(string owner) {
        CheckFolder(owner);
        string dir=Join(owner,"SavedVariables");
        if (!Directory.Exists(dir)) return;
        CheckFolder(dir);
        foreach (string suffix in new[]{".lua",".lua.bak"}) {
            string source=Join(dir,"AuctionDB"+suffix), target=Join(dir,"AHDBReforged"+suffix);
            if (!File.Exists(source) || File.Exists(target)) continue;
            string temp=target+"."+Guid.NewGuid().ToString("N");
            File.Copy(source,temp);
            File.Move(temp,target);
        }
    }
    static void Migrate(string root) {
        string wtf=Join(root,"WTF"), accounts=Join(wtf,"Account");
        if (!Directory.Exists(accounts)) return;
        CheckFolder(wtf); CheckFolder(accounts);
        foreach (string account in Directory.GetDirectories(accounts)) {
            CopySaves(account);
            foreach (string realm in Directory.GetDirectories(account)) {
                if (String.Equals(Path.GetFileName(realm),"SavedVariables",StringComparison.OrdinalIgnoreCase)) continue;
                CheckFolder(realm);
                foreach (string character in Directory.GetDirectories(realm)) CopySaves(character);
            }
        }
    }
    internal static bool Install(string root) {
        root = Path.GetFullPath(root).TrimEnd('\\');
        if (!Valid(root)) throw new IOException("Select the _forever_ folder containing Wow.exe and Interface\\AddOns.");
        string parent=Join(root,"Interface"), addons=Join(parent,"AddOns"), dest=Join(addons,"AHDBReforged");
        CheckFolder(root); CheckFolder(parent); CheckFolder(addons);
        bool existing=Directory.Exists(dest);
        string old=Join(addons,"AuctionDB");
        bool upgrade=Directory.Exists(old);
        if (upgrade) {
            CheckFolder(old);
            string manifest=Join(old,"AuctionDB.toc");
            if (!File.Exists(manifest) || !File.ReadAllText(manifest).Contains("AHDB"))
                throw new IOException("Unrecognized AuctionDB folder. No changes made.");
        }
        if ((upgrade || !existing) && IsWowRunning(root))
            throw new IOException("Close WoW before the first AHDB Reforged installation.");
        if (existing) {
            CheckFolder(dest);
            if (!File.Exists(Join(dest,"AHDBReforged.toc"))) throw new IOException("Unrecognized AHDBReforged folder. No changes made.");
        }
        string stage=Join(Path.GetTempPath(),"AHDBReforged-Staging-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stage);
        try {
            using(var data=Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            using(var zip=new ZipArchive(data,ZipArchiveMode.Read)) {
                foreach(var entry in zip.Entries) {
                    if (entry.Name!=entry.FullName || entry.Name.Length==0 || entry.Name.Contains(":"))
                        throw new IOException("Unexpected package layout.");
                    using(var output=new FileStream(Join(stage,entry.Name),FileMode.CreateNew))
                    using(var input=entry.Open()) input.CopyTo(output);
                }
            }
            var toc=Join(stage,"AHDBReforged.toc");
            foreach(var line in File.ReadAllLines(toc))
                if (line.EndsWith(".lua") && new FileInfo(Join(stage,line)).Length==0)
                    throw new IOException("Incomplete package.");
            if (upgrade || !existing) Migrate(root);
            if (existing) {
                var keep = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var file in Directory.GetFiles(stage)) keep.Add(Path.GetFileName(file));
                CopyDirectory(stage, dest);
                foreach (var file in Directory.GetFiles(dest)) {
                    if (!keep.Contains(Path.GetFileName(file))) {
                        try { File.Delete(file); } catch (Exception) { }
                    }
                }
            } else {
                string pending=Join(parent,"AHDBReforged-Staging-"+Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(pending);
                CopyDirectory(stage,pending);
                Directory.Move(pending,dest);
            }
            if (upgrade) {
                string backup=Join(parent,"AHDBReforged-Backup-"+Guid.NewGuid().ToString("N"));
                try { Directory.Move(old,backup); }
                catch {
                    if (!existing) Directory.Move(dest,backup+"-pending");
                    throw;
                }
            }
        } finally {
            try { Directory.Delete(stage, true); } catch (Exception) { }
        }
        return existing;
    }
    [STAThread]
    static void Main() {
        Application.EnableVisualStyles();
        try {
            var root=Find();
            if (root==null) {
                using(var dialog=new FolderBrowserDialog()) {
                    dialog.Description="Select World of Warcraft or its _forever_ folder.";
                    dialog.ShowNewFolderButton=false;
                    if (dialog.ShowDialog()!=DialogResult.OK) return;
                    root=dialog.SelectedPath;
                    if (!Valid(root)) root=Join(root,"_forever_");
                }
            }
            bool running=IsWowRunning(root);
            bool updated=Install(root);
            string message;
            if (running) {
                message=Title + " " + (updated ? "updated" : "installed") + ". Run /reload in WoW and type /ah." +
                    (updated ? "\n\n(If you don't see the update after /reload, restart WoW.)"
                             : "\n\n(If WoW doesn't detect the new addon after /reload, restart WoW once.)");
            } else {
                message=Title + " " + (updated ? "updated" : "installed") + ". Open WoW and type /ah.";
            }
            MessageBox.Show(message,Title);
        } catch(Exception e) { MessageBox.Show(e.Message,Title,MessageBoxButtons.OK,MessageBoxIcon.Error); }
    }
}
