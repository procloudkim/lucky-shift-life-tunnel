param([ValidateRange(1, 32)][int]$Jobs = 8)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$toolRoot = Join-Path $projectRoot 'build/toolchains/web11'
$engineRoot = Join-Path $toolRoot 'godot'
$sdkRoot = Join-Path $toolRoot 'emsdk'
$buildPython = Join-Path $toolRoot 'python/Scripts/python.exe'
$engineCommit = '5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88'
$patchPaths = @('godot47-single-thread-groups.patch', 'godot47-web-sample-loops.patch') | ForEach-Object { Join-Path $PSScriptRoot ('patches/' + $_) }
# All downloaded tools and generated binaries remain under the ignored build directory.
New-Item -ItemType Directory -Force $toolRoot | Out-Null
if (!(Test-Path $buildPython)) {
    python -m venv (Join-Path $toolRoot 'python')
    if ($LASTEXITCODE -ne 0) { throw 'Cannot create build Python' }
    & $buildPython -m pip install scons==4.10.0
    if ($LASTEXITCODE -ne 0) { throw 'Cannot install SCons' }
}
if (!(Test-Path (Join-Path $sdkRoot 'emsdk.py'))) {
    git clone --depth 1 https://github.com/emscripten-core/emsdk.git $sdkRoot
    if ($LASTEXITCODE -ne 0) { throw 'Cannot clone Emscripten SDK' }
}
& $buildPython (Join-Path $sdkRoot 'emsdk.py') install 4.0.20
if ($LASTEXITCODE -ne 0) { throw 'Cannot install pinned Emscripten' }
& $buildPython (Join-Path $sdkRoot 'emsdk.py') activate 4.0.20
if ($LASTEXITCODE -ne 0) { throw 'Cannot activate Emscripten' }
if (!(Test-Path (Join-Path $engineRoot '.git'))) {
    git init $engineRoot
    if ($LASTEXITCODE -ne 0) { throw 'Cannot initialize engine source' }
    git -C $engineRoot remote add origin https://github.com/godotengine/godot.git
    git -C $engineRoot fetch --depth 1 origin $engineCommit
    if ($LASTEXITCODE -ne 0) { throw 'Cannot fetch pinned engine' }
    git -C $engineRoot checkout --detach FETCH_HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Cannot check out pinned engine' }
}
if ((git -C $engineRoot rev-parse HEAD) -ne $engineCommit) { throw 'Unexpected engine commit; source left untouched' }
foreach ($patchPath in $patchPaths) {
    git -C $engineRoot apply --ignore-space-change --reverse --check $patchPath 2>$null
    if ($LASTEXITCODE -ne 0) {
        git -C $engineRoot apply --ignore-space-change --check $patchPath
        if ($LASTEXITCODE -ne 0) { throw 'Unexpected source changes; patch not applied' }
        git -C $engineRoot apply --ignore-space-change $patchPath
        if ($LASTEXITCODE -ne 0) { throw 'Cannot apply pinned Web runtime fixes' }
    }
}
& (Join-Path $sdkRoot 'emsdk_env.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Cannot configure local SDK environment' }
& $buildPython -m SCons -C $engineRoot platform=web target=template_release threads=no production=yes lto=thin -j $Jobs
if ($LASTEXITCODE -ne 0) { throw 'Web template build failed' }
Get-ChildItem (Join-Path $engineRoot 'bin') -Filter '*.zip' | Select-Object FullName,Length
