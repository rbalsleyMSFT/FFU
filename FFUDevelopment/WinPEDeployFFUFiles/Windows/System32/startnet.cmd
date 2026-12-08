@echo off
setlocal

rem Press Enter at the source prompt to use Usb. Leave NetworkShare blank to prompt for it.
set "DeploymentSource=Usb"
set "NetworkShare="
set "NetworkDrive=Z:"

wpeinit > NUL
powercfg /s 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c > NUL

set /p "DeploymentSource=Choose deployment source [Usb/Network] (default Usb): "

if /I "%DeploymentSource%"=="Usb" (
    powershell -Noprofile -ExecutionPolicy Bypass -File x:\ApplyFFU.ps1
) else if /I "%DeploymentSource%"=="Network" (
    call :ConnectNetworkShare

    powershell -Noprofile -ExecutionPolicy Bypass -File x:\ApplyFFU.ps1 -DeploymentSource Network -NetworkSharePath "%NetworkDrive%\."
) else (
    echo ERROR: DeploymentSource must be Usb or Network.
    exit /b 1
)

set "DeploymentExitCode=%ERRORLEVEL%"
if %DeploymentExitCode% NEQ 0 (
    echo An error has occured in imaging Windows. This computer will now reboot.
    pause
)
exit %DeploymentExitCode%

:ConnectNetworkShare
if not defined NetworkShare (
    set /p "NetworkShare=Enter network share path (\\server\share): "
)
if not defined NetworkShare (
    echo ERROR: A network share is required. Please try again.
    goto ConnectNetworkShare
)

net use "%NetworkDrive%" "%NetworkShare%"
if errorlevel 1 (
    echo ERROR: Unable to access the network share. Please try again.
    set "NetworkShare="
    goto ConnectNetworkShare
)
exit /b 0
