cmake_minimum_required(VERSION 3.21)
project(mrx_qtquick_probe VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Qml Quick Network DBus)
qt_standard_project_setup(REQUIRES 6.8)

find_package(PkgConfig REQUIRED)
find_library(PAM_LIBRARY pam REQUIRED)
option(MRX_LOCK_TESTING "Build the locker with a fixed test password (never for release)" OFF)
pkg_check_modules(XCB REQUIRED IMPORTED_TARGET xcb)
pkg_check_modules(XCB_XFIXES REQUIRED IMPORTED_TARGET xcb-xfixes)
pkg_check_modules(XRENDER REQUIRED IMPORTED_TARGET xrender)
pkg_check_modules(X11 REQUIRED IMPORTED_TARGET x11)

qt_add_executable(mrx-qtquick-probe
    main.cpp
    ipc_client.cpp
    ipc_client.h
    clipboard_history.h
    clipboard_store.h
    quit_on_signal.h
    ai_client.h
    mpris_client.h
    audio_levels.h
    app_icons.h
    notification_images.h
    notification_image_provider.h
    window_icons.h
    essential_store.h
    process_list.h
    system_tools.h
    bt_battery.h
    lock_main.cpp
    lock_main.h
    pam_auth.h
)


set_source_files_properties(qml/panel.qml PROPERTIES
    QT_RESOURCE_ALIAS panel.qml
)
set_source_files_properties(qml/toasts.qml PROPERTIES
    QT_RESOURCE_ALIAS toasts.qml
)
set_source_files_properties(qml/dock.qml PROPERTIES
    QT_RESOURCE_ALIAS dock.qml
)
set_source_files_properties(qml/wallpaper.qml PROPERTIES
    QT_RESOURCE_ALIAS wallpaper.qml
)
set_source_files_properties(qml/desktop_widgets.qml PROPERTIES
    QT_RESOURCE_ALIAS desktop_widgets.qml
)
set_source_files_properties(qml/popup.qml PROPERTIES
    QT_RESOURCE_ALIAS popup.qml
)

