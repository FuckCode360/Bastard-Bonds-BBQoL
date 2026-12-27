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
function Confirm-CNArchive {
    $zip="$pkg\BastardBonds_CN.zip"
    Write-Host '正在校验随包附带的 AmiasB 简体中文补丁 v1.1.6…'
    if((Get-Hash $zip) -ne $archiveHash){
        throw '内置汉化包缺失或校验失败。请重新完整解压外层安装包，保留 Install.cmd 旁的 BastardBonds_CN.zip，不要再解压内层文件。'
    }
    return $zip
}
function Get-CNTools {
    $zip=Confirm-CNArchive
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
function Prepare-Core($source) {
    $inputFile="$source\$main"
    Confirm-Hash $inputFile $initial.$main
    if($mode -eq 'plain'){
        New-Folder "$stage\Base\Managed"
        & "$tool\patcher.exe" $inputFile "$tool\BB_CN.dll" "$tool\literals.tsv" "$stage\Base\$main" "$data\Managed" | Out-Null
        if($LASTEXITCODE){throw '汉化补丁处理失败。'}
        $inputFile="$stage\Base\$main"
        Confirm-Hash $inputFile $m.cn.$main
    }
    Apply-Diff $inputFile "$PSScriptRoot\Delta\core.vcdiff" "$ready\$main" $m.final.$main
}
function Prepare-Payload {
    $tool=Get-CNTools
    Prepare-Core $data
    $baseDir=$data
    if($mode -eq 'plain'){
        Write-Host '正在准备汉化字体和帮助图…'
        $baseDir="$stage\Base"
        Apply-Diff "$data\$audio" "$tool\font.vcdiff" "$baseDir\$audio" $m.cn.$audio
        foreach($num in 4,5){
            $n="sharedassets$num.assets"
            Apply-Diff "$data\$n" "$tool\help$num.vcdiff" "$ready\$n" $m.final.$n
        }
        [IO.File]::Copy("$tool\BB_CN.dll","$ready\Managed\BB_CN.dll")
        [IO.Directory]::Move("$tool\dict","$baseDir\BB_CN")
    }
    Write-Host '正在合并界面、战斗、中文润色与音乐补丁…'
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
        if($now -and $now -ne $m.final.$n -and $now -notin $m.previous.$n){throw "存在其他版本或人工修改，已保留文件。请检查 $data\$n 及备份 $snapshot"}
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
# Keep the first install's Original snapshot and marker for uninstall.
function Update-Edition {
    New-Folder "$ready\Managed"
    $changed=@($plugin)
    if($legacy.$main -ne $m.final.$main){
        $changed+=$main
        $tool=Get-CNTools
        Confirm-Hash "$PSScriptRoot\Delta\core.vcdiff" $m.patch.'core.vcdiff'
        Confirm-Directory "$snapshot\Original\Managed"
        Prepare-Core "$snapshot\Original"
    }else{
        [void](Confirm-CNArchive)
    }
    [IO.File]::Copy("$PSScriptRoot\Files\$plugin","$ready\$plugin")
    Confirm-Hash "$ready\$plugin" $m.final.$plugin
    $copy="$snapshot\Update-$(Get-Date -Format 'yyyyMMdd-HHmmssfff')"
    if(Test-Path -LiteralPath $copy){throw '升级备份目录已存在。'}
    New-Folder "$copy\Managed"
    foreach($n in $plugin,$main){
        [IO.File]::Copy("$data\$n","$copy\$n")
        Confirm-Hash "$copy\$n" $legacy.$n
    }
    Copy-Saves "$Game\Save" "$copy\GameSave"
    Copy-Saves $SaveFolder "$copy\UserSave"
    try{
        foreach($n in $changed){Set-VerifiedFile "$ready\$n" "$data\$n" $legacy.$n $m.final.$n}
        foreach($n in $names){Confirm-Hash "$data\$n" $m.final.$n}
    }catch{
        $failure=$_.Exception.Message
        Write-Warning "升级未完成，正在回退到旧版。备份在 $copy"
        [array]::Reverse($changed)
        foreach($n in $changed){
            if((Get-Hash "$data\$n") -eq $m.final.$n){Set-VerifiedFile "$copy\$n" "$data\$n" $m.final.$n $legacy.$n}
        }
        throw $failure
    }
    Write-Host "升级成功。保留初次安装的卸载记录，本次备份在 $copy" -ForegroundColor Green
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
        $plugin='Managed\BBQoL.dll'
        if(!$Uninstall){
            # Plugin-only updates share the core. Only accept a known pair.
            $coreHash=Get-Hash "$data\$main"
            $pluginHash=Get-Hash "$data\$plugin"
            $legacy=$m.previous|Where-Object {$_.($main) -eq $coreHash -and $_.($plugin) -eq $pluginHash}
            foreach($n in $names){
                $expected=if($legacy -and $legacy.$n){$legacy.$n}else{$m.final.$n}
                Confirm-Hash "$data\$n" $expected
            }
            if($legacy){Update-Edition;return}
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
    Write-Host '标题画面 → 游戏选项，右上角可切换头像，底部可开启铁血模式。'
}
try{
    Confirm-Closed
    Confirm-Hash "$PSScriptRoot\Manifest.json" '82A7D311200B49A2CD31AFD24B0D04104E5001DBDE74001D3961643FE753509E'
    $m=Get-Content -LiteralPath "$PSScriptRoot\Manifest.json" -Raw -Encoding UTF8|ConvertFrom-Json
    if(!$Game){$Game=Find-GameFolder}
    $Game=(Get-Item -LiteralPath $Game).FullName
    Confirm-Hash "$Game\BB.exe" $m.game
    $data="$Game\BB_Data"
    $back="$data\BBQoL_backup"
    # Record format shared with 1.0.x.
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
        if(!$Uninstall){Confirm-Directory "$data\CustomPortraits"}
        Install-Edition
        if(!$Uninstall){
            try{
                New-Folder "$data\CustomPortraits"
                Write-Host "自定义头像可放在 $data\CustomPortraits，例如 Byrne.png。重启游戏后生效。"
            }catch{Write-Warning "请自行在 BB_Data 下创建 CustomPortraits 文件夹。$($_.Exception.Message)"}
        }
    }finally{
        if((Get-Item -LiteralPath $stage).Parent.FullName -eq $data -and (Split-Path $stage -Leaf) -match '^BBQoL-setup-[a-f0-9]{32}$'){
            Confirm-Directory $stage
            Remove-Item -LiteralPath $stage -Recurse -Force
        }
    }
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}
