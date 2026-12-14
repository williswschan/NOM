Option Explicit

Dim Shell, FileSystem, ScriptDirectory, PowerShellCommand

Set FileSystem = CreateObject("Scripting.FileSystemObject")
Set Shell = CreateObject("WScript.Shell")

ScriptDirectory = FileSystem.GetParentFolderName(WScript.ScriptFullName)
PowerShellCommand = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ScriptDirectory & "\Watch-UsbDevice.ps1"""

' Window style 0 hides the console. False means do not wait for the script to exit.
Shell.Run PowerShellCommand, 0, False
