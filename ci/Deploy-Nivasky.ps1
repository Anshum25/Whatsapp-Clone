#Requires -Version 7.4
param([switch]$Watch, [string]$RepoRoot = (Split-Path $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = 'Anshum25/Whatsapp-Clone'
$state = 'D:\NIVASKY-Zulip\deploy'
$tools = "$env:LOCALAPPDATA\Android\Sdk\build-tools\36.0.0"
$signer = "$tools\apksigner.bat"
Set-Location -LiteralPath $RepoRoot
New-Item -ItemType Directory -Force -Path $state | Out-Null
$lock = [IO.File]::Open("$state\watch.lock",'OpenOrCreate','ReadWrite','None')
$linux = @('-d','NIVASKY-Zulip','-u','nivasky','--exec')
$script = (wsl.exe @linux wslpath -a ($PSScriptRoot.Replace('\','/') + '/portal.sh')).Trim()

function Publish-Nivasky {
    $run = gh run list -R $repo --workflow nivasky.yml --branch main --limit 1 --json headSha,headBranch,conclusion,event,databaseId,number | ConvertFrom-Json
    if ($run.conclusion -ne 'success' -or $run.headBranch -ne 'main' -or
        $run.event -notin 'push','workflow_dispatch') { return }
    $sha = $run.headSha
    $base = wsl.exe @linux bash $script revision
    if ($sha -eq $base) { return }
    if ($sha -notmatch '^[a-f0-9]{40}$' -or $base -notmatch '^[a-f0-9]{40}$') { throw 'Invalid revision' }
    $url = "https://github.com/$repo.git"
    git fetch --no-tags $url refs/heads/main
    if ((git rev-parse FETCH_HEAD) -ne $sha) { return }
    git merge-base --is-ancestor $base $sha
    $dir = Join-Path $state ([guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        gh run download $run.databaseId -R $repo -n nivasky-android-arm64 --dir $dir
        $apk = "$dir\NIVASKY.apk"
        $signed = "$dir\signed.apk"
        $hash = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash
        if ((Get-Content "$dir\revision.txt" -Raw).Trim() -ne $sha -or
            (Get-Content "$dir\SHA256SUMS" -Raw).Trim() -ne "$hash  NIVASKY.apk") { throw 'Bad artifact' }
        & $signer verify $apk
        $code = 278 + [int]$run.number
        $badging = & "$tools\aapt.exe" dump badging $apk
        if (!$badging[0].StartsWith("package: name='com.nivasky.chat' versionCode='$code' ")) { throw 'Unexpected package' }
        & $signer sign --ks "$HOME\.android\debug.keystore" --ks-key-alias androiddebugkey --ks-pass pass:android --key-pass pass:android --out $signed $apk
        $cert = & $signer verify --print-certs $signed
        if ($cert -notcontains 'Signer #1 certificate SHA-256 digest: 221598b687e690b38d32d6cc97eff26f29a43095a3fe08760476c743a8e41aea') { throw 'Wrong local test signer' }
        # The folder was called Zulip before it was renamed to app.
        $old = if (git ls-tree --name-only $base app/web-server) { 'app/web-server' } else { 'Zulip/web-server' }
        git diff --no-ext-diff --binary "--output=$dir\portal.patch" "${base}:$old" "${sha}:app/web-server"
        $inputDir = wsl.exe @linux wslpath -a ($dir.Replace('\','/'))
        if ((git ls-remote $url refs/heads/main).Split()[0] -ne $sha) { return }
        wsl.exe @linux bash $script $base $sha $inputDir
    } finally {
        foreach ($file in 'NIVASKY.apk','revision.txt','SHA256SUMS','signed.apk','signed.apk.idsig','portal.patch') {
            Remove-Item -LiteralPath (Join-Path $dir $file) -Force -ErrorAction SilentlyContinue
        }
        [IO.Directory]::Delete($dir)
    }
}
try {
    do {
        try { Publish-Nivasky }
        catch {
            if (!$Watch) { throw }
            Write-Warning "$(Get-Date -Format o) $_"
        }
        if ($Watch) { Start-Sleep -Seconds 120 }
    } while ($Watch)
} finally { $lock.Dispose() }
