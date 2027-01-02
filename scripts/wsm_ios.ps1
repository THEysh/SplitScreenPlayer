<#
.SYNOPSIS
  SplitScreenPlayer Windows -> WSM macOS iOS 模拟器调试、截图与无签名 IPA 打包脚本。

.DESCRIPTION
  源码保留在 Windows，工作流通过 macOS 本地 ~/SplitScreenPlayer 执行：
    .\scripts\wsm_ios.ps1             # 默认执行 up：自动判断热重载或重编译，始终保持模拟器最新
    .\scripts\wsm_ios.ps1 up          # 智能更新（仅改 lib/ 秒级热重载；改版本号/依赖/ios/ 自动重编）
    .\scripts\wsm_ios.ps1 watch       # 监听文件保存，自动保持 iOS 模拟器实时同步最新
    .\scripts\wsm_ios.ps1 sync        # 增量同步 Windows 源码到 WSM 本地盘
    .\scripts\wsm_ios.ps1 run         # 强制重新编译并启动 iOS 模拟器上的 flutter run
    .\scripts\wsm_ios.ps1 reload      # 同步并触发 Hot Reload (SIGUSR1) + 检查日志
    .\scripts\wsm_ios.ps1 restart     # 同步并触发 Hot Restart (SIGUSR2) + 检查日志
    .\scripts\wsm_ios.ps1 screenshot  # 截取当前 iOS 模拟器画面回传 Windows
    .\scripts\wsm_ios.ps1 ipa         # 构建无签名 IPA 并回传 Windows（供 tidevice/Sideloadly）
    .\scripts\wsm_ios.ps1 logs        # 查看最近日志并高亮异常/溢出
    .\scripts\wsm_ios.ps1 stop        # 停止后台 flutter run
    .\scripts\wsm_ios.ps1 status      # 查看 VM、模拟器与 flutter run 状态
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('up', 'watch', 'sync', 'run', 'reload', 'restart', 'screenshot', 'ipa', 'logs', 'stop', 'status')]
    [string]$Action = 'up',

    [string]$DeviceId = '',
    [string]$OutPath = '',
    [switch]$NoSync,
    [switch]$PubGet,
    [switch]$Foreground,
    [int]$Tail = 40
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$SshHost = 'wsm-macos'
$WsmApi = 'http://127.0.0.1:17421'
$RemoteWinMount = '/Users/wsm/winproj'
$RemoteProject = '/Users/wsm/SplitScreenPlayer'
$RemotePidFile = '/tmp/frun.pid'
$RemoteLogFile = '/Users/wsm/flutter_run.log'
$RemoteNativeHashFile = '/Users/wsm/.wsm_ios_native.sha'
$ProjectRoot = Split-Path -Parent $PSScriptRoot

function Invoke-WsmZsh {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Script,
        [switch]$PassThruExitCode
    )
    $lfScript = ($Script -replace "`r`n", "`n") + "`n"
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($lfScript))
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = $b64 | & ssh -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=10 $SshHost 'base64 -d | zsh -s'
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if (-not $PassThruExitCode -and $code -ne 0) {
        if ($output) { $output | ForEach-Object { Write-Host $_ } }
        throw "Remote zsh command failed with exit code $code."
    }
    return $output
}

function Ensure-WsmReady {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & ssh -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=3 $SshHost 'echo ok' 2>$null | Out-Null
        $sshCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($sshCode -eq 0) {
        return
    }

    Write-Host '[WSM] macOS VM 未就绪，正在唤醒（冷启动约 40~60 秒）...' -ForegroundColor Yellow
    try {
        Invoke-RestMethod -Method Post "$WsmApi/api/vm/start" -TimeoutSec 90 | Out-Null
    } catch {
        throw "无法唤醒 WSM VM（$WsmApi/api/vm/start）：$_。请确认 wsmd.exe 正在运行。"
    }

    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 2
        $ErrorActionPreference = 'Continue'
        try {
            & ssh -o BatchMode=yes -o LogLevel=ERROR -o ConnectTimeout=3 $SshHost 'echo ok' 2>$null | Out-Null
            $sshCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($sshCode -eq 0) {
            Write-Host '[WSM] macOS VM SSH 已就绪。' -ForegroundColor Green
            return
        }
    }
    throw '等待 WSM macOS SSH 超时（60s）。'
}

