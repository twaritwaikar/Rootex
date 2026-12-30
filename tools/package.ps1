param(
	[string]$OutDir = "",
	[string]$BuildDir = "",
	[string]$Name = "TheRaid"
)
# Stages the stealth game with what it needs to run on another PC, and zips it.
# Build first: tools\testing\build.ps1 -Target Game. See tools\package\README.txt for what players get.
$ErrorActionPreference = "Stop"
$root = (Resolve-Path "$PSScriptRoot/..").Path
if (-not $OutDir) { $OutDir = "$root\dist" }
if (-not $BuildDir) { $BuildDir = "$root\build\game\Release" }
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
$stage = Join-Path $OutDir $Name
$zip = Join-Path $OutDir "$Name-win64.zip"

# The output ignores itself, wherever it is put
[void](New-Item -ItemType Directory -Force $OutDir)
if (-not (Test-Path "$OutDir\.gitignore")) { Set-Content "$OutDir\.gitignore" "*" -Encoding ascii }
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }
[void](New-Item -ItemType Directory $stage)

function Copy-ToStage($relative, $as = $relative) {
	$target = Join-Path $stage $as
	[void](New-Item -ItemType Directory -Force (Split-Path $target))
	Copy-Item -LiteralPath (Join-Path $root $relative) -Destination $target -Force
}
# Every file below a folder of the repository, except those matching $Skip
function Copy-Tree($relative, $Skip = "^$") {
	$base = Join-Path $root $relative
	Get-ChildItem -LiteralPath $base -Recurse -File | ForEach-Object {
		$path = $_.FullName.Substring($root.Length + 1).Replace('\', '/')
		if ($path -notmatch $Skip) { Copy-ToStage $path }
	}
}

# Executable and DLLs
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -property installationPath
$dumpbin = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" | Sort-Object FullName | Select-Object -Last 1
$redist = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Sort-Object FullName | Select-Object -Last 1
if (-not $dumpbin -or -not $redist) { throw "Visual Studio C++ tools or redistributables not found under '$vs'" }

Copy-Item "$BuildDir\Game.exe" $stage
$queue = New-Object Collections.Queue
$queue.Enqueue("$stage\Game.exe")
$seen = @{}
$system = @{}
while ($queue.Count) {
	$binary = $queue.Dequeue()
	$output = & $dumpbin.FullName /nologo /dependents $binary
	if ($LASTEXITCODE) { throw "dumpbin failed on $binary" }
	foreach ($line in $output) {
		if ($line -notmatch '^\s+(\S+\.dll)\s*$') { continue }
		$dll = $Matches[1]
		if ($seen[$dll]) { continue }
		$seen[$dll] = $true
		if ($dll -match '^(vcruntime|msvcp|concrt|vccorlib|vcomp)\d+.*\.dll$') {
			if ($dll -match 'd\.dll$') { throw "$binary needs the debug runtime $dll" }
			$source = Join-Path $redist.FullName $dll
		} elseif (Test-Path "$BuildDir\$dll") {
			$source = "$BuildDir\$dll"
		} elseif ($dll -match '^(api|ext)-ms-' -or (Test-Path "$env:SystemRoot\System32\$dll")) {
			$system[$dll] = $true
			continue
		} else {
			throw "Don't know where to get $dll, needed by $binary"
		}
		Copy-Item -LiteralPath $source $stage
		$queue.Enqueue((Join-Path $stage $dll))
	}
}
"DLLs shipped: " + ((Get-ChildItem "$stage\*.dll").Name -join ", ")
"DLLs left to Windows: " + (($system.Keys | Sort-Object) -join ", ")

# Engine data
Copy-ToStage "rootex.root"
# Not the editor's icon, nor the engine's test model and animation, which have licences of their own
Copy-Tree "rootex/assets" '\.ai$|/(editor\.png|terrain\.obj|anubis\.json)$'
Copy-Tree "rootex/core/renderer/shaders"
foreach ($f in "ASSAO/ASSAO.hlsl", "FXAA/FXAA3_11.h", "Flux/flux.lua", "Middleclass/middleclass.lua", "Debugger/debugger.lua") {
	Copy-ToStage "rootex/vendor/$f"
}
Copy-Tree "rootex/vendor/Narrator/narrator"

# The game. Generators, sources of effects, notes and the player's own files stay behind
Copy-ToStage "game/startup.lua"
Copy-Tree "game/stealth" '^game/stealth/(tools|levels)/|\.(py|pyc|md|efkproj)$|/__pycache__/|^game/stealth/(save|debug_settings)\.lua$|/test_[^/]*\.lua$'

# The local assets which something shipped names, and what those name in turn
$pattern = '(?<![\w/])game/assets/[\w\-\./ ()]+?\.(?:basic\.rmat|anim\.rmat|rmat|fbx|obj|gltf|glb|dae|png|jpg|dds|tga|wav|efkefc|efkmat|json|lua|hlsl|ttf|otf|rml|rcss)\b'
$texts = New-Object Collections.Queue
Get-ChildItem $stage -Recurse -File | Where-Object { $_.Extension -in ".json", ".lua", ".rmat", ".rml", ".rcss" } | ForEach-Object { $texts.Enqueue($_.FullName) }
$assets = @{}
$missing = @()
function Add-Asset($path) {
	if ($assets[$path]) { return }
	$assets[$path] = $true
	if (-not (Test-Path -LiteralPath (Join-Path $root $path) -PathType Leaf)) { $script:missing += $path; return }
	Copy-ToStage $path
	if ($path -match '\.(json|lua|rmat|rml|rcss)$') { $texts.Enqueue((Join-Path $stage $path)) }
	# A model names its textures itself, relative to its folder, and the engine reads its materials from
	# game/assets/materials/<model>/
	if ($path -match '\.(fbx|obj|gltf|glb|dae)$') {
		$stem = [IO.Path]::GetFileNameWithoutExtension($path)
		foreach ($folder in (($path -replace '/[^/]+$', '') + "/textures"), "game/assets/materials/$stem") {
			if (Test-Path -LiteralPath (Join-Path $root $folder)) {
				Get-ChildItem -LiteralPath (Join-Path $root $folder) -File | ForEach-Object { Add-Asset "$folder/$($_.Name)" }
			}
		}
	}
}
while ($texts.Count) {
	$text = [IO.File]::ReadAllText($texts.Dequeue())
	foreach ($m in [regex]::Matches($text, $pattern)) { Add-Asset $m.Value }
}
if ($missing) { Write-Warning ("Named but not found, the game must do without:`n  " + (($missing | Sort-Object) -join "`n  ")) }
if (-not ($assets.Keys -like "*.fbx")) { throw "No local models found. game/assets is needed to package the game" }

# Settings for someone else's screen: the window opens maximised at whatever size theirs is
$settings = [IO.File]::ReadAllText("$root\game\game.app.json")
$settings = $settings -replace '("window"\s*:\s*\{[^}]*?"height"\s*:\s*)\d+', '${1}720' -replace '("window"\s*:\s*\{[^}]*?"width"\s*:\s*)\d+', '${1}1280'
[IO.File]::WriteAllText("$stage\game\game.app.json", $settings)

# Read me, credits and licences
Copy-ToStage "tools/package/README.txt" "README.txt"
Copy-ToStage "tools/package/CREDITS.txt" "CREDITS.txt"
Copy-ToStage "LICENSE" "licenses/Rootex.txt"
Copy-ToStage "THIRDPARTY.md" "licenses/THIRDPARTY.md"
Copy-ToStage "ASSETS.md" "licenses/ASSETS.md"
Copy-ToStage "game/stealth/audio/CREDITS.md" "licenses/SOUNDS.md"
Get-ChildItem "$root\rootex\vendor\*\LICENSE*" | ForEach-Object {
	Copy-ToStage $_.FullName.Substring($root.Length + 1) "licenses/$($_.Directory.Name)-$($_.Name)"
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
$files = Get-ChildItem $stage -Recurse -File
"staged $($files.Count) files, {0:N0} MB" -f (($files | Measure-Object Length -Sum).Sum / 1MB)
"zip $zip, {0:N0} MB" -f ((Get-Item $zip).Length / 1MB)
