param(
    [string]$config = "Release",
    [string]$solution = (Join-Path $PSScriptRoot ".." -Resolve),
    [ValidateSet("x64", "arm64")]
    [string]$architecture = "x64"
)
$ErrorActionPreference = "Stop"
Write-Host "Config: $config"

function Build-Version {
    if ([string]::IsNullOrEmpty($env:flowVersion)) {
        $targetPath = Join-Path $solution "Output/Release/Flow.Launcher.dll" -Resolve
        $v = (Get-Command ${targetPath}).FileVersionInfo.FileVersion
    } else {
        $v = $env:flowVersion
    }

    Write-Host "Build Version: $v"
    return $v
}

function Build-Path {
    if (![string]::IsNullOrEmpty($env:APPVEYOR_BUILD_FOLDER)) {
        $p = $env:APPVEYOR_BUILD_FOLDER
    } elseif (![string]::IsNullOrEmpty($solution)) {
        $p = $solution
    } else {
        $p = Get-Location
    }

    Write-Host "Build Folder: $p"
    Set-Location $p

    return $p
}

function Copy-Resources ($path) {
    # making version static as multiple versions can exist in the nuget folder and in the case a breaking change is introduced.
    Copy-Item -Force $env:USERPROFILE\.nuget\packages\squirrel.windows\1.9.0\tools\Squirrel.exe $path\Output\Update.exe
}

function Delete-Unused ($path, $config) {
    $target = "$path\Output\$config"
    $included = Get-ChildItem $target -Filter "*.dll"
    foreach ($i in $included){
        $deleteList = Get-ChildItem $target\Plugins -Include $i -Recurse | Where { $_.VersionInfo.FileVersion -eq $i.VersionInfo.FileVersion -And $_.Name -eq "$i" }
        $deleteList | ForEach-Object{ Write-Host Deleting duplicated $_.Name with version $_.VersionInfo.FileVersion at location $_.Directory.FullName }
        $deleteList | Remove-Item
    }
    Remove-Item -Path $target -Include "*.xml" -Recurse
}

function Remove-CreateDumpExe ($path, $config) {
    $target = "$path\Output\$config"

    $depjson = Get-Content $target\Flow.Launcher.deps.json -raw
    $depjson -replace '(?s)(.createdump.exe": {.*?}.*?\n)\s*', "" | Out-File $target\Flow.Launcher.deps.json -Encoding UTF8
    Remove-Item -Path $target -Include "*createdump.exe" -Recurse
}


function Validate-Directory ($output) {
    New-Item $output -ItemType Directory -Force
}


function Pack-Squirrel-Installer ($path, $version, $output) {
    # msbuild based installer generation is not working in appveyor, not sure why
    Write-Host "Begin pack squirrel installer"

    $spec = "$path\Scripts\flowlauncher.nuspec"
    $input = "$path\Output\Release"
    $packageId = "FlowLauncher"
    $packageTitle = "Flow Launcher"
    $setupName = "Flow-Launcher-Setup.exe"
    $squirrel = "$env:USERPROFILE\.nuget\packages\squirrel.windows\1.9.0\tools\Squirrel.exe"
    if ($architecture -eq "arm64") {
        $packageId = "FlowLauncher-arm64"
        $packageTitle = "Flow Launcher ARM64"
        $setupName = "Flow-Launcher-Setup-arm64.exe"

        # Squirrel 1.9 embeds a Mono.Cecil version that cannot read ARM64 executables.
        $tools = "$path\Output\Tools"
        nuget install Squirrel.Windows -Version 2.0.1 -OutputDirectory $tools -IgnoreDependencies -NonInteractive | Write-Output
        if ($LASTEXITCODE -ne 0) { throw "ARM64 Squirrel tool restore failed ($LASTEXITCODE)" }
        $squirrel = "$tools\Squirrel.Windows.2.0.1\tools\Squirrel.exe"
    }

    Write-Host "Packing: $spec"
    Write-Host "Input path:  $input"

    # dotnet pack is not used because ran into issues, need to test installation and starting up if to use it.
    nuget pack $spec -Version $version -BasePath $input -OutputDirectory $output -Properties "Configuration=Release;packageId=$packageId;packageTitle=$packageTitle"
    if ($LASTEXITCODE -ne 0) { throw "NuGet pack failed ($LASTEXITCODE)" }

    $nupkg = "$output\$packageId.$version.nupkg"
    Write-Host "nupkg path: $nupkg"
    $icon = "$path\Flow.Launcher\Resources\app.ico"
    Write-Host "icon: $icon"
    # why we need Write-Output: https://github.com/Squirrel/Squirrel.Windows/issues/489#issuecomment-156039327
    # directory of releaseDir in squirrel can't be same as directory ($nupkg) in releasify
    $temp = "$output\Temp"

    & $squirrel --releasify $nupkg --releaseDir $temp --setupIcon $icon --no-msi | Write-Output
    if ($LASTEXITCODE -ne 0) { throw "Squirrel releasify failed ($LASTEXITCODE)" }
    Move-Item $temp\* $output -Force
    Remove-Item $temp

    $file = "$output\$setupName"
    Write-Host "Filename: $file"

    Move-Item "$output\Setup.exe" $file -Force

    Write-Host "End pack squirrel installer"
}

function Publish-Self-Contained ($p) {

    $csproj  = Join-Path "$p" "Flow.Launcher/Flow.Launcher.csproj" -Resolve
    $profile = Join-Path "$p" "Flow.Launcher/Properties/PublishProfiles/Net9.0-SelfContained.pubxml" -Resolve

    # we call dotnet publish on the main project. 
    # The other projects should have been built in Release at this point.
    dotnet publish -c Release $csproj /p:PublishProfile=$profile --runtime "win-$architecture" /p:AppendRuntimeIdentifierToOutputPath=false
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed ($LASTEXITCODE)" }
}

function Publish-Portable ($outputLocation, $version) {

    & $outputLocation\Flow-Launcher-Setup.exe --silent | Out-Null
    mkdir "$env:LocalAppData\FlowLauncher\app-$version\UserData"
    Compress-Archive -Path $env:LocalAppData\FlowLauncher -DestinationPath $outputLocation\Flow-Launcher-Portable.zip
}

function Main {
    $p = Build-Path
    $v = Build-Version
    Copy-Resources $p

    if ($config -eq "Release"){

        Delete-Unused $p $config

        Publish-Self-Contained $p

        Remove-CreateDumpExe $p $config

        $o = "$p\Output\Packages"
        Validate-Directory $o
        Pack-Squirrel-Installer $p $v $o

        if ($architecture -eq "x64") {
            Publish-Portable $o $v
        }
    }
}

Main