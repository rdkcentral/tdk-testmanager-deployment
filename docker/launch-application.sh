#!/bin/bash

##########################################################################
# If not stated otherwise in this file or this component's LICENSE
# file the following copyright and licenses apply:
#
# Copyright 2026 RDK Management
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
# http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
##########################################################################

# TDK Test Manager - Application Launch Script
# Sets up permissions and starts Docker services

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/.env"

# Arguments: [RELEASE_TAG] <RDK_FLAVOUR>; a single argument is treated as the RDK flavor
if [[ $# -eq 1 ]]; then
    RELEASE_TAG_ARG=""
    RDK_FLAVOUR_INPUT="$1"
else
    RELEASE_TAG_ARG="$1"
    RDK_FLAVOUR_INPUT="$2"
fi
RDK_FLAVOUR_ARG="${RDK_FLAVOUR_INPUT^^}"
SUPPORTED_FLAVORS="RDKV RDKB RDKV,RDKB"
# Default compose project name is the folder name ("docker"), so the DB volume is docker_mysql-data
MYSQL_VOLUME_NAME="$(basename "$SCRIPT_DIR")_mysql-data"

log_message() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] $1"
}

# Updates KEY=VALUE in .env, appending the key if it is not present
set_env_value() {
    local key="$1"
    local value="$2"

    if grep -q "^${key}=" "$ENV_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$ENV_FILE"
    else
        [[ -n "$(tail -c1 "$ENV_FILE")" ]] && echo "" >> "$ENV_FILE"
        echo "${key}=${value}" >> "$ENV_FILE"
    fi
    log_message "${key} set to: ${value}"
}

get_env_value() {
    grep "^$1=" "$ENV_FILE" 2>/dev/null | tail -1 | cut -d'=' -f2- | tr -d '[:space:]"'
}

log_message "Starting TDK Test Manager application setup..."

if [[ $# -gt 2 || -z "$RDK_FLAVOUR_ARG" ]]; then
    log_message "ERROR: RDK flavor is mandatory. Deployment not started."
    log_message "Usage: $0 [RELEASE_TAG] <RDKV|RDKB|RDKV,RDKB>"
    exit 1
fi

case "$RDK_FLAVOUR_ARG" in
    RDKV|RDKB|RDKV,RDKB) ;;
    *)
        log_message "ERROR: Invalid RDK flavor '$RDK_FLAVOUR_INPUT'. Supported values: $SUPPORTED_FLAVORS. Deployment not started."
        exit 1
        ;;
esac

if [[ ! -f "$ENV_FILE" ]]; then
    log_message "ERROR: .env file not found at $ENV_FILE"
    exit 1
fi

RELEASE_TAG_SOURCE="command line"
if [[ -z "$RELEASE_TAG_ARG" ]]; then
    RELEASE_TAG_ARG="$(get_env_value RELEASE_TAG)"
    RELEASE_TAG_SOURCE=".env"
    if [[ -z "$RELEASE_TAG_ARG" ]]; then
        log_message "ERROR: Release tag not provided and RELEASE_TAG is not set in $ENV_FILE. Deployment not started."
        exit 1
    fi
fi

log_message "Release tag: $RELEASE_TAG_ARG (from $RELEASE_TAG_SOURCE)"
log_message "RDK flavor : $RDK_FLAVOUR_ARG"

# Verify database directory exists
if [ ! -d "${SCRIPT_DIR}/database" ]; then
    log_message "ERROR: database directory not found at ${SCRIPT_DIR}/database"
    exit 1
fi

# The flavor-specific master dump folder is mounted into MySQL's init directory.
# Both flavors together ("RDKV,RDKB") use the UNIFIED dumps; this mapping applies only to the dump folder.
DB_INIT_FLAVOR="$RDK_FLAVOUR_ARG"
case "$DB_INIT_FLAVOR" in
    RDKV,RDKB) DB_INIT_FLAVOR="UNIFIED" ;;
esac
# Flavor folders are lowercase
DB_INIT_FLAVOR="${DB_INIT_FLAVOR,,}"
export DB_INIT_FLAVOR
FLAVOR_INIT_DIR="${SCRIPT_DIR}/database/init/${DB_INIT_FLAVOR}"
if ! compgen -G "${FLAVOR_INIT_DIR}/*.sql" >/dev/null; then
    log_message "ERROR: No master dump (*.sql) found for flavor '$RDK_FLAVOUR_ARG' in $FLAVOR_INIT_DIR. Deployment not started."
    exit 1
fi
log_message "Master dump folder: $FLAVOR_INIT_DIR"

# Configure directory permissions
log_message "Configuring directory permissions..."
chmod 755 "${SCRIPT_DIR}/database/"
chmod 755 "${SCRIPT_DIR}/database/init/"
chmod 755 "$FLAVOR_INIT_DIR"

