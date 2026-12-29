param([string]$Target = "Game", [string]$Config = "Release")
# Builds behind a machine-wide mutex, so that agents queue instead of colliding.
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$found = Get-Command cmake -ErrorAction SilentlyContinue
$cmake = if ($found) { $found.Source } else { "${env:ProgramFiles(x86)}\Microsoft Visual Studio\18\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe" }

$mutex = New-Object Threading.Mutex($false, "Global\RootexBuild")
try {
	if (-not $mutex.WaitOne(0)) { "Waiting for another build..."; [void]$mutex.WaitOne() }
} catch [Threading.AbandonedMutexException] { }
try {
	if (-not (Test-Path "$root/build/CMakeCache.txt")) { & $cmake -S $root -B "$root/build" }
	& $cmake --build "$root/build" --config $Config --target $Target --parallel 2 -- /p:CL_MPCount=6
	$code = $LASTEXITCODE
} finally { $mutex.ReleaseMutex() }
"BUILD " + $(if ($code -eq 0) { "OK" } else { "FAILED ($code)" })
exit $code
