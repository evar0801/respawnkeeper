# console_probe.ps1 - read-only. For each pid: PEB ConsoleFlags (bit0 = ignore Ctrl+C) and ConsoleHandle.
# With -ListConsoleOf <pid>: attach to that pid's console and print GetConsoleProcessList (who shares it).
param([int[]]$Pids, [int]$ListConsoleOf = 0)
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class Probe {
  [StructLayout(LayoutKind.Sequential)] public struct PBI { public IntPtr R1; public IntPtr Peb; public IntPtr R2a; public IntPtr R2b; public IntPtr Pid; public IntPtr R3; }
  [DllImport("ntdll.dll")] public static extern int NtQueryInformationProcess(IntPtr h, int c, ref PBI p, int l, out int r);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern IntPtr OpenProcess(uint a, bool i, int pid);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool ReadProcessMemory(IntPtr h, IntPtr a, byte[] b, int n, out IntPtr r);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError=true)] public static extern bool AttachConsole(uint pid);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern uint GetConsoleProcessList(uint[] l, uint n);
  public static string Read(int pid) {
    IntPtr h = OpenProcess(0x0400 | 0x0010, false, pid);
    if (h == IntPtr.Zero) return "open failed " + Marshal.GetLastWin32Error();
    try {
      PBI p = new PBI(); int r;
      int st = NtQueryInformationProcess(h, 0, ref p, Marshal.SizeOf(p), out r);
      if (st != 0) return "NtQIP " + st;
      byte[] b = new byte[8]; IntPtr n;
      if (!ReadProcessMemory(h, p.Peb + 0x20, b, 8, out n)) return "read peb failed";
      IntPtr pp = (IntPtr)BitConverter.ToInt64(b, 0);
      byte[] c = new byte[16];
      if (!ReadProcessMemory(h, pp + 0x10, c, 16, out n)) return "read params failed";
      long ch = BitConverter.ToInt64(c, 0); uint cf = BitConverter.ToUInt32(c, 8);
      return string.Format("ConsoleHandle=0x{0:X} ConsoleFlags=0x{1:X} ignoreCtrlC={2}", ch, cf, (cf & 1) == 1);
    } finally { CloseHandle(h); }
  }
}
"@
foreach ($id in $Pids) {
  $p = Get-CimInstance Win32_Process -Filter "ProcessId=$id"
  $name = if ($p) { $p.Name + ' parent=' + $p.ParentProcessId + ' threads=' + $p.ThreadCount } else { 'gone' }
  "{0} {1} {2}" -f $id, $name, $(if ($p) { [Probe]::Read($id) } else { '' })
}
if ($ListConsoleOf -gt 0) {
  [void][Probe]::FreeConsole()
  if ([Probe]::AttachConsole([uint32]$ListConsoleOf)) {
    $l = New-Object 'uint32[]' 64; $k = [Probe]::GetConsoleProcessList($l, 64)
    [void][Probe]::FreeConsole()
    $ids = $l[0..($k-1)] | ? { $_ -ne $PID }
    "console of $ListConsoleOf shared by: " + (($ids | % { $q = Get-Process -Id $_ -ErrorAction SilentlyContinue; "$_(" + $(if ($q) { $q.ProcessName } else { '?' }) + ")" }) -join ' ')
  } else { "AttachConsole($ListConsoleOf) failed " + [Runtime.InteropServices.Marshal]::GetLastWin32Error() }
}
