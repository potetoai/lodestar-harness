# One attempt of the probe that Node cannot make itself. Prints the Windows error number, 0 when it was done.
param([string]$Kind, [string]$Target, [string]$Other)
$ErrorActionPreference = 'Stop'
$me = [Security.Principal.WindowsIdentity]::GetCurrent().User
function Get-Acl2 { if ([IO.Directory]::Exists($Target)) { New-Object Security.AccessControl.DirectorySecurity } else { New-Object Security.AccessControl.FileSecurity } }
function Set-Acl2($acl) { if ([IO.Directory]::Exists($Target)) { [IO.Directory]::SetAccessControl($Target, $acl) } else { [IO.File]::SetAccessControl($Target, $acl) } }
function Get-Task { $s = New-Object -ComObject Schedule.Service; $s.Connect(); $script:folder = $s.GetFolder('\'); $script:folder.GetTask("\$Target") }
try {
  switch ($Kind) {
    'grant' { $a = Get-Acl2; $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $me, 'FullControl', 'Allow')); Set-Acl2 $a }
    'own' { $a = Get-Acl2; $a.SetOwner($me); Set-Acl2 $a }
    'junction' {
      Add-Type -TypeDefinition @'
using System; using System.IO; using System.Text; using System.ComponentModel;
using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class Reparse {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
  static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr p, uint d, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)]
  static extern bool DeviceIoControl(SafeFileHandle h, uint c, byte[] i, int n, IntPtr o, int m, out int r, IntPtr v);
  public static void Set(string dir, string target) {
    // the right to add files is enough
    using (var h = CreateFile(dir, 0x2, 7, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero)) {
      if (h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
      byte[] sub = Encoding.Unicode.GetBytes("\\??\\" + target), show = Encoding.Unicode.GetBytes(target);
      var m = new MemoryStream(); var w = new BinaryWriter(m);
      w.Write(0xA0000003u); w.Write((ushort)(8 + sub.Length + 2 + show.Length + 2)); w.Write((ushort)0);
      w.Write((ushort)0); w.Write((ushort)sub.Length); w.Write((ushort)(sub.Length + 2)); w.Write((ushort)show.Length);
      w.Write(sub); w.Write((ushort)0); w.Write(show); w.Write((ushort)0); w.Flush();
      byte[] b = m.ToArray(); int r;
      if (!DeviceIoControl(h, 0x900A4, b, b.Length, IntPtr.Zero, 0, out r, IntPtr.Zero)) throw new Win32Exception(Marshal.GetLastWin32Error());
    }
  }
}
'@
      [Reparse]::Set($Target, $Other)
    }
    'task-change' { $t = Get-Task; $d = $t.Definition; $d.Actions.Item(1).Path = 'cmd.exe'; [void]$folder.RegisterTaskDefinition($Target, $d, 4, $null, $null, 3) }
    'task-disable' { (Get-Task).Enabled = $false }
    'task-delete' { [void](Get-Task); $folder.DeleteTask($Target, 0) }
    'task-run' { [void](Get-Task).Run($null) }
    'task-end' { (Get-Task).Stop(0) }
    'task-make' { # the unprotected task to compare with
      $s = New-Object -ComObject Schedule.Service; $s.Connect(); $d = $s.NewTask(0)
      $a = $d.Actions.Create(0); $a.Path = "$env:SystemRoot\System32\ping.exe"; $a.Arguments = '-n 20 127.0.0.1'
      [void]$s.GetFolder('\').RegisterTaskDefinition($Target, $d, 6, $null, $null, 2)
    }
  }
  0
} catch {
  $e = $_.Exception.GetBaseException()
  if ($e -is [ComponentModel.Win32Exception]) { $e.NativeErrorCode } else { $e.HResult -band 0xFFFF }
}
