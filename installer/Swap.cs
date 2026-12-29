using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

internal static class Swap {
    const string Title = "AuctionDB Forever";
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
    internal static string Install(string root) {
        root = Path.GetFullPath(root).TrimEnd('\\');
        if (!Valid(root)) throw new IOException("Select the _forever_ folder containing Wow.exe and Interface\\AddOns.");
        string parent=Join(root,"Interface"), addons=Join(parent,"AddOns"), dest=Join(addons,"AuctionDB");
        CheckFolder(root); CheckFolder(parent); CheckFolder(addons);
        bool existing=Directory.Exists(dest);
        if (existing) {
            CheckFolder(dest);
            if (!File.Exists(Join(dest,"AuctionDB.toc"))) throw new IOException("Unrecognized AuctionDB folder. No changes made.");
        }
        string store=Join(parent,"AuctionDB Backups");
        Directory.CreateDirectory(store);
        CheckFolder(store);
        string stamp=DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N").Substring(0,8);
        string stage=Join(store,"Staging-"+stamp), backup=Join(store,"AuctionDB-"+stamp);
        Directory.CreateDirectory(stage);
        using(var data=Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
        using(var zip=new ZipArchive(data,ZipArchiveMode.Read)) {
            foreach(var entry in zip.Entries) {
                if (entry.Name!=entry.FullName || entry.Name.Length==0 || entry.Name.Contains(":"))
                    throw new IOException("Unexpected package layout.");
                using(var output=new FileStream(Join(stage,entry.Name),FileMode.CreateNew))
                using(var input=entry.Open()) input.CopyTo(output);
            }
        }
        var toc=Join(stage,"AuctionDB.toc");
        foreach(var line in File.ReadAllLines(toc))
            if (line.EndsWith(".lua") && new FileInfo(Join(stage,line)).Length==0)
                throw new IOException("Incomplete package.");
        bool swapped = false;
        if (existing) {
            bool moved = false;
            try {
                Directory.Move(dest, backup);
                moved = true;
            } catch (Exception ex) {
                if (!(ex is IOException || ex is UnauthorizedAccessException)) throw;
                // Folder handle may be held open while WoW is running: back up and update files in place.
                CopyDirectory(dest, backup);
                var keep = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var file in Directory.GetFiles(stage)) keep.Add(Path.GetFileName(file));
                CopyDirectory(stage, dest);
                foreach (var file in Directory.GetFiles(dest)) {
                    if (!keep.Contains(Path.GetFileName(file))) {
                        try { File.Delete(file); } catch (Exception) { }
                    }
                }
                try { Directory.Delete(stage, true); } catch (Exception) { }
                swapped = true;
            }
            if (moved) {
                try { Directory.Move(stage, dest); swapped = true; }
                catch {
                    try { Directory.Move(backup, dest); }
                    catch { throw new IOException("Restore the original folder from\n"+backup); }
                    throw;
                }
            }
        }
        if (!swapped) Directory.Move(stage, dest);
        return existing ? backup : null;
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
            string backup=Install(root);
            string message;
            if (running) {
                message="AuctionDB " + (backup==null ? "installed" : "updated") + ". Run /reload in WoW and type /ah." +
                    (backup==null ? "\n\n(If WoW doesn't detect the new addon after /reload, restart WoW once.)"
                                  : "\n\n(If you don't see the update after /reload, restart WoW.)");
            } else {
                message="AuctionDB installed. Open WoW and type /ah.";
            }
            MessageBox.Show(message + (backup==null ? "" : "\n\nPrevious version saved in\n"+backup),Title);
        } catch(Exception e) { MessageBox.Show(e.Message,Title,MessageBoxButtons.OK,MessageBoxIcon.Error); }
    }
}