function Invoke-WsmSync {
    param([switch]$ForcePubGet)

    Ensure-WsmReady
    Write-Host '[WSM] 正在增量同步 Windows 源码到 macOS 本地工作区...' -ForegroundColor Cyan

    $hasMount = Invoke-WsmZsh -Script "if [ -f '$RemoteWinMount/pubspec.yaml' ]; then echo YES; else echo NO; fi"
    if (($hasMount | Select-Object -Last 1) -eq 'YES') {
        $syncScript = @"
set -e
mkdir -p '$RemoteProject'
OUT=`$(rsync -ai --delete \
  --exclude '.git/' \
  --exclude '.dart_tool/' \
  --exclude 'build/' \
  --exclude '.idea/' \
  --exclude 'ios/Pods/' \
  --exclude 'ios/.symlinks/' \
  --exclude 'ios/Flutter/ephemeral/' \
  --exclude 'macos/Pods/' \
  --exclude 'macos/Flutter/ephemeral/' \
  --exclude 'windows/flutter/ephemeral/' \
  --exclude 'linux/flutter/ephemeral/' \
  --exclude '.flutter-plugins' \
  --exclude '.flutter-plugins-dependencies' \
  --exclude '*.iml' \
  '$RemoteWinMount/' '$RemoteProject/')
echo "`$OUT"
if echo "`$OUT" | grep -qE 'pubspec\.(yaml|lock)'; then
  echo '__PUBSPEC_CHANGED__'
fi
"@
        $res = Invoke-WsmZsh -Script $syncScript
        $changedLines = @($res | Where-Object { $_ -and $_ -ne '__PUBSPEC_CHANGED__' })
        $pubspecChanged = ($res -contains '__PUBSPEC_CHANGED__')
        Write-Host ("[WSM] rsync 完成，变更文件数：{0}" -f $changedLines.Count) -ForegroundColor Green
    } else {
        Write-Host '[WSM] 未检测到 ~/winproj 挂载，自动切换为压缩包 scp 增量覆盖同步...' -ForegroundColor Yellow
        $tmpArchive = Join-Path $env:TEMP 'wsm_split_screen_sync.tgz'
        if (Test-Path $tmpArchive) { Remove-Item $tmpArchive -Force }
        Push-Location $ProjectRoot
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & tar.exe `
                --exclude=.git `
                --exclude=.dart_tool `
                --exclude=build `
                --exclude=.idea `
                --exclude=ios/Pods `
                --exclude=ios/.symlinks `
                --exclude=ios/Flutter/ephemeral `
                --exclude=macos/Pods `
                --exclude=macos/Flutter/ephemeral `
                --exclude=windows/flutter/ephemeral `
                --exclude=linux/flutter/ephemeral `
                --exclude=.flutter-plugins `
                --exclude=.flutter-plugins-dependencies `
                -czf "$tmpArchive" .
            if ($LASTEXITCODE -ne 0) {
                throw "本地打包同步归档失败（exit $LASTEXITCODE）。"
            }
            & scp -q -o LogLevel=ERROR "$tmpArchive" "${SshHost}:/tmp/wsm_sync.tgz"
            if ($LASTEXITCODE -ne 0) {
                throw "上传同步归档失败（exit $LASTEXITCODE）。"
            }
        } finally {
            $ErrorActionPreference = $prevEap
            Pop-Location
            if (Test-Path $tmpArchive) { Remove-Item $tmpArchive -Force }
        }
        Invoke-WsmZsh -Script "set -e; mkdir -p '$RemoteProject'; tar -xzf /tmp/wsm_sync.tgz -C '$RemoteProject'; rm -f /tmp/wsm_sync.tgz" | Out-Null
        $pubspecChanged = $false
        Write-Host '[WSM] 压缩包同步完成。' -ForegroundColor Green
    }

    if ($ForcePubGet -or $pubspecChanged) {
        Write-Host '[WSM] 检测到依赖变更，执行 flutter pub get...' -ForegroundColor Cyan
        Invoke-WsmZsh -Script "cd '$RemoteProject' && flutter pub get" | ForEach-Object { Write-Host $_ }
    }
    # 防止 Windows project.pbxproj 中的 SPM 残留引用导致 Xcode 26 在 Resolve Package Graph 卡死
    Invoke-WsmZsh -Script "if [ -f ~/fix-spm.py ]; then python3 ~/fix-spm.py >/dev/null 2>&1 || true; fi" | Out-Null
}

