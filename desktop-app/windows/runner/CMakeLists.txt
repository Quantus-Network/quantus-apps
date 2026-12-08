cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "app_launcher.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "open_url_helper.cpp"
  "process_protection.cpp"
  "sensitive_clipboard.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "window_focus.cpp"
  "windows_hello.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Windows Hello's key store calls Windows through C++/WinRT, from the Windows
# SDK, whose coroutines need C++20 (standard <coroutine>; MSVC 14.5x refuses
# the old /await). It is built apart, so the rest of the runner keeps the
# standard settings.
add_library(windows_key_credential_store STATIC "windows_key_credential_store.cpp")
apply_standard_settings(windows_key_credential_store)
target_compile_features(windows_key_credential_store PRIVATE cxx_std_20)
target_compile_definitions(windows_key_credential_store PRIVATE "NOMINMAX")
target_link_libraries(windows_key_credential_store PRIVATE windowsapp)
target_link_libraries(${BINARY_NAME} PRIVATE windows_key_credential_store)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
