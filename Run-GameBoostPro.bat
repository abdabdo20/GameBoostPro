@echo off
title GameBoost Pro — Developer: abdol
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -STA -File \"%~dp0GameBoostPro.ps1\"'"
