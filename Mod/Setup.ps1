#requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Uninstall,
    [string]$Game,
    [string]$SaveFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'BastardBonds\Save')
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$pkg=Split-Path -Parent $PSScriptRoot
$archiveHash='C1FAB26AD02EADF7CAE8C86E3C57D25F7DE0A432A8FBC2D1C1CC47684B6C2448'
$url='https://github.com/AmiasB/BastardBonds-CN/releases/download/v1.1.6/BastardBonds_CN.zip'
function Get-Hash($path){
    if(!(Test-Path -LiteralPath $path)){return ''}
    $f=Get-Item -LiteralPath $path -Force
    if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "文件路径异常，已停止操作。$path"}
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
}
function Confirm-Hash($path,$expected){
    if(!$expected -or (Get-Hash $path) -ne $expected){throw "版本不匹配或文件不完整。$path"}
}
function Confirm-Closed {
    if(Get-Process -Name BB,BBTest -ErrorAction SilentlyContinue){throw '请先退出 Bastard Bonds 再操作。'}
}
function Confirm-Directory($path) {
    if(Test-Path -LiteralPath $path){
        $dir=Get-Item -LiteralPath $path -Force
        if(!$dir.PSIsContainer -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "请检查目录是否为链接。$path"}
    }
}
function New-Folder($dir){
    Confirm-Directory $dir
    [void][IO.Directory]::CreateDirectory($dir)
}
function Find-GameFolder {
    $roots=@($pkg,(Split-Path $pkg -Parent))
    $steam=(Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if(!$steam){$steam=(Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath}
    if($steam){
        $roots+="$steam\steamapps\common\Bastard Bonds"
        $vdf="$steam\steamapps\libraryfolders.vdf"
        if(Test-Path -LiteralPath $vdf){
            foreach($line in [IO.File]::ReadAllLines($vdf)){
                if($line -match '^\s*"path"\s+"(.+)"'){
                    $roots+=($Matches[1].Replace('\\','\')+'\steamapps\common\Bastard Bonds')
                }
            }
        }
    }
    $found=@($roots|Where-Object {$_ -and (Test-Path -LiteralPath "$_\BB.exe")}|ForEach-Object {(Get-Item -LiteralPath $_).FullName}|Sort-Object -Unique)
    if($found.Count -eq 1){
        Write-Host "找到游戏目录  $($found[0])"
        if((Read-Host '回车确认，输入 N 另选目录') -notmatch '^[Nn]'){return $found[0]}
    }
    Add-Type -AssemblyName System.Windows.Forms
    $box=New-Object System.Windows.Forms.OpenFileDialog
    $box.Title='选择 Steam 游戏目录里的 BB.exe'
    $box.Filter='Bastard Bonds|BB.exe'
    try{
        if($box.ShowDialog() -ne 'OK'){throw '已取消选择。'}
        Split-Path $box.FileName -Parent
    }finally{$box.Dispose()}
}
function Copy-Saves($from,$to){
    if(!(Test-Path -LiteralPath $from)){return}
    Confirm-Directory $from
    New-Folder $to
    foreach($f in Get-ChildItem -LiteralPath $from -Force){
        $dest=Join-Path $to $f.Name
        if($f.PSIsContainer){Copy-Saves $f.FullName $dest}
        else{
            $hash=Get-Hash $f.FullName
            [IO.File]::Copy($f.FullName,$dest)
            Confirm-Hash $dest $hash
        }
    }
}
function Get-CNTools {
    $tool="$Game\BastardBonds_CN\cn_patch"
    if($mode -eq 'cn' -and (Get-Hash "$tool\xdelta3.exe") -eq $m.tools.'xdelta3.exe'){
        [IO.File]::Copy("$tool\xdelta3.exe","$stage\xdelta3.exe")
        Confirm-Hash "$stage\xdelta3.exe" $m.tools.'xdelta3.exe'
        return $stage
    }
    $zip="$pkg\BastardBonds_CN.zip"
    if(!(Test-Path -LiteralPath $zip)){
        Write-Host '正在从 AmiasB 的 GitHub 下载简体中文补丁 v1.1.6（约 3 MB）…'
        $zip="$stage\BastardBonds_CN.zip"
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        try{Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip -TimeoutSec 90}
        catch{throw "下载失败。请自行下载 $url 并放到安装脚本旁，保留文件名 BastardBonds_CN.zip。"}
    }
    Confirm-Hash $zip $archiveHash
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,"$stage\CN")
    $tool="$stage\CN\BastardBonds_CN\cn_patch"
    foreach($n in $m.tools.PSObject.Properties.Name){Confirm-Hash "$tool\$n" $m.tools.$n}
    return $tool
}
function Apply-Diff($base,$delta,$dest,$expected) {
    & "$tool\xdelta3.exe" -d -s $base $delta $dest
    if($LASTEXITCODE){throw "无法生成补丁文件。$dest"}
    Confirm-Hash $dest $expected
}
function Prepare-Payload {
    $tool=Get-CNTools
    $baseDir=$data
    if($mode -eq 'plain'){
        Write-Host '正在准备汉化程序、字体和帮助图…'
        $baseDir="$stage\Base"
        New-Folder "$baseDir\Managed"
        & "$tool\patcher.exe" "$data\$main" "$tool\BB_CN.dll" "$tool\literals.tsv" "$baseDir\$main" "$data\Managed" | Out-Null
        if($LASTEXITCODE){throw '汉化补丁处理失败。'}
        Confirm-Hash "$baseDir\$main" $m.cn.$main
        Apply-Diff "$data\$audio" "$tool\font.vcdiff" "$baseDir\$audio" $m.cn.$audio
        foreach($num in 4,5){
            $n="sharedassets$num.assets"
            Apply-Diff "$data\$n" "$tool\help$num.vcdiff" "$ready\$n" $m.final.$n
        }
        [IO.File]::Copy("$tool\BB_CN.dll","$ready\Managed\BB_CN.dll")
        [IO.Directory]::Move("$tool\dict","$baseDir\BB_CN")
    }
    Write-Host '正在合并界面、战斗、中文润色与音乐补丁…'
    Apply-Diff "$baseDir\$main" "$PSScriptRoot\Delta\core.vcdiff" "$ready\$main" $m.final.$main
    Apply-Diff "$baseDir\$audio" "$PSScriptRoot\Delta\music.vcdiff" "$ready\$audio" $m.final.$audio
    foreach($n in $names){
        if($n.StartsWith('BB_CN\')){
            Confirm-Hash "$baseDir\$n" $m.cn.$n
            $file=[IO.Path]::GetFileName($n)
            Apply-Diff "$baseDir\$n" "$PSScriptRoot\Delta\$file.vcdiff" "$ready\$n" $m.final.$n
        }elseif(!$m.cn.$n){
            [IO.File]::Copy("$PSScriptRoot\Files\$n","$ready\$n")
        }
        if($initial.$n -ne $m.final.$n){Confirm-Hash "$ready\$n" $m.final.$n}
    }
}
function Set-VerifiedFile($from,$to,$old,$new) {
    Confirm-Closed
    if((Get-Hash $to) -ne [string]$old){throw "检测到文件变动，停止覆盖。$to"}
    if(!$new){
        [IO.File]::Move($to,"$stage\$([guid]::NewGuid()).removed")
    }else{
        Confirm-Hash $from $new
        $temp="$stage\$([guid]::NewGuid()).tmp"
        [IO.File]::Copy($from,$temp)
        Confirm-Hash $temp $new
        if($old){[IO.File]::Replace($temp,$to,"$temp.old")}
        else{[IO.File]::Move($temp,$to)}
        Confirm-Hash $to $new
    }
}
function Restore-Original {
    $restore=@()
    foreach($n in $names){
        $now=Get-Hash "$data\$n"
        if($now -eq [string]$initial.$n){continue}
        if($now -and $now -ne $m.final.$n){throw "存在其他版本或人工修改，已保留文件。请检查 $data\$n 及备份 $snapshot"}
        if($initial.$n){Confirm-Hash "$snapshot\Original\$n" $initial.$n}
        $restore+=@{name=$n;current=$now}
    }
    foreach($entry in $restore){
        $n=$entry.name
        Set-VerifiedFile "$snapshot\Original\$n" "$data\$n" $entry.current $initial.$n
    }
    foreach($n in $names){if((Get-Hash "$data\$n") -ne [string]$initial.$n){throw "还原校验失败。$n"}}
    foreach($n in 'BBQoL.Music','BB_CN'){
        if((Test-Path -LiteralPath "$snapshot\new-$n") -and (Test-Path -LiteralPath "$data\$n") -and !(Get-ChildItem -LiteralPath "$data\$n" -Force)){[IO.Directory]::Delete("$data\$n")}
    }
    [IO.File]::Delete($active)
}
function Install-Edition {
    if(Test-Path -LiteralPath $active){
        [void](Get-Hash $active)
        $id=[IO.File]::ReadAllText($active)
        if($id -notmatch '^Release-1\.0\.0-\d{8}-\d{9}-(cn|plain)$'){throw '安装记录异常，请检查 BBQoL_backup。'}
        $mode=$Matches[1]
        $initial=$m.$mode
        $snapshot="$back\$id"
        Confirm-Directory $snapshot
        Confirm-Directory "$snapshot\Original"
        if(!$Uninstall){
            foreach($n in $names){
                if((Get-Hash "$data\$n") -ne $m.final.$n){throw '安装记录存在，但文件有变化。请先退出游戏并使用本包的卸载脚本还原。'}
            }
            Write-Host '当前版本已安装，文件校验通过。' -ForegroundColor Green
            return
        }
        Restore-Original
        Write-Host "已恢复安装前的版本，存档和备份已保留。$snapshot" -ForegroundColor Green
        return
    }
    if($Uninstall){Write-Host '没有找到此安装包的记录，未改动游戏。';return}
    $hash=Get-Hash "$data\$main"
    if($hash -eq $m.cn.$main){$mode='cn'}
    elseif($hash -eq $m.plain.$main){$mode='plain'}
    else{throw '当前主程序不匹配。支持 Steam 1.2.9 原版或仅装 AmiasB 简中 1.1.6 的版本，请先还原其他 MOD。'}
    $initial=$m.$mode
    foreach($n in $names){
        if((Get-Hash "$data\$n") -ne [string]$initial.$n){throw "版本不符或与已有 MOD 冲突，未覆盖文件。$data\$n"}
    }
    foreach($n in $m.patch.PSObject.Properties.Name){Confirm-Hash "$PSScriptRoot\Delta\$n" $m.patch.$n}
    foreach($n in $names){if(!$m.cn.$n){Confirm-Hash "$PSScriptRoot\Files\$n" $m.final.$n}}
    foreach($dir in 'Managed','BB_CN','BBQoL.Music'){New-Folder "$ready\$dir"}
    Prepare-Payload
    Confirm-Closed
    Write-Host '正在备份将要替换的文件及两处已有的存档…'
    $id='Release-1.0.0-'+(Get-Date -Format 'yyyyMMdd-HHmmssfff')+"-$mode"
    $snapshot="$back\$id"
    if(Test-Path -LiteralPath $snapshot){throw '备份目录已存在。'}
    New-Folder $back
    New-Folder $snapshot
    foreach($n in $initial.PSObject.Properties.Name){
        New-Folder (Split-Path "$snapshot\Original\$n" -Parent)
        [IO.File]::Copy("$data\$n","$snapshot\Original\$n")
        Confirm-Hash "$snapshot\Original\$n" $initial.$n
    }
    Copy-Saves "$Game\Save" "$snapshot\GameSave"
    Copy-Saves $SaveFolder "$snapshot\UserSave"
    Confirm-Closed
    [IO.File]::WriteAllText("$stage\record",$id)
    [IO.File]::Move("$stage\record",$active)
    try{
        foreach($n in 'BBQoL.Music','BB_CN'){
            if(!(Test-Path -LiteralPath "$data\$n")){
                [IO.File]::WriteAllText("$snapshot\new-$n",'')
                New-Folder "$data\$n"
            }
        }
        foreach($n in $names){
            if($initial.$n -ne $m.final.$n){Set-VerifiedFile "$ready\$n" "$data\$n" $initial.$n $m.final.$n}
        }
        foreach($n in $names){Confirm-Hash "$data\$n" $m.final.$n}
    }catch{
        $failure=$_.Exception.Message
        Write-Warning "安装未完成，正在回退。若游戏已启动，请先退出后运行卸载脚本。备份在 $snapshot"
        Restore-Original
        throw $failure
    }
    Write-Host "安装成功。请从 Steam 启动游戏。备份在 $snapshot" -ForegroundColor Green
    Write-Host '铁血模式默认关闭，可在标题画面的游戏选项底部开启。'
}
try{
    Confirm-Closed
    Confirm-Hash "$PSScriptRoot\Manifest.json" '4DB9B0F5DE8D892DB5443AB2B6937A2046E1CC5C3BD23EBE2EEA883485F47DFB'
    $m=Get-Content -LiteralPath "$PSScriptRoot\Manifest.json" -Raw -Encoding UTF8|ConvertFrom-Json
    if(!$Game){$Game=Find-GameFolder}
    $Game=(Get-Item -LiteralPath $Game).FullName
    Confirm-Hash "$Game\BB.exe" $m.game
    $data="$Game\BB_Data"
    $back="$data\BBQoL_backup"
    $active="$back\Release-1.0.0.txt"
    $main='Managed\Assembly-CSharp.dll'
    $audio='sharedassets0.assets'
    $names=@($m.final.PSObject.Properties.Name|Where-Object {$_ -ne $main})+@($main)
    foreach($dir in $Game,$data,"$data\Managed","$data\BB_CN","$data\BBQoL.Music",$back){Confirm-Directory $dir}
    $stage=Join-Path $data ('BBQoL-setup-'+[guid]::NewGuid().ToString('N'))
    if(Test-Path -LiteralPath $stage){throw '临时目录冲突。'}
    New-Folder $stage
    try{
        $ready="$stage\Ready"
        Install-Edition
    }finally{
        if((Get-Item -LiteralPath $stage).Parent.FullName -eq $data -and (Split-Path $stage -Leaf) -match '^BBQoL-setup-[a-f0-9]{32}$'){
            Confirm-Directory $stage
            Remove-Item -LiteralPath $stage -Recurse -Force
        }
    }
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}
