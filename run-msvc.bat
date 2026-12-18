@echo off
setlocal
pushd "%~dp0"

set "COMPAT_LIB_DIR=%~dp0out\msvc-libs"
if not defined OPENSSL_LIB set "OPENSSL_LIB=C:\Program Files\OpenSSL-Win64\lib\VC\x64\MD\libcrypto.lib"

if not exist "%OPENSSL_LIB%" (
    echo OpenSSL import library not found: "%OPENSSL_LIB%"
    echo Set OPENSSL_LIB to the installed libcrypto.lib path and retry.
    set "EXIT_CODE=1"
    goto :finish
)

if not exist "%COMPAT_LIB_DIR%" mkdir "%COMPAT_LIB_DIR%"
copy /Y "%OPENSSL_LIB%" "%COMPAT_LIB_DIR%\crypto.lib" >nul
if %errorlevel% == 1 (
    echo Could not prepare the MSVC compatibility library.
    set "EXIT_CODE=1"
    goto :finish
)

rem MSVC build of db.pg needs libpq.lib (PostgreSQL 18 or later, x64 import library).
if not exist "%COMPAT_LIB_DIR%\libpq.lib" (
    for %%F in ("%ProgramFiles%\PostgreSQL\*\lib\libpq.lib") do (
        copy /Y "%%F" "%COMPAT_LIB_DIR%\libpq.lib" >nul && goto :libpq_ok
    )
    echo libpq.lib not found in "%ProgramFiles%\PostgreSQL\*\lib\libpq.lib".
    echo Install PostgreSQL ^(x64 dev libs^) or copy libpq.lib to "%COMPAT_LIB_DIR%".
    set "EXIT_CODE=1"
    goto :finish
)
:libpq_ok

v -cc msvc -g -cflags "/FS" -ldflags "-Wl,/LIBPATH:%COMPAT_LIB_DIR%" -o "%~dp0out\tabua-mare-api.exe" -d using_sqlite -d dev_static_gzip watch --clear --only-watch="*.v,*.html,*.css,*.js" --before "./kill-tabua-mare.bat" run . 3330
set "EXIT_CODE=%errorlevel%"

:finish
popd
exit /b %EXIT_CODE%