set_source_files_properties(qml/design/DsTheme.qml PROPERTIES
    QT_QML_SINGLETON_TYPE TRUE
)
set_source_files_properties(qml/design/DsTheme.qml PROPERTIES
    QT_RESOURCE_ALIAS DsTheme.qml
)
set_source_files_properties(qml/design/DsDotText.qml PROPERTIES
    QT_RESOURCE_ALIAS DsDotText.qml
)
set_source_files_properties(qml/design/DsChip.qml PROPERTIES
    QT_RESOURCE_ALIAS DsChip.qml
)
set_source_files_properties(qml/design/DsTile.qml PROPERTIES
    QT_RESOURCE_ALIAS DsTile.qml
)
set_source_files_properties(qml/design/DsToggle.qml PROPERTIES
    QT_RESOURCE_ALIAS DsToggle.qml
)
set_source_files_properties(qml/design/DsDotSlider.qml PROPERTIES
    QT_RESOURCE_ALIAS DsDotSlider.qml
)
set_source_files_properties(qml/design/DsSettingsRow.qml PROPERTIES
    QT_RESOURCE_ALIAS DsSettingsRow.qml
)
set_source_files_properties(qml/design/DsNotifications.qml PROPERTIES
    QT_RESOURCE_ALIAS DsNotifications.qml
)
set_source_files_properties(qml/design/DsGlyph.qml PROPERTIES
    QT_RESOURCE_ALIAS DsGlyph.qml
)
set_source_files_properties(qml/design/DsEssentialApp.qml PROPERTIES
    QT_RESOURCE_ALIAS DsEssentialApp.qml
)
set_source_files_properties(qml/design/DsEssentialPanel.qml PROPERTIES
    QT_RESOURCE_ALIAS DsEssentialPanel.qml
)
set_source_files_properties(qml/design/DsRoundArt.qml PROPERTIES
    QT_RESOURCE_ALIAS DsRoundArt.qml
)
set_source_files_properties(qml/design/DsMediaRow.qml PROPERTIES
    QT_RESOURCE_ALIAS DsMediaRow.qml
)
set_source_files_properties(qml/design/DsMediaModule.qml PROPERTIES
    QT_RESOURCE_ALIAS DsMediaModule.qml
)
set_source_files_properties(qml/design/DsSeekBand.qml PROPERTIES
    QT_RESOURCE_ALIAS DsSeekBand.qml
)
set_source_files_properties(qml/design/DsRail.qml PROPERTIES
    QT_RESOURCE_ALIAS DsRail.qml
)
set_source_files_properties(qml/design/DsGlyphPanel.qml PROPERTIES
    QT_RESOURCE_ALIAS DsGlyphPanel.qml
)
set_source_files_properties(qml/design/DsProcesses.qml PROPERTIES
    QT_RESOURCE_ALIAS DsProcesses.qml
)
set_source_files_properties(qml/design/DsDisplays.qml PROPERTIES
    QT_RESOURCE_ALIAS DsDisplays.qml
)
set_source_files_properties(qml/design/DsGame.qml PROPERTIES
    QT_RESOURCE_ALIAS DsGame.qml
)
set_source_files_properties(qml/design/DsIcon.qml PROPERTIES
    QT_RESOURCE_ALIAS DsIcon.qml
)
set_source_files_properties(qml/design/DsControl.qml PROPERTIES
    QT_RESOURCE_ALIAS DsControl.qml
)
set_source_files_properties(qml/design/DsRadar.qml PROPERTIES
    QT_RESOURCE_ALIAS DsRadar.qml
)
set_source_files_properties(qml/design/DsSession.qml PROPERTIES
    QT_RESOURCE_ALIAS DsSession.qml
)
set_source_files_properties(qml/design/DsSettingsApp.qml PROPERTIES
    QT_RESOURCE_ALIAS DsSettingsApp.qml
)
set_source_files_properties(qml/design/DsWallpaper.qml PROPERTIES
    QT_RESOURCE_ALIAS DsWallpaper.qml
)
set_source_files_properties(qml/design/DsClipboard.qml PROPERTIES
    QT_RESOURCE_ALIAS DsClipboard.qml
)
set_source_files_properties(qml/design/DsAppIcon.qml PROPERTIES
    QT_RESOURCE_ALIAS DsAppIcon.qml
)
set_source_files_properties(qml/design/DsDesktopWidgets.qml PROPERTIES
    QT_RESOURCE_ALIAS DsDesktopWidgets.qml
)
set_source_files_properties(qml/edge.qml PROPERTIES
    QT_RESOURCE_ALIAS edge.qml
)
set_source_files_properties(qml/lock.qml PROPERTIES
    QT_RESOURCE_ALIAS lock.qml
)
set_source_files_properties(qml/farewell.qml PROPERTIES
    QT_RESOURCE_ALIAS farewell.qml
)
set_source_files_properties(qml/splash.qml PROPERTIES
    QT_RESOURCE_ALIAS splash.qml
)
set_source_files_properties(qml/design/DsGallery.qml PROPERTIES
    QT_RESOURCE_ALIAS DsGallery.qml
)

