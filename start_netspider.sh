#!/bin/bash
# NetSpider One-Click Start Script for Mac/Linux
# This script starts all required components: Database, Server, and Client

# Get the directory where this script is located
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$SCRIPT_DIR"

echo "========================================"
echo "  NetSpider Startup Script"
echo "========================================"
echo ""

# Global flag to track if we started a container
CONTAINER_STARTED_BY_SCRIPT=false

# Function to cleanup on exit
cleanup() {
    echo ""
    echo "Shutting down NetSpider..."
    # Kill background processes
    if [ ! -z "$SERVER_PID" ]; then
        kill $SERVER_PID 2>/dev/null
    fi
    if [ ! -z "$CLIENT_PID" ]; then
        kill $CLIENT_PID 2>/dev/null
    fi
    # Stop Docker containers (only if we started them, not if using existing)
    if [ "$CONTAINER_STARTED_BY_SCRIPT" = "true" ] && [ -d "$SCRIPT_DIR/docker" ]; then
        cd "$SCRIPT_DIR/docker"
        docker-compose down 2>/dev/null
    fi
    echo "NetSpider stopped."
    exit 0
}

# Set up signal handlers
trap cleanup SIGINT SIGTERM

# Function to check if a port is available
is_port_available() {
    local port=$1
    
    # Check with lsof
    if lsof -Pi :$port -sTCP:LISTEN -t >/dev/null 2>&1; then
        return 1  # Port is in use
    fi
    
    # Check with netstat (if available)
    if command -v netstat >/dev/null 2>&1; then
        if netstat -an | grep -q ":$port.*LISTEN"; then
            return 1  # Port is in use
        fi
    fi
    
    # Check if any Docker container (running or stopped) is using this port
    # Check running containers
    if docker ps --format "{{.Ports}}" 2>/dev/null | grep -q ":$port->"; then
        return 1  # Port is in use by Docker
    fi
    
    # Check if port is mapped in existing containers
    # This checks the actual port bindings
    CONTAINER_IDS=$(docker ps -aq 2>/dev/null)
    if [ ! -z "$CONTAINER_IDS" ]; then
        for container_id in $CONTAINER_IDS; do
            if docker port "$container_id" 2>/dev/null | grep -q ":$port$"; then
                return 1  # Port is mapped by a Docker container
            fi
        done
    fi
    
    # Try to actually bind to the port to verify it's available
    # We test both 127.0.0.1 and 0.0.0.0 since Docker binds to 0.0.0.0
    if command -v python3 >/dev/null 2>&1; then
        # Test binding to 0.0.0.0 (what Docker uses)
        python3 -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('0.0.0.0', $port)); s.close()" 2>/dev/null
        if [ $? -ne 0 ]; then
            return 1  # Port is in use
        fi
    fi
    
    return 0  # Port is available
}

# Function to find an available port
find_available_port() {
    local start_port=$1
    local max_attempts=100
    
    for port in $(seq $start_port $((start_port + max_attempts - 1))); do
        if is_port_available $port; then
            echo $port
            return 0
        fi
    done
    
    echo ""
    return 1
}

# Check if Docker is running
echo "[1/4] Checking Docker..."
if ! docker info >/dev/null 2>&1; then
    echo "ERROR: Docker is not running or not installed."
    echo "Please start Docker Desktop and try again."
    exit 1
fi
echo "Docker is running."
echo ""

# Start PostgreSQL database
echo "[2/4] Starting PostgreSQL database..."
cd "$SCRIPT_DIR/docker"

# Check for existing NetSpider PostgreSQL containers (both possible names)
EXISTING_CONTAINER=""
EXISTING_PORT=""

# Check for netspider_postgres_db (from docker/docker-compose.yml)
if docker ps | grep -q netspider_postgres_db; then
    EXISTING_CONTAINER="netspider_postgres_db"
    PORT_LINE=$(docker port netspider_postgres_db 2>/dev/null | grep "5432/tcp")
    if [ ! -z "$PORT_LINE" ]; then
        EXISTING_PORT=$(echo "$PORT_LINE" | sed 's/.*:\([0-9]*\)->.*/\1/')
    fi
# Check for postgres_netspider (from server/Backend/docker-compose.yml)
elif docker ps | grep -q postgres_netspider; then
    EXISTING_CONTAINER="postgres_netspider"
    PORT_LINE=$(docker port postgres_netspider 2>/dev/null | grep "5432/tcp")
    if [ ! -z "$PORT_LINE" ]; then
        EXISTING_PORT=$(echo "$PORT_LINE" | sed 's/.*:\([0-9]*\)->.*/\1/')
    fi
