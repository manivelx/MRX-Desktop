cmake_minimum_required(VERSION 3.21)
project(mrx-connect VERSION 0.6.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 6.4 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2 DBus Network)

qt_add_executable(mrx-connect
    src/main.cpp src/backend.cpp src/models.cpp src/dbus.cpp src/screen.cpp src/camera.cpp src/remote.cpp src/fileops.cpp src/transfers.cpp
    src/proc.h src/camera.h src/appobjects.h src/backend.h src/models.h src/dbus.h src/screen.h src/remote.h src/fileops.h src/transfers.h)
target_compile_definitions(mrx-connect PRIVATE MRX_CONNECT_VERSION="${PROJECT_VERSION}")

set(QML_FILES
    qml/Main.qml qml/TransferWindow.qml
    qml/DsTheme.qml qml/DsDotText.qml qml/DsToggle.qml qml/DsChip.qml qml/DsTile.qml
    qml/DsDotSlider.qml qml/DsIcon.qml qml/DsGlyph.qml
    qml/CFileManager.qml qml/CFilePicker.qml qml/CDotSlider.qml qml/CVisualizer.qml qml/CArt.qml qml/CTab.qml qml/CTile.qml qml/CCard.qml qml/CButton.qml qml/CField.qml qml/CSection.qml qml/CEmpty.qml qml/CFold.qml qml/CSegment.qml
    qml/OverviewPage.qml qml/SharePage.qml qml/NotificationsPage.qml qml/MediaPage.qml
    qml/ScreenPage.qml qml/CameraPage.qml qml/RemotePage.qml qml/CommandsPage.qml qml/FilesPage.qml qml/MessagesPage.qml qml/SettingsPage.qml)

# Flat resource layout, DsTheme is a singleton.
foreach(f ${QML_FILES})
    get_filename_component(n ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${n})
endforeach()
set_source_files_properties(qml/DsTheme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(mrx-connect
    URI MRXConnect
    VERSION 1.0
    RESOURCE_PREFIX /
    QML_FILES ${QML_FILES})

# noVNC web client served by the remote desktop (unmodified, see third_party/README.md)
file(GLOB_RECURSE NOVNC_FILES RELATIVE "${CMAKE_SOURCE_DIR}/third_party/novnc" "${CMAKE_SOURCE_DIR}/third_party/novnc/*")
set(NOVNC_ABS "")
foreach(f ${NOVNC_FILES})
    list(APPEND NOVNC_ABS "${CMAKE_SOURCE_DIR}/third_party/novnc/${f}")
endforeach()
qt_add_resources(mrx-connect novnc PREFIX "/novnc" BASE "${CMAKE_SOURCE_DIR}/third_party/novnc" FILES ${NOVNC_ABS})

# Demo album art and the window icon are compiled into the binary.
qt_add_resources(mrx-connect demo_art PREFIX "/MRXConnect" BASE "${CMAKE_SOURCE_DIR}/assets" FILES assets/demo-art.png)
set(ICON_SIZES 16 32 48 64 128 256 512)
set(ICON_FILES "")
foreach(s ${ICON_SIZES})
    set(f "${CMAKE_SOURCE_DIR}/assets/icons/hicolor/${s}x${s}/apps/mrx-connect.png")
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS "${s}.png")
    list(APPEND ICON_FILES ${f})
endforeach()
qt_add_resources(mrx-connect window_icons PREFIX "/icons" FILES ${ICON_FILES})

target_link_libraries(mrx-connect PRIVATE
    Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::DBus Qt6::Network)

# Optional: libxcb lets the mirror window be given a fixed, phone-shaped size on X11.
find_package(PkgConfig QUIET)
if(PkgConfig_FOUND)
    pkg_check_modules(XCB QUIET IMPORTED_TARGET xcb)
endif()
if(XCB_FOUND)
    target_compile_definitions(mrx-connect PRIVATE MRX_HAVE_XCB=1)
    target_link_libraries(mrx-connect PRIVATE PkgConfig::XCB)
endif()

include(GNUInstallDirs)
install(TARGETS mrx-connect RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES packaging/mrx-connect.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES packaging/mrx-connect.service DESTINATION ${CMAKE_INSTALL_LIBDIR}/systemd/user)
install(DIRECTORY assets/icons/hicolor DESTINATION ${CMAKE_INSTALL_DATADIR}/icons)
install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/mrx-connect)
install(FILES third_party/novnc/LICENSE.txt DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/mrx-connect RENAME LICENSE-noVNC.txt)
