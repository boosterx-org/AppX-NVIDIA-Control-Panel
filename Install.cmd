@echo off
setlocal DisableDelayedExpansion
set "NVCPL_ROOT=%~dp0"
set "NVCPL_PAUSE=1"
:arguments
if "%~1"=="" goto run
if /I "%~1"=="-NoPause" (set "NVCPL_PAUSE=0") else (
    echo Usage: Install.cmd [-NoPause]
    exit /b 2
)
shift
goto arguments
:run
set "SystemDir=%SystemRoot%\System32"
if defined PROCESSOR_ARCHITEW6432 set "SystemDir=%SystemRoot%\Sysnative"
set "PowerShell=%SystemDir%\WindowsPowerShell\v1.0\powershell.exe"
"%PowerShell%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; . (Join-Path $env:NVCPL_ROOT 'Scripts\AppxPackage.ps1'); Install-NvcpControlPanel -ResultPath $env:NVCPL_RESULT_PATH"
set "ExitCode=%errorlevel%"
if not "%ExitCode%"=="0" echo Installation did not complete. Review the error and log path above.
if "%NVCPL_PAUSE%"=="1" pause
exit /b %ExitCode%
