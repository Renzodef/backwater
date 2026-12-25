@echo off
rem Builds the library for the media keys. Needs the C++ tools of Visual Studio, and JAVA_HOME.
rem Usage: build.cmd <folder for the result>
setlocal
set "finder=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%finder%" (echo Visual Studio is missing & exit /b 1)
for /f "usebackq delims=" %%i in (`"%finder%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "studio=%%i"
if not defined studio (echo The C++ tools of Visual Studio are missing & exit /b 1)
call "%studio%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
if not exist "%~1" mkdir "%~1"
rem /MT puts the runtime of C++ inside, so that nothing else has to be installed.
cl /nologo /std:c++17 /permissive- /EHsc /O2 /MT /W4 /LD /I"%JAVA_HOME%\include" /I"%JAVA_HOME%\include\win32" "%~dp0MediaControls.cpp" /Fo"%TEMP%\MediaControls.obj" /Fe"%~1\backwater-media.dll" /link /IMPLIB:"%TEMP%\backwater-media.lib" WindowsApp.lib
exit /b %errorlevel%
