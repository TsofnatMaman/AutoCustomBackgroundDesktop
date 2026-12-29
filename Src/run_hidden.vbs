' Runs a PowerShell script from this folder without a console window and returns its exit code:
' the one named in the argument (uninstall.ps1, for Settings > Installed apps), else daily_run.ps1.
script = "daily_run.ps1"
If WScript.Arguments.Count > 0 Then script = WScript.Arguments(0)
Set fso = CreateObject("Scripting.FileSystemObject")
script = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), script)
WScript.Quit CreateObject("WScript.Shell").Run("powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & script & """", 0, True)
