@echo off
REM NetSpider One-Click Start Script for Windows
REM This script starts all required components: Database, Server, and Client

setlocal enabledelayedexpansion

REM Get the directory where this script is located
set "SCRIPT_DIR=%~dp0"
cd /d "%SCRIPT_DIR%"

echo ========================================
echo   NetSpider Startup Script
echo ========================================
echo.

REM Check if Docker is running
echo [1/4] Checking Docker...
docker info >nul 2>&1
if errorlevel 1 (
    echo ERROR: Docker is not running or not installed.
    echo Please start Docker Desktop and try again.
    pause
    exit /b 1
)
echo Docker is running.
echo.

REM Start PostgreSQL database
echo [2/4] Starting PostgreSQL database...
cd docker

REM Check if container is already running
docker ps | findstr /C:"netspider_postgres_db" >nul
if errorlevel 1 (
    REM Find an available port for PostgreSQL
    echo Finding available port for PostgreSQL...
    set POSTGRES_PORT=5432
    set PORT_FOUND=0
    set MAX_ATTEMPTS=100
    
    for /L %%i in (5432,1,5531) do (
        if !PORT_FOUND! equ 0 (
            netstat -an | findstr /C:":%%i " >nul 2>&1
            if errorlevel 1 (
                set POSTGRES_PORT=%%i
                set PORT_FOUND=1
            )
        )
    )
    
    if !PORT_FOUND! equ 0 (
        echo ERROR: Could not find an available port for PostgreSQL.
        pause
        exit /b 1
    )
    
    echo Using PostgreSQL port: !POSTGRES_PORT!
    
    REM Save port to config file for server to read
    echo {^"postgres_port^": !POSTGRES_PORT!} > "%SCRIPT_DIR%\port_config.json"
    
    REM Set environment variable for docker-compose
    set POSTGRES_PORT=!POSTGRES_PORT!
    
    docker-compose up -d
    if errorlevel 1 (
        echo ERROR: Failed to start database.
        pause
        exit /b 1
    )
    echo Database started successfully on port !POSTGRES_PORT!
    echo Waiting for database to be ready...
    timeout /t 5 /nobreak >nul
) else (
    echo Database container is already running.
    REM Try to get the port from the running container
    for /f "tokens=2 delims=:" %%a in ('docker port netspider_postgres_db 2^>nul ^| findstr "5432"') do (
        set POSTGRES_PORT=%%a
        goto :port_found
    )
    set POSTGRES_PORT=5432
    :port_found
    echo Using PostgreSQL port: !POSTGRES_PORT!
)
cd ..
echo.

REM Check if virtual environment exists
if not exist "venv\Scripts\activate.bat" (
    echo ERROR: Virtual environment not found at venv\Scripts\activate.bat
    echo Please create a virtual environment first:
    echo   python -m venv venv
    pause
    exit /b 1
)

REM Start Flask server in a new window
echo [3/4] Starting Flask server...
start "NetSpider Server" cmd /k "cd /d "%SCRIPT_DIR%server" && ..\venv\Scripts\activate && python app.py"
timeout /t 3 /nobreak >nul
echo Server starting in new window...
echo.

REM Check if node_modules exists
if not exist "client\node_modules" (
    echo WARNING: node_modules not found. Installing dependencies...
    cd client
    call npm install
    if errorlevel 1 (
        echo ERROR: Failed to install npm dependencies.
        pause
        exit /b 1
    )
    cd ..
)

REM Start Electron client
echo [4/4] Starting Electron client...
cd client
start "NetSpider Client" cmd /k "npm start"
cd ..
echo Client starting in new window...
echo.

echo ========================================
echo   NetSpider is starting!
echo ========================================
echo.
echo Components started:
echo   - PostgreSQL Database (Docker, port: %POSTGRES_PORT%)
echo   - Flask Server (port will be shown in server window)
echo   - Electron Client
echo.
echo To stop all components:
echo   1. Close this window
echo   2. Close the Server and Client windows
echo   3. Run: docker-compose down (in docker folder)
echo.
echo Press any key to exit this window (components will continue running)...
pause >nul

