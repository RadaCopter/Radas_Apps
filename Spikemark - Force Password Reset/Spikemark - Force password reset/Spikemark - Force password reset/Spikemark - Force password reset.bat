@echo off
rem Opens the Spikemark force-password-reset window (the .ps1 next to this file).
rem Right-click > Run as administrator if Spikemark runs under another Windows user (e.g. SpikemarkAuto).
start "" /min powershell.exe -NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File "%~dp0Spikemark - Force password reset.ps1" %*