# Configure file permissions
log_message "Configuring file permissions..."
chmod 644 "$FLAVOR_INIT_DIR"/*.sql

# Verify Docker daemon is running before proceeding
log_message "Checking Docker daemon status..."
MAX_WAIT=30
WAIT_COUNT=0
while ! docker info >/dev/null 2>&1; do
    WAIT_COUNT=$((WAIT_COUNT + 1))
    if [ $WAIT_COUNT -ge $MAX_WAIT ]; then
        log_message "ERROR: Docker daemon is not running. Cannot connect to Docker at unix:///var/run/docker.sock"
        log_message "Try running: sudo systemctl start docker"
        exit 1
    fi
    log_message "Waiting for Docker daemon to be ready... (${WAIT_COUNT}/${MAX_WAIT})"
    sleep 1
done
log_message "Docker daemon is running."

# Prevent switching flavor on an existing database (only RDKV or RDKB -> RDKV,RDKB is allowed)
PREVIOUS_FLAVOR="$(get_env_value RDK_FLAVOUR)"
PREVIOUS_FLAVOR="${PREVIOUS_FLAVOR^^}"
if [[ -n "$PREVIOUS_FLAVOR" && "$PREVIOUS_FLAVOR" != "$RDK_FLAVOUR_ARG" ]] \
    && docker volume inspect "$MYSQL_VOLUME_NAME" >/dev/null 2>&1; then
    if [[ "$RDK_FLAVOUR_ARG" == "RDKV,RDKB" ]]; then
        log_message "WARNING: Changing deployment flavor from $PREVIOUS_FLAVOR to RDKV,RDKB on existing database volume '$MYSQL_VOLUME_NAME'."
    else
        log_message "ERROR: Existing database volume '$MYSQL_VOLUME_NAME' was deployed with flavor '$PREVIOUS_FLAVOR'."
        log_message "Switching to '$RDK_FLAVOUR_ARG' would mix RDK-V and RDK-B data. Deployment not started."
        log_message "Redeploy with flavor '$PREVIOUS_FLAVOR', or back up the data and remove the volumes for a clean '$RDK_FLAVOUR_ARG' install."
        exit 1
    fi
fi

set_env_value "RELEASE_TAG" "$RELEASE_TAG_ARG"
set_env_value "RDK_FLAVOUR" "$RDK_FLAVOUR_ARG"

# Check if port 3306 is occupied by a non-Docker process
log_message "Checking if port 3306 is available..."
PORT_PID=$(ss -tlnp 2>/dev/null | grep ':3306 ' | grep -oP 'pid=\K[0-9]+' | head -1)
if [ -n "$PORT_PID" ]; then
    PORT_PROCESS=$(ps -p "$PORT_PID" -o comm= 2>/dev/null || echo "unknown")
    # Check if the process holding the port is a Docker container process
    if ! grep -q docker /proc/"$PORT_PID"/cgroup 2>/dev/null; then
        log_message "WARNING: Port 3306 is in use by non-Docker process '${PORT_PROCESS}' (PID: ${PORT_PID})"
        # Attempt to stop and disable native MySQL/MariaDB
        if systemctl is-active --quiet mysql 2>/dev/null; then
            log_message "Stopping and disabling native mysql service..."
            systemctl stop mysql
            systemctl disable mysql
            log_message "Native mysql service stopped and disabled."
        elif systemctl is-active --quiet mysqld 2>/dev/null; then
            log_message "Stopping and disabling native mysqld service..."
            systemctl stop mysqld
            systemctl disable mysqld
            log_message "Native mysqld service stopped and disabled."
        elif systemctl is-active --quiet mariadb 2>/dev/null; then
            log_message "Stopping and disabling native mariadb service..."
            systemctl stop mariadb
            systemctl disable mariadb
            log_message "Native mariadb service stopped and disabled."
        else
            log_message "ERROR: Port 3306 is occupied by '${PORT_PROCESS}' (PID: ${PORT_PID}) but could not identify a known database service to stop."
            log_message "Please free port 3306 manually and retry."
            exit 1
        fi
        # Verify port is now free
        sleep 2
        if ss -tlnp 2>/dev/null | grep -q ':3306 '; then
            log_message "ERROR: Port 3306 is still in use after stopping the service. Please free it manually."
            exit 1
        fi
        log_message "Port 3306 is now available."
    else
        log_message "Port 3306 is in use by a Docker process — skipping conflict check."
    fi
else
    log_message "Port 3306 is available."
fi

# Build and launch containers
log_message "Building Docker images (no cache)..."
docker compose build --no-cache
BUILD_RESULT=$?

if [ $BUILD_RESULT -ne 0 ]; then
    log_message "ERROR: Docker build failed with exit code $BUILD_RESULT"
    exit $BUILD_RESULT
fi

log_message "Starting Docker containers..."
docker compose up -d
LAUNCH_RESULT=$?

if [ $LAUNCH_RESULT -eq 0 ]; then
    log_message "TDK Test Manager launched successfully!"
else
    log_message "ERROR: Failed to start containers (exit code: $LAUNCH_RESULT)"
fi

exit $LAUNCH_RESULT