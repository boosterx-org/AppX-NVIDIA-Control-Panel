@echo off
setlocal DisableDelayedExpansion
echo Remove NVIDIA Control Panel for the current Windows user?
echo The NVIDIA driver, services and driver profiles will not be modified.
choice /C YN /N /M "Continue? [Y/N] "
if errorlevel 2 exit /b 0
if errorlevel 1 goto uninstall
exit /b 1
:uninstall
set "SystemDir=%SystemRoot%\System32"
if defined PROCESSOR_ARCHITEW6432 set "SystemDir=%SystemRoot%\Sysnative"
set "PowerShell=%SystemDir%\WindowsPowerShell\v1.0\powershell.exe"
"%PowerShell%" -NoLogo -NoProfile -Command "$ErrorActionPreference='Stop'; $packages=@(Get-AppxPackage -Name 'NVIDIACorp.NVIDIAControlPanel' | Where-Object { $_.Name -ceq 'NVIDIACorp.NVIDIAControlPanel' -and $_.Publisher -ceq 'CN=D6816951-877F-493B-B4EE-41AB9419C326' -and $_.PackageFamilyName -ceq 'NVIDIACorp.NVIDIAControlPanel_56jybvy8sckqj' }); if ($packages.Count -eq 0) { Write-Host 'NVIDIA Control Panel is not installed for this user.' } else { foreach ($package in $packages) { Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop }; $remaining=@(Get-AppxPackage -Name 'NVIDIACorp.NVIDIAControlPanel' | Where-Object { $_.PackageFamilyName -ceq 'NVIDIACorp.NVIDIAControlPanel_56jybvy8sckqj' }); if ($remaining.Count) { throw 'Windows still reports a registered NVIDIA Control Panel package.' }; Write-Host 'NVIDIA Control Panel removed for this user.' }"
set "ExitCode=%errorlevel%"
if not "%ExitCode%"=="0" echo Removal failed. Review the error above. No service settings were changed.
pause
exit /b %ExitCode%