function Resolve-SimulatorId {
    param([string]$RequestedId)

    $detectScript = @"
REQ='$RequestedId'
if [ -n "`$REQ" ]; then
  TARGET="`$REQ"
else
  TARGET=`$(xcrun simctl list devices booted | grep -Eo '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | head -n 1)
  if [ -z "`$TARGET" ]; then
    TARGET=`$(xcrun simctl list devices available | grep -E 'iPhone 17 Pro ' | grep -Eo '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | head -n 1)
  fi
  if [ -z "`$TARGET" ]; then
    TARGET=`$(xcrun simctl list devices available | grep -E 'iPhone ' | grep -Eo '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' | tail -n 1)
  fi
fi
if [ -z "`$TARGET" ]; then
  exit 1
fi
if ! xcrun simctl list devices booted | grep -q "`$TARGET"; then
  xcrun simctl boot "`$TARGET" >/dev/null 2>&1 || true
fi
sudo -n launchctl asuser 501 open -a Simulator >/dev/null 2>&1 || true
xcrun simctl bootstatus "`$TARGET" -b >/dev/null 2>&1 || true
echo "`$TARGET"
"@
    $id = (Invoke-WsmZsh -Script $detectScript | Select-Object -Last 1).Trim()
    if (-not $id) {
        throw '未在 WSM macOS 上找到可用的 iPhone 模拟器。'
    }
    return $id
}

function Show-LogCheck {
    param([int]$Lines = 35)
    $logOut = Invoke-WsmZsh -Script "if [ -f '$RemoteLogFile' ]; then tail -n $Lines '$RemoteLogFile'; else echo '(无日志文件)'; fi"
    $logOut | ForEach-Object { Write-Host $_ }
    $errors = @($logOut | Where-Object { $_ -match 'EXCEPTION CAUGHT|RenderFlex overflowed|Unhandled Exception|Error:' })
    if ($errors.Count -gt 0) {
        Write-Host "`n[WSM 告警] 最近日志中检测到异常/溢出：" -ForegroundColor Red
        $errors | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    }
}

function Invoke-WsmRun {
    Ensure-WsmReady
    if (-not $NoSync) {
        Invoke-WsmSync -ForcePubGet:$PubGet
    }
    $simId = Resolve-SimulatorId -RequestedId $DeviceId
    Write-Host "[WSM] 目标 iOS 模拟器：$simId" -ForegroundColor Cyan

    if ($Foreground) {
        Write-Host '[WSM] 以前台交互模式启动 flutter run（按 r 热重载，R 热重启，q 退出）...' -ForegroundColor Green
        & ssh -t $SshHost "sudo -n launchctl asuser 501 sudo -n -u wsm /bin/zsh -c 'source ~/.zshenv; cd $RemoteProject; exec flutter run -d $simId --pid-file $RemotePidFile'"
        return
    }

    $startScript = @"
set -e
if [ -f '$RemotePidFile' ]; then
  OLD_PID=`$(cat '$RemotePidFile' 2>/dev/null || true)
  if [ -n "`$OLD_PID" ] && kill -0 "`$OLD_PID" 2>/dev/null; then
    kill "`$OLD_PID" 2>/dev/null || true
    sleep 1
  fi
  rm -f '$RemotePidFile'
fi
: > '$RemoteLogFile'
sudo -n launchctl asuser 501 open -a Simulator >/dev/null 2>&1 || true
nohup sudo -n launchctl asuser 501 sudo -n -u wsm /bin/zsh -c "source ~/.zshenv; cd '$RemoteProject'; exec flutter run -d '$simId' --pid-file '$RemotePidFile'" > '$RemoteLogFile' 2>&1 < /dev/null &
BG_PID=`$!
for i in {1..90}; do
  if [ -f '$RemotePidFile' ]; then
    echo "READY:`$(cat '$RemotePidFile')"
    exit 0
  fi
  if ! kill -0 "`$BG_PID" 2>/dev/null; then
    echo "EXITED_EARLY"
    tail -n 30 '$RemoteLogFile' 2>/dev/null || true
    exit 1
  fi
  sleep 2
done
echo "TIMEOUT"
tail -n 30 '$RemoteLogFile' 2>/dev/null || true
exit 1
"@
    Write-Host '[WSM] 正在后台启动 flutter run（等待应用就绪）...' -ForegroundColor Cyan
    $res = Invoke-WsmZsh -Script $startScript
    Save-RemoteNativeHash
    Write-Host ("[WSM] 启动结果：{0}" -f ($res | Select-Object -Last 1)) -ForegroundColor Green
    Show-LogCheck -Lines 25
}

function Get-RemoteNativeHashScript {
    return @"
cd '$RemoteProject'
{
  [ -f pubspec.yaml ] && cat pubspec.yaml
  [ -f pubspec.lock ] && cat pubspec.lock
  [ -f ios/Podfile ] && cat ios/Podfile
  [ -f ios/Runner/Info.plist ] && cat ios/Runner/Info.plist
  find ios/Runner -maxdepth 3 \( -name '*.swift' -o -name '*.m' -o -name '*.h' -o -name '*.plist' -o -name '*.entitlements' \) -type f 2>/dev/null | sort | xargs cat 2>/dev/null || true
} | shasum -a 256 | awk '{print `$1}'
"@
}

function Save-RemoteNativeHash {
    $hashScript = (Get-RemoteNativeHashScript) + "`n"
    Invoke-WsmZsh -Script @"
HASH=`$($hashScript)
echo "`$HASH" > '$RemoteNativeHashFile'
"@ | Out-Null
}

function Invoke-WsmUp {
    Ensure-WsmReady
    if (-not $NoSync) {
        Invoke-WsmSync -ForcePubGet:$PubGet
    }

    $hashCmd = Get-RemoteNativeHashScript
    $checkScript = @"
CUR_HASH=`$($hashCmd)
OLD_HASH=`$(cat '$RemoteNativeHashFile' 2>/dev/null || echo '')
ALIVE='NO'
if [ -f '$RemotePidFile' ]; then
  PID=`$(cat '$RemotePidFile' 2>/dev/null || true)
  if [ -n "`$PID" ] && kill -0 "`$PID" 2>/dev/null; then
    ALIVE='YES'
  fi
fi
if [ "`$ALIVE" != 'YES' ]; then
  echo 'MODE:RUN:NOT_RUNNING'
elif [ "`$CUR_HASH" != "`$OLD_HASH" ]; then
  echo 'MODE:RUN:NATIVE_CHANGED'
else
  echo 'MODE:RELOAD'
fi
"@
    $decision = (Invoke-WsmZsh -Script $checkScript | Select-Object -Last 1).Trim()
    switch ($decision) {
        'MODE:RELOAD' {
            Write-Host '[WSM] 仅检测到 Dart 代码变更，执行秒级 Hot Reload...' -ForegroundColor Cyan
            $script:NoSync = $true
            Invoke-WsmSignal -Signal 'USR1' -Label 'Hot Reload'
        }
        'MODE:RUN:NATIVE_CHANGED' {
            Write-Host '[WSM] 检测到 pubspec.yaml（版本号/依赖）或 ios/ 原生配置变更，自动重新编译安装...' -ForegroundColor Yellow
            Invoke-WsmZsh -Script "cd '$RemoteProject' && flutter pub get" | ForEach-Object { Write-Host $_ }
            $script:NoSync = $true
            Invoke-WsmRun
        }
        default {
            Write-Host '[WSM] 模拟器应用未运行，自动编译并启动最新版本...' -ForegroundColor Cyan
            $script:NoSync = $true
            Invoke-WsmRun
        }
    }
}

