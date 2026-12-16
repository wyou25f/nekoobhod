' NekoBhod: hidden autostart at Windows logon.
' Task Scheduler runs this file via wscript, so no console window appears.
Option Explicit
Dim fso, sh, root, cmd, tg
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
root = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))
cmd = """" & root & "\nekobhod.bat"" --start"
sh.Run cmd, 0, False
tg = root & "\tools\tgws\TgWsProxy_windows.exe"
If Not fso.FileExists(tg) Then
  tg = root & "\tools\tgws\TgWsProxy_windows_7_64bit.exe"
End If
If fso.FileExists(tg) Then
  sh.Run """" & tg & """ --portable", 0, False
End If
' Tray agent: status icon, no console. Engine is started above, so -NoStart.
If fso.FileExists(root & "\tools\tray.vbs") Then
  sh.Run "wscript.exe //nologo """ & root & "\tools\tray.vbs"" -NoStart", 0, False
End If