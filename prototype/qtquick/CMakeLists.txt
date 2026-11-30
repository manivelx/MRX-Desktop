cmake_minimum_required(VERSION 3.21)
project(mrx_qtquick_probe VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Qml Quick OpenGL)
find_package(PkgConfig REQUIRED)
pkg_check_modules(XCB REQUIRED IMPORTED_TARGET xcb)

qt_add_executable(mrx-qtquick-probe
    main.cpp
)

qt_add_resources(mrx-qtquick-probe "probe_qml"
    PREFIX "/mrx"
    FILES
        qml/panel.qml
        qml/popup.qml
)

target_link_libraries(mrx-qtquick-probe PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::OpenGL
    PkgConfig::XCB
)

target_compile_options(mrx-qtquick-probe PRIVATE
    -Wall -Wextra -Wpedantic
)