qt_add_qml_module(mrx-qtquick-probe
    URI MRX.Probe
    VERSION 1.0
    QML_FILES
        qml/panel.qml
        qml/popup.qml
        qml/wallpaper.qml
        qml/desktop_widgets.qml
        qml/dock.qml
        qml/toasts.qml
        qml/design/DsTheme.qml
        qml/design/DsDotText.qml
        qml/design/DsChip.qml
        qml/design/DsTile.qml
        qml/design/DsToggle.qml
        qml/design/DsDotSlider.qml
        qml/design/DsSettingsRow.qml
        qml/design/DsGallery.qml
        qml/design/DsNotifications.qml
        qml/design/DsGlyph.qml
        qml/design/DsEssentialApp.qml
        qml/design/DsEssentialPanel.qml
        qml/design/DsRail.qml
        qml/design/DsMediaRow.qml
        qml/design/DsRoundArt.qml
        qml/design/DsMediaModule.qml
        qml/design/DsSeekBand.qml
        qml/design/DsGlyphPanel.qml
        qml/design/DsProcesses.qml
        qml/design/DsDisplays.qml
        qml/design/DsGame.qml
        qml/design/DsIcon.qml
        qml/design/DsControl.qml
        qml/design/DsRadar.qml
        qml/design/DsSession.qml
        qml/design/DsSettingsApp.qml
        qml/design/DsStatCard.qml
        qml/design/DsClipboard.qml
        qml/design/DsWallpaper.qml
        qml/design/DsAppIcon.qml
        qml/splash.qml
        qml/farewell.qml
        qml/lock.qml
        qml/edge.qml
        qml/design/DsDesktopWidgets.qml
)

target_link_libraries(mrx-qtquick-probe PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::Network
    Qt6::DBus
    PkgConfig::XCB
    PkgConfig::XCB_XFIXES
    PkgConfig::XRENDER
    PkgConfig::X11
    ${PAM_LIBRARY}
)
if(MRX_LOCK_TESTING)
    target_compile_definitions(mrx-qtquick-probe PRIVATE MRX_LOCK_TESTING)
endif()

target_compile_options(mrx-qtquick-probe PRIVATE
    -Wall -Wextra -Wpedantic
)

set(MRX_ASSETS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../assets" CACHE PATH "MRX asset directory")
foreach(wallpaper manga-dark manga-light)
    set_source_files_properties("${MRX_ASSETS_DIR}/wallpapers/${wallpaper}.png" PROPERTIES
        QT_RESOURCE_ALIAS ${wallpaper}.png)
    qt_add_resources(mrx-qtquick-probe "wallpaper-${wallpaper}"
        PREFIX /mrx/wallpapers
        FILES "${MRX_ASSETS_DIR}/wallpapers/${wallpaper}.png")
endforeach()

# Unit test for the window-class to icon resolver (Qt Core only).
enable_testing()
qt_add_executable(mrx-window-icons-test window_icons_test.cpp window_icons.h)
target_link_libraries(mrx-window-icons-test PRIVATE Qt6::Core)
add_test(NAME window-icons COMMAND mrx-window-icons-test)
qt_add_executable(mrx-audio-levels-test audio_levels_test.cpp audio_levels.h)
target_link_libraries(mrx-audio-levels-test PRIVATE Qt6::Core)
add_test(NAME audio-levels COMMAND mrx-audio-levels-test)
qt_add_executable(mrx-essential-store-test essential_store_test.cpp essential_store.h)
target_link_libraries(mrx-essential-store-test PRIVATE Qt6::Core)
add_test(NAME essential-store COMMAND mrx-essential-store-test)
qt_add_executable(mrx-notification-images-test notification_images_test.cpp notification_images.h)
target_link_libraries(mrx-notification-images-test PRIVATE Qt6::Core Qt6::Gui)
add_test(NAME notification-images COMMAND mrx-notification-images-test)
qt_add_executable(mrx-process-list-test process_list_test.cpp process_list.h)
target_link_libraries(mrx-process-list-test PRIVATE Qt6::Core)
add_test(NAME process-list COMMAND mrx-process-list-test)
qt_add_executable(mrx-bt-battery-test bt_battery_test.cpp bt_battery.h)
target_link_libraries(mrx-bt-battery-test PRIVATE Qt6::Core)
add_test(NAME bt-battery COMMAND mrx-bt-battery-test)
qt_add_executable(mrx-clipboard-store-test clipboard_store_test.cpp clipboard_store.h)
target_link_libraries(mrx-clipboard-store-test PRIVATE Qt6::Core)
add_test(NAME clipboard-store COMMAND mrx-clipboard-store-test)
