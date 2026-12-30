cmake_minimum_required(VERSION 3.22)
project(umbriel-qt-platformtheme LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui GuiPrivate Widgets)
find_package(KF6ColorScheme REQUIRED)
find_package(KF6Config REQUIRED)
find_package(KF6IconThemes REQUIRED)

add_library(umbrielplatformtheme MODULE
    umbriel-platformtheme.cpp
)

target_link_libraries(umbrielplatformtheme PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::GuiPrivate
    Qt6::Widgets
    KF6::ColorScheme
    KF6::ConfigCore
    KF6::IconThemes
)

install(TARGETS umbrielplatformtheme
    LIBRARY DESTINATION lib/qt-6/plugins/platformthemes
)