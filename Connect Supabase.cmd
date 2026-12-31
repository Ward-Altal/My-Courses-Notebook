@echo off
setlocal
title My Courses Notebook - Connect Supabase
cd /d "%~dp0"
echo Sign in with the Supabase account that owns My Courses Notebook.
echo Press Enter if prompted. Follow the browser instructions.
echo Enter any verification code only in this window. Do not send it in chat.
echo.
call npx.cmd --yes supabase@3.8.0 login
if errorlevel 1 (
  echo Sign-in did not complete. You can close this window and try again.
  pause
  exit /b 1
)
echo.
echo Checking access to the notebook project...
call npx.cmd --yes supabase@3.8.0 functions list --remote=ixndfbqanvopwlaeycpz >nul
if errorlevel 1 (
  echo Signed in, but this account could not list functions for the notebook project.
  echo Confirm the account has access to project ixndfbqanvopwlaeycpz.
  pause
  exit /b 1
)
echo Connected to the notebook project. You can close this window.
pause
