param(
	[Parameter(Mandatory)][ValidatePattern('^[\w\-]+$')][string]$Tag,
	[Parameter(Mandatory)][string]$OutDir,
	[string]$Scene = "",
	[string]$TestScript = "",
	[int]$Seconds = 0,
	[string[]]$Shots = @(),
	[switch]$Full,
	[string]$Window = ""
)
# Runs a private copy of Game.exe, screenshots its own window and then kills only that process.
$ErrorActionPreference = "Stop"
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$times = @($Shots | ForEach-Object { $_ -split "," } | Where-Object { $_ } | ForEach-Object { [int]$_ } | Sort-Object)
if (-not $Seconds) { $Seconds = if ($times) { $times[-1] + 1 } else { 10 } }
if (-not $times) { $times = @($Seconds) }

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public static class Win {
	delegate bool D(IntPtr h, IntPtr l);
	[DllImport("user32.dll")] static extern bool EnumWindows(D d, IntPtr l);
	[DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, D d, IntPtr l);
	[DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
	[DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
	[DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
	[DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
	[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
	[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
	[DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
	[DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
	[DllImport("user32.dll")] public static extern IntPtr GetWindowDpiAwarenessContext(IntPtr h);
	[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint m);
	public struct R { public int L, T, Ri, B; }
	static string Class(IntPtr h) { var s = new StringBuilder(128); GetClassNameW(h, s, 128); return s.ToString(); }
	static List<IntPtr> Windows(uint pid) { var o = new List<IntPtr>();
		EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) o.Add(h); return true; }, IntPtr.Zero); return o; }
	public static IntPtr GameWindow(uint pid) { foreach (var h in Windows(pid)) { var c = Class(h); if (c != "#32770" && c != "Rootex Splash" && c != "ConsoleWindowClass") return h; } return IntPtr.Zero; }
	public static List<string> Dialogs(uint pid) { var o = new List<string>();
		foreach (var h in Windows(pid)) if (Class(h) == "#32770") { var t = "";
			EnumChildWindows(h, (k, m) => { var x = new StringBuilder(500); GetWindowTextW(k, x, 500); if (x.Length > 0) t += x + " | "; return true; }, IntPtr.Zero); o.Add(t); }
		return o; }
}
"@
[void][Win]::SetProcessDpiAwarenessContext([IntPtr](-4))
[void][Win]::SetErrorMode(3) # Crashes end with an exit code instead of a popup. Inherited by the game.

function Lock-Mutex($mutex, $timeout) {
	try { return $mutex.WaitOne($timeout) } catch [Threading.AbandonedMutexException] { return $true }
}

$tagMutex = New-Object Threading.Mutex($false, "Local\RootexTestTag_$Tag")
if (-not (Lock-Mutex $tagMutex 0)) { "ERROR: a run tagged '$Tag' is already active, use another tag"; exit 2 }

# Each concurrent run takes a tile of a 2x2 grid on the screen which holds the Claude app
$claude = Get-Process claude -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$screen = if ($claude) { [Windows.Forms.Screen]::FromHandle($claude.MainWindowHandle) } else { [Windows.Forms.Screen]::PrimaryScreen }
$area = $screen.WorkingArea
$slot = -1
for ($i = 0; $i -lt 16 -and $slot -lt 0; $i++) {
	$slotMutex = New-Object Threading.Mutex($false, "Local\RootexTestSlot$i")
	if (Lock-Mutex $slotMutex 0) { $slot = $i }
}
$tile = [Math]::Max($slot, 0) % 4
$w = [int][Math]::Floor($area.Width / 2); $h = [int][Math]::Floor($area.Height / 2)
$env:RTX_WINDOW = "{0},{1},{2},{3}" -f ($area.X + ($tile % 2) * $w), ($area.Y + [int][Math]::Floor($tile / 2) * $h), $w, $h
$env:RTX_NO_FOCUS = "1"
$env:RTX_NO_SAVE = "1"
# Test runs are silent unless the caller chose an audio driver (slices.py records to a file)
if (-not $env:ALSOFT_DRIVERS) { $env:ALSOFT_DRIVERS = "null" }
# A tile is rendered in real pixels so the UI has room. -Full looks exactly like a normal launch.
$env:RTX_DPI_AWARE = "1"
if ($Full) {
	$env:RTX_WINDOW = "{0},{1},{2},{3}" -f $area.X, $area.Y, $area.Width, $area.Height
	$env:RTX_DPI_AWARE = $null
}

# -Window "x,y,w,h" sets the size in real pixels, for measuring at a given resolution. Its position is ignored:
# the window always opens on the Claude app's screen. One larger than that screen hangs off the side which
# faces away from the primary screen, so it never spills onto it.
if ($Window) {
	$size = $Window -split ","
	$left = if (-not $screen.Primary -and $screen.Bounds.X -lt 0) { $area.Right - [int]$size[2] } else { $area.X }
	$env:RTX_WINDOW = "{0},{1},{2},{3}" -f $left, $area.Y, $size[2], $size[3]
	$env:RTX_DPI_AWARE = "1"
}

function Resolve-InRepo($path) {
	if (Test-Path -LiteralPath $path) { return (Resolve-Path -LiteralPath $path).Path }
	$inRepo = Join-Path $root $path
	if (Test-Path -LiteralPath $inRepo) { return (Resolve-Path -LiteralPath $inRepo).Path }
	"ERROR: file not found: $path" | Write-Host
	exit 2
}
if ($TestScript) { $env:RTX_TEST_SCRIPT = Resolve-InRepo $TestScript } else { $env:RTX_TEST_SCRIPT = $null }

$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
[void](New-Item -ItemType Directory -Force $OutDir)
$run = Join-Path ([IO.Path]::GetTempPath()) "rootex-test\$Tag"
[void](New-Item -ItemType Directory -Force $run)
# Not while a build is rewriting the exe
$buildMutex = New-Object Threading.Mutex($false, "Global\RootexBuild")
[void](Lock-Mutex $buildMutex -1)
try { Copy-Item "$root\build\game\Release\Game.exe", "$root\build\game\Release\*.dll" $run -Force }
finally { $buildMutex.ReleaseMutex() }

$info = New-Object Diagnostics.ProcessStartInfo "$run\Game.exe"
$info.WorkingDirectory = $root
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
if ($Scene) { $info.Arguments = '"' + (Resolve-InRepo $Scene).Replace('\', '/') + '"' }

$log = "$OutDir\$Tag.log"
$outFile = New-Object IO.FileStream($log, 'Create', 'Write', 'Read')
$errFile = New-Object IO.FileStream("$OutDir\$Tag.err.log", 'Create', 'Write', 'Read')
$failed = $false
$p = $null
try {
	$p = [Diagnostics.Process]::Start($info)
	$copies = $p.StandardOutput.BaseStream.CopyToAsync($outFile), $p.StandardError.BaseStream.CopyToAsync($errFile)
	$clock = [Diagnostics.Stopwatch]::StartNew()
	"[$Tag] pid $($p.Id) window $($env:RTX_WINDOW)"

	$dialogs = @{}
	$next = 0
	while (-not $p.HasExited -and ($clock.Elapsed.TotalSeconds -lt $Seconds -or $next -lt $times.Count)) {
		foreach ($d in [Win]::Dialogs($p.Id)) { $dialogs[$d] = $true }
		if ($next -lt $times.Count -and $clock.Elapsed.TotalSeconds -ge $times[$next]) {
			$handle = [Win]::GameWindow($p.Id)
			if ($handle -eq [IntPtr]::Zero) { "no game window yet at $($times[$next])s (still loading?)" }
			else {
				# A scaled window is captured at its own resolution, else the image has a blank margin
				$previous = [Win]::SetThreadDpiAwarenessContext([Win]::GetWindowDpiAwarenessContext($handle))
				$r = New-Object Win+R; [void][Win]::GetWindowRect($handle, [ref]$r)
				$bitmap = New-Object Drawing.Bitmap ($r.Ri - $r.L), ($r.B - $r.T)
				$g = [Drawing.Graphics]::FromImage($bitmap); $dc = $g.GetHdc()
				$ok = [Win]::PrintWindow($handle, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose()
				[void][Win]::SetThreadDpiAwarenessContext($previous)
				$shot = "$OutDir\$Tag-$($times[$next])s.png"
				$bitmap.Save($shot); $bitmap.Dispose()
				if ($ok) { "shot $shot" } else { "ERROR: capture failed for $shot"; $failed = $true }
			}
			$next++
		}
		Start-Sleep -Milliseconds 100
	}
	foreach ($d in $dialogs.Keys) { "DIALOG: $d"; $failed = $true }
	if ($p.HasExited) {
		"EXITED by itself after {0:N1}s, code 0x{1:X}" -f $clock.Elapsed.TotalSeconds, $p.ExitCode
		if ($p.ExitCode) { $failed = $true }
	} else { "ran $Seconds s, still alive" }
}
finally {
	if ($p -and -not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(5000) }
	if ($p) { [void][Threading.Tasks.Task]::WaitAll($copies, 3000) }
	$outFile.Dispose(); $errFile.Dispose()
}
$problems = @(Get-Content $log, "$OutDir\$Tag.err.log" | ForEach-Object { $_ -replace "\x1b\[[0-9;]*m", "" } |
	Select-String -CaseSensitive -Pattern "ERROR|Error:|exception|stack traceback")
if ($problems) { "$($problems.Count) error lines in the log:"; $problems | Select-Object -First 8 | ForEach-Object { "  " + $_.Line.Substring(0, [Math]::Min(220, $_.Line.Length)) } }
"log $log"
if ($failed) { exit 1 }