fi

# If we found a running container, use it
if [ ! -z "$EXISTING_CONTAINER" ]; then
    echo "Found existing PostgreSQL container: $EXISTING_CONTAINER"
    if [ -z "$EXISTING_PORT" ]; then
        EXISTING_PORT=5432
    fi
    POSTGRES_PORT=$EXISTING_PORT
    echo "Using PostgreSQL port: $POSTGRES_PORT"
    # Save port to config file
    echo "{\"postgres_port\": $POSTGRES_PORT}" > "$SCRIPT_DIR/port_config.json"
    echo "Using existing container - no need to start a new one."
else
    # No running container found - check for stopped containers and clean them up
    if docker ps -a | grep -q netspider_postgres_db; then
        echo "Removing stopped container netspider_postgres_db..."
        docker rm netspider_postgres_db >/dev/null 2>&1
    fi
    if docker ps -a | grep -q postgres_netspider; then
        echo "Removing stopped container postgres_netspider..."
        docker rm postgres_netspider >/dev/null 2>&1
    fi
    
    # Start fresh container
    # Find an available port for PostgreSQL
    echo "Finding available port for PostgreSQL..."
    POSTGRES_PORT=$(find_available_port 5432)
    if [ -z "$POSTGRES_PORT" ]; then
        echo "ERROR: Could not find an available port for PostgreSQL."
        exit 1
    fi
    echo "Using PostgreSQL port: $POSTGRES_PORT"
    
    # Export POSTGRES_PORT for docker-compose
    export POSTGRES_PORT
    
    # Save port to config file for server to read
    echo "{\"postgres_port\": $POSTGRES_PORT}" > "$SCRIPT_DIR/port_config.json"
    
    if ! docker-compose up -d; then
        echo "ERROR: Failed to start database."
        exit 1
    fi
    CONTAINER_STARTED_BY_SCRIPT=true
    echo "Database started successfully on port $POSTGRES_PORT"
    echo "Waiting for database to be ready..."
    sleep 5
fi
cd "$SCRIPT_DIR"
echo ""

# Check if virtual environment exists
if [ ! -f "venv/bin/activate" ]; then
    echo "ERROR: Virtual environment not found at venv/bin/activate"
    echo "Please create a virtual environment first:"
    echo "  python3 -m venv venv"
    exit 1
fi

# Start Flask server in background
echo "[3/4] Starting Flask server..."
cd "$SCRIPT_DIR/server"
source ../venv/bin/activate
python app.py > ../server.log 2>&1 &
SERVER_PID=$!
cd "$SCRIPT_DIR"
sleep 3
echo "Server started (PID: $SERVER_PID)"
echo ""

# Check if node_modules exists
if [ ! -d "client/node_modules" ]; then
    echo "WARNING: node_modules not found. Installing dependencies..."
    cd "$SCRIPT_DIR/client"
    if ! npm install; then
        echo "ERROR: Failed to install npm dependencies."
        cleanup
        exit 1
    fi
    cd "$SCRIPT_DIR"
fi

# Start Electron client
echo "[4/4] Starting Electron client..."
cd "$SCRIPT_DIR/client"
npm start > ../client.log 2>&1 &
CLIENT_PID=$!
cd "$SCRIPT_DIR"
echo "Client started (PID: $CLIENT_PID)"
echo ""

echo "========================================"
echo "  NetSpider is running!"
echo "========================================"
echo ""
echo "Components started:"
echo "  - PostgreSQL Database (Docker, port: ${POSTGRES_PORT:-5432})"
echo "  - Flask Server (PID: $SERVER_PID, port will be shown in server.log)"
echo "  - Electron Client (PID: $CLIENT_PID)"
echo ""
echo "Logs:"
echo "  - Server: $SCRIPT_DIR/server.log"
echo "  - Client: $SCRIPT_DIR/client.log"
echo ""
echo "Press Ctrl+C to stop all components..."
echo ""

# Wait for processes to finish or user interrupt
while true; do
    # Check if at least one process is still running
    SERVER_RUNNING=$(kill -0 $SERVER_PID 2>/dev/null && echo "yes" || echo "no")
    CLIENT_RUNNING=$(kill -0 $CLIENT_PID 2>/dev/null && echo "yes" || echo "no")
    
    if [ "$SERVER_RUNNING" = "no" ] && [ "$CLIENT_RUNNING" = "no" ]; then
        echo "All processes have stopped."
        cleanup
        break
    fi
    sleep 1
done

