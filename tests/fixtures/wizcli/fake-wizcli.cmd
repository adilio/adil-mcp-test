@echo off
rem SYNTHETIC fake wizcli for tests\wizcli-scan.ps1: the Windows twin of
rem fake-wizcli.sh, with the same variables and behaviour; keep the two in
rem step. Not real wizcli behaviour: the help text is a guess (README.md).
rem
rem The test copies this file, with CRLF line endings, to a temp folder as
rem wizcli.cmd and puts that folder on PATH. A batch file runs like a native
rem exe for PowerShell: arguments go through the command line and the exit
rem code comes back in $LASTEXITCODE. It reads only FAKE_WIZCLI_FORM,
rem FAKE_WIZCLI_LOG, FAKE_WIZCLI_SCAN_EXIT and FAKE_WIZCLI_NO_JSON, never
rem credentials.
rem
rem cmd splits arguments at commas too, so "-o FILE,json" may arrive as
rem "-o", "FILE", "json". Either way FILE is the part before ",json".
rem No parenthesized blocks hold arguments, so a ")" in a path is harmless.
setlocal EnableExtensions DisableDelayedExpansion

if not defined FAKE_WIZCLI_LOG goto :nolog
>>"%FAKE_WIZCLI_LOG%" echo(%*
:nolog
if not defined FAKE_WIZCLI_FORM goto :noform

set "ISHELP="
set "KEY="
call :findhelp %*
if defined ISHELP goto :help
goto :scan

:help
if not defined KEY set "KEY=root"
if not exist "%FAKE_WIZCLI_FORM%\%KEY%.txt" goto :helpunknown
type "%FAKE_WIZCLI_FORM%\%KEY%.txt"
exit /b 0
:helpunknown
if not exist "%FAKE_WIZCLI_FORM%\unknown-exits-zero" goto :helperror
type "%FAKE_WIZCLI_FORM%\root.txt"
exit /b 0
:helperror
>&2 echo Error: unknown command "%KEY%" for "wizcli"
exit /b 1

:scan
set "TYPE=%~1"
if "%~1"=="scan" set "TYPE=%~2"
set "OUTFILE="
set "OUTO="
set "TOSTDOUT="
call :findout %*
if defined OUTO set "OUTFILE=%OUTO:,json=%"
>&2 echo SYNTHETIC fake wizcli: scanning [%TYPE%]
if /i "%TYPE%"=="%FAKE_WIZCLI_NO_JSON%" goto :scanexit
if defined OUTFILE goto :tofile
if defined TOSTDOUT echo {"synthetic": true, "type": "%TYPE%", "findings": []}
goto :scanexit
:tofile
>"%OUTFILE%" echo {"synthetic": true, "type": "%TYPE%", "findings": []}
:scanexit
set "RC=0"
if defined FAKE_WIZCLI_SCAN_EXIT set "RC=%FAKE_WIZCLI_SCAN_EXIT%"
exit /b %RC%

:noform
>&2 echo fake wizcli: FAKE_WIZCLI_FORM not set
exit /b 9

rem ---- subroutines; their "exit /b" returns to the caller, not the shell
:findhelp
if "%~1"=="" exit /b 0
if "%~1"=="--help" goto :fh_found
if defined KEY goto :fh_append
set "KEY=%~1"
goto :fh_next
:fh_append
set "KEY=%KEY%-%~1"
:fh_next
shift
goto :findhelp
:fh_found
set "ISHELP=1"
exit /b 0

:findout
if "%~1"=="" exit /b 0
if "%~1"=="--json-output-file" goto :fo_json
if "%~1"=="-o" goto :fo_o
if not "%~1"=="--format" goto :fo_next
if "%~2"=="json" set "TOSTDOUT=1"
goto :fo_next
:fo_json
set "OUTFILE=%~2"
shift
goto :fo_next
:fo_o
set "OUTO=%~2"
shift
:fo_next
shift
goto :findout
