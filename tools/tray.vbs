' NekoBhod: starts the tray agent without a console window.
' Usage: wscript //nologo tools\tray.vbs [-NoStart]
Option Explicit
Dim fso, sh, root, exe, script, extra
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
root = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))
exe = root & "\tools\tray.exe"
script = root & "\tools\tray.ps1"
extra = ""
If WScript.Arguments.Count > 0 Then
  extra = " " & WScript.Arguments(0)
End If
If fso.FileExists(exe) Then
  sh.Run """" & exe & """" & extra, 0, False
ElseIf fso.FileExists(script) Then
  sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & script & """" & extra, 0, False
Else
  WScript.Quit 1
End If
