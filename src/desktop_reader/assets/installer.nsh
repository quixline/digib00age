; Extra steps for the Windows installer (electron-builder picks this file up from the build resources folder).

; electron-builder registers the digib00age:// link on Windows only when the running app asks for it
; (app.setAsDefaultProtocolClient), and its uninstaller doesn't undo that. Without this, links keep pointing
; at a program that is no longer there. The key is removed only if it still points at the copy being
; uninstalled, so a developer's or another copy's registration is left alone.
!macro customUnInstall
  Push $0
  ReadRegStr $0 HKCU "Software\Classes\digib00age\shell\open\command" ""
  StrCmp $0 '"$INSTDIR\${APP_EXECUTABLE_FILENAME}" "%1"' 0 +2
  DeleteRegKey HKCU "Software\Classes\digib00age"
  Pop $0
!macroend