function Get-LocalSourceFingerprint {
    $files = @()
    $pub = Join-Path $ProjectRoot 'pubspec.yaml'
    if (Test-Path $pub) { $files += Get-Item $pub }
    foreach ($dir in @('lib', 'ios')) {
        $p = Join-Path $ProjectRoot $dir
        if (Test-Path $p) {
            $files += Get-ChildItem -Path $p -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -notmatch '\\ios\\(Pods|\.symlinks|Flutter\\ephemeral)\\' }
        }
    }
    $lines = $files | Sort-Object FullName | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)|$($_.Length)" }
    return ($lines -join "`n")
}

function Invoke-WsmWatch {
    Write-Host '[WSM] 启动实时监听模式（保存 lib/、pubspec.yaml 或 ios/ 自动同步更新模拟器，按 Ctrl+C 退出）...' -ForegroundColor Green
    Invoke-WsmUp
    $lastFp = Get-LocalSourceFingerprint
    while ($true) {
        Start-Sleep -Milliseconds 1200
        $curFp = Get-LocalSourceFingerprint
        if ($curFp -ne $lastFp) {
            $lastFp = $curFp
            Write-Host ("`n[WSM {0}] 检测到代码保存，自动更新 iOS 模拟器..." -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Cyan
            try {
                $script:NoSync = $false
                Invoke-WsmUp
            } catch {
                Write-Host "[WSM] 自动更新出错：$_" -ForegroundColor Red
            }
        }
    }
}

function Invoke-WsmSignal {
    param(
        [ValidateSet('USR1', 'USR2')]
        [string]$Signal,
        [string]$Label
    )
    Ensure-WsmReady
    if (-not $NoSync) {
        Invoke-WsmSync -ForcePubGet:$PubGet
    }

    $sigScript = @"
if [ ! -f '$RemotePidFile' ]; then
  echo 'NO_PID'
  exit 1
fi
PID=`$(cat '$RemotePidFile')
if ! kill -0 "`$PID" 2>/dev/null; then
  echo "DEAD:`$PID"
  exit 1
fi
BEFORE=`$(wc -l < '$RemoteLogFile' 2>/dev/null | tr -d ' ' || echo 0)
kill -$Signal "`$PID"
sleep 2
echo "SENT:${Signal}:`$PID"
tail -n +`$((BEFORE + 1)) '$RemoteLogFile' 2>/dev/null || tail -n 20 '$RemoteLogFile'
"@
    $res = Invoke-WsmZsh -Script $sigScript -PassThruExitCode
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[WSM] 未检测到运行中的 flutter run（$($res -join ' ')），请先执行：.\scripts\wsm_ios.ps1 run" -ForegroundColor Red
        exit 1
    }
    Write-Host "[WSM] 已触发 $Label ($Signal)：" -ForegroundColor Green
    $res | Where-Object { $_ -notmatch '^SENT:' } | ForEach-Object { Write-Host $_ }
    $errors = @($res | Where-Object { $_ -match 'EXCEPTION CAUGHT|RenderFlex overflowed|Unhandled Exception|Error:' })
    if ($errors.Count -gt 0) {
        Write-Host "`n[WSM 告警] 本次重载日志检测到异常/溢出：" -ForegroundColor Red
        $errors | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    }
}

function Invoke-WsmScreenshot {
    Ensure-WsmReady
    $targetPath = if ($OutPath) { $OutPath } else { Join-Path $ProjectRoot 'build\ios\sim_screenshot.png' }
    $targetDir = Split-Path -Parent $targetPath
    if ($targetDir -and -not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    $remoteShot = '/tmp/wsm_ios_shot.png'
    Invoke-WsmZsh -Script "xcrun simctl io booted screenshot '$remoteShot'" | Out-Null
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & scp -q -o LogLevel=ERROR "${SshHost}:${remoteShot}" "$targetPath"
        $scpCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($scpCode -ne 0) {
        throw "拉取模拟器截图失败（exit $scpCode）。"
    }
    Write-Host "[WSM] 模拟器截图已保存：$targetPath" -ForegroundColor Green
}

function Invoke-WsmIpa {
    Ensure-WsmReady
    if (-not $NoSync) {
        Invoke-WsmSync -ForcePubGet:$true
    }

    $targetIpa = if ($OutPath) { $OutPath } else { Join-Path $ProjectRoot 'build\ios\SplitScreenPlayer-unsigned.ipa' }
    $targetDir = Split-Path -Parent $targetIpa
    if ($targetDir -and -not (Test-Path $targetDir)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    }

    Write-Host '[WSM] 开始在 macOS 本地构建 iOS Release（无签名 IPA）...' -ForegroundColor Cyan
    $ipaScript = @"
set -e
cd '$RemoteProject'
flutter build ios --release --no-codesign
rm -rf build/ios/ipa_unsigned
mkdir -p build/ios/ipa_unsigned/Payload
cp -R build/ios/iphoneos/Runner.app build/ios/ipa_unsigned/Payload/
cd build/ios/ipa_unsigned
zip -qry SplitScreenPlayer-unsigned.ipa Payload
ls -lh SplitScreenPlayer-unsigned.ipa
"@
    Invoke-WsmZsh -Script $ipaScript | ForEach-Object { Write-Host $_ }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & scp -q -o LogLevel=ERROR "${SshHost}:${RemoteProject}/build/ios/ipa_unsigned/SplitScreenPlayer-unsigned.ipa" "$targetIpa"
        $scpCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($scpCode -ne 0) {
        throw "拉取无签名 IPA 失败（exit $scpCode）。"
    }
    Write-Host "`n[WSM] 无签名 IPA 已生成：$targetIpa" -ForegroundColor Green
    Write-Host "真机安装参考：" -ForegroundColor Cyan
    Write-Host "  1) Sideloadly：拖入上述 .ipa 签名安装"
    Write-Host "  2) tidevice（已签名包）：tidevice install `"$targetIpa`""
}

function Invoke-WsmStop {
    Ensure-WsmReady
    $res = Invoke-WsmZsh -Script @"
if [ -f '$RemotePidFile' ]; then
  PID=`$(cat '$RemotePidFile')
  if kill -0 "`$PID" 2>/dev/null; then
    kill "`$PID" 2>/dev/null || true
    echo "STOPPED:`$PID"
  else
    echo "STALE_PID:`$PID"
  fi
  rm -f '$RemotePidFile'
else
  echo 'NOT_RUNNING'
fi
"@
    Write-Host "[WSM] $($res -join ' ')" -ForegroundColor Yellow
}

function Invoke-WsmStatus {
    Ensure-WsmReady
    $res = Invoke-WsmZsh -Script @"
echo '=== Flutter / CocoaPods ==='
which flutter pod || true
echo '=== Booted Simulators ==='
xcrun simctl list devices booted | grep -E 'iPhone|iPad|Booted' || echo '(无运行中的模拟器)'
echo '=== SMB Mount ==='
if [ -f '$RemoteWinMount/pubspec.yaml' ]; then echo 'winproj: MOUNTED'; else echo 'winproj: NOT_MOUNTED (will fallback to tar over SSH)'; fi
echo '=== flutter run PID ==='
if [ -f '$RemotePidFile' ] && kill -0 `$(cat '$RemotePidFile') 2>/dev/null; then
  echo "RUNNING (PID `$(cat '$RemotePidFile'))"
else
  echo 'NOT_RUNNING'
fi
"@
    $res | ForEach-Object { Write-Host $_ }
}

switch ($Action) {
    'up'         { Invoke-WsmUp }
    'watch'      { Invoke-WsmWatch }
    'sync'       { Invoke-WsmSync -ForcePubGet:$PubGet }
    'run'        { Invoke-WsmRun }
    'reload'     { Invoke-WsmSignal -Signal 'USR1' -Label 'Hot Reload' }
    'restart'    { Invoke-WsmSignal -Signal 'USR2' -Label 'Hot Restart' }
    'screenshot' { Invoke-WsmScreenshot }
    'ipa'        { Invoke-WsmIpa }
    'logs'       { Ensure-WsmReady; Show-LogCheck -Lines $Tail }
    'stop'       { Invoke-WsmStop }
    'status'     { Invoke-WsmStatus }
}
