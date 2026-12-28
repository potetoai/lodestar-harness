# Spike only: turns the existing folder $Dir into a junction to $Target, as an attacker would.
param([string]$Dir, [string]$Target)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System; using System.IO; using System.Text; using System.ComponentModel;
using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class Reparse {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr p, uint d, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)]
  static extern bool DeviceIoControl(SafeFileHandle h, uint c, byte[] i, int n, IntPtr o, int m, out int r, IntPtr v);
  public static void Set(string dir, string target) {
    // FILE_ADD_FILE, share all, open existing, backup semantics + open reparse point
    using (var h = CreateFile(dir, 0x2, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero)) {
      if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
      byte[] sub = Encoding.Unicode.GetBytes("\\??\\" + target), show = Encoding.Unicode.GetBytes(target);
      var m = new MemoryStream(); var w = new BinaryWriter(m);
      w.Write(0xA0000003u); w.Write((ushort)(8 + sub.Length + 2 + show.Length + 2)); w.Write((ushort)0);
      w.Write((ushort)0); w.Write((ushort)sub.Length); w.Write((ushort)(sub.Length + 2)); w.Write((ushort)show.Length);
      w.Write(sub); w.Write((ushort)0); w.Write(show); w.Write((ushort)0); w.Flush();
      byte[] b = m.ToArray(); int r;
      if (!DeviceIoControl(h, 0x900A4, b, b.Length, IntPtr.Zero, 0, out r, IntPtr.Zero))
        throw new Win32Exception(Marshal.GetLastWin32Error());
    }
  }
}
'@
try { [Reparse]::Set($Dir, $Target) } catch { [Console]::Error.WriteLine($_.Exception.GetBaseException().Message); exit 1 }
