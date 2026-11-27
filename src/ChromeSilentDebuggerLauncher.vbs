' Windowless Task Scheduler launcher. Windows Script Host has a GUI subsystem;
' SW_HIDE=0 prevents PowerShell console windows from flashing on the desktop.
Option Explicit

Dim mode, shell, fso, ps, entry, command, result
If WScript.Arguments.Count <> 1 Then WScript.Quit 2
mode = LCase(WScript.Arguments(0))
If mode <> "repair" And mode <> "watch" Then WScript.Quit 2

Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
ps = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
entry = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "ChromeSilentDebugger.ps1")
command = Chr(34) & ps & Chr(34) & " -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File " & Chr(34) & entry & Chr(34) & " " & mode
result = shell.Run(command, 0, True)
WScript.Quit result