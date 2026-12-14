; electron-builder writes the .cbz and .cbr file types, but not the entries Windows' Default apps page lists apps from
; (BUG-090). These add the reader to that list, and take it off again. The type names are the ones package.json's
; fileAssociations register.
!macro customInstall
  WriteRegStr HKCU "Software\digib00age Reader\Capabilities" "ApplicationName" "digib00age Reader"
  WriteRegStr HKCU "Software\digib00age Reader\Capabilities" "ApplicationDescription" "Reads the comics in your digib00age library and on this computer."
  WriteRegStr HKCU "Software\digib00age Reader\Capabilities" "ApplicationIcon" "$INSTDIR\${APP_EXECUTABLE_FILENAME},0"
  WriteRegStr HKCU "Software\digib00age Reader\Capabilities\FileAssociations" ".cbz" "Comic book archive (CBZ)"
  WriteRegStr HKCU "Software\digib00age Reader\Capabilities\FileAssociations" ".cbr" "Comic book archive (CBR)"
  WriteRegStr HKCU "Software\RegisteredApplications" "digib00age Reader" "Software\digib00age Reader\Capabilities"
  ; tells Windows the list of apps has changed
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, i 0, i 0)'
!macroend

!macro customUnInstall
  DeleteRegValue HKCU "Software\RegisteredApplications" "digib00age Reader"
  DeleteRegKey HKCU "Software\digib00age Reader\Capabilities"
  DeleteRegKey /ifempty HKCU "Software\digib00age Reader"
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, i 0, i 0)'
!macroend
