#!/bin/bash
##########################################################################
# If not stated otherwise in this file or this component's LICENSE
# file the following copyright and licenses apply:
#
# Copyright 2025 RDK Management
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

# Variables - use command line argument first, then RELEASE_TAG from env file, fallback to defaults
echo "=== CLONE SCRIPT START ==="

# If command line argument provided, use it directly (Docker execution)
if [ -n "$1" ]; then
    RELEASE_TAG="$1"
    echo "Using command line argument: '$RELEASE_TAG'"
else
    # No command line argument, try to load from .env file (manual execution)
    echo "No command line argument provided, checking for .env file..."
    if [ -f ".env" ]; then
        echo "Loading .env file..."
        export $(grep -v '^#' .env | xargs)
        RELEASE_TAG=${RELEASE_TAG:-"main"}
        echo "Using RELEASE_TAG from .env: '$RELEASE_TAG'"
    else
        RELEASE_TAG="main"
        echo "No .env file found, using default: '$RELEASE_TAG'"
    fi
fi

echo "Final RELEASE_TAG: '$RELEASE_TAG'"
RDKV_TEST_BRANCH="${RDKV_TEST_BRANCH:-develop}"
RDKB_TEST_BRANCH="${RDKB_TEST_BRANCH:-develop}"
BACKEND_URL="${2:-http://localhost:8443/tdkservice}"
echo "BACKEND_URL: '$BACKEND_URL'"

# RDK flavor: command line argument first, then RDK_FLAVOUR from .env (manual execution)
RDK_FLAVOUR="${3:-$RDK_FLAVOUR}"
RDK_FLAVOUR="${RDK_FLAVOUR^^}"
case "$RDK_FLAVOUR" in
    RDKV|RDKB|RDKV,RDKB)
        echo "RDK_FLAVOUR: '$RDK_FLAVOUR'"
        ;;
    *)
        echo "ERROR: RDK flavor is mandatory and must be one of RDKV, RDKB or RDKV,RDKB (got: '$RDK_FLAVOUR')"
        exit 1
        ;;
esac


backendRepo="https://github.com/rdkcentral/tdk-testmanager-backend.git"
rdkvRepo="https://github.com/rdkcentral/tdk-video-tests.git"
rdkbRepo="https://github.com/rdkcentral/tdk-broadband-tests.git"
deploymentRepo="https://github.com/rdkcentral/tdk-testmanager-deployment.git"

backendDir="tdk-testmanager-backend"
rdkvDir="tdk-video-tests"
rdkbDir="tdk-broadband-tests"
deploymentDir="tdk-testmanager-deployment"

# Location of the TDK fileStore inside the RDK-V / RDK-B test repositories
REPO_FILESTORE_PATH="framework/fileStore"
FILESTORE_DEST="$backendDir/src/main/webapp/fileStore"

# Test repositories required by the selected flavor; for RDKV,RDKB, RDK-V is first so its common framework files take precedence
case "$RDK_FLAVOUR" in
    RDKV)    FLAVOR_REPO_DIRS=("$rdkvDir") ;;
    RDKB)    FLAVOR_REPO_DIRS=("$rdkbDir") ;;
    RDKV,RDKB) FLAVOR_REPO_DIRS=("$rdkvDir" "$rdkbDir") ;;
esac

# Clones a flavor test repository at the given branch, falling back to main; aborts the build if both fail
clone_test_repo() {
    local repoUrl="$1"
    local repoDir="$2"
    local branch="$3"
    if [ -d "$repoDir" ]; then rm -rf "$repoDir"; fi
    echo "Cloning $repoDir repository at branch $branch..."
    git clone --single-branch -b "$branch" "$repoUrl" "$repoDir" || {
        echo "Warning: Branch $branch not found in $repoDir repo, trying main..."
        rm -rf "$repoDir"
        git clone --single-branch -b "main" "$repoUrl" "$repoDir"
    } || {
        echo "ERROR: Unable to clone $repoUrl"
        exit 1
    }
}

# Clone backend repo
echo "Cloning backend repository..."
if [ -d "$backendDir" ]; then rm -rf "$backendDir"; fi
git clone --single-branch -b "$RELEASE_TAG" "$backendRepo" || {
    echo "Warning: Branch $RELEASE_TAG not found in backend repo, trying main..."
    rm -rf "$backendDir"
    git clone --single-branch -b "main" "$backendRepo"
}

# Clone only the test repositories required by the selected flavor
for repoDir in "${FLAVOR_REPO_DIRS[@]}"; do
    if [ "$repoDir" == "$rdkvDir" ]; then
        clone_test_repo "$rdkvRepo" "$rdkvDir" "$RDKV_TEST_BRANCH"
    else
        clone_test_repo "$rdkbRepo" "$rdkbDir" "$RDKB_TEST_BRANCH"
    fi
done

# Clone deployment repo for datamigration folder
echo "Cloning deployment repository..."
if [ -d "$deploymentDir" ]; then rm -rf "$deploymentDir"; fi
git clone --single-branch -b "$RELEASE_TAG" "$deploymentRepo" || {
    echo "Warning: Branch $RELEASE_TAG not found in deployment repo, trying main..."
    rm -rf "$deploymentDir"
    git clone --single-branch -b "main" "$deploymentRepo"
}

# Move RDK-V package scripts to the fileStore root for RDKV and RDKV,RDKB builds.
if [ "$RDK_FLAVOUR" = "RDKV" ] || [ "$RDK_FLAVOUR" = "RDKV,RDKB" ]; then
    rdkvFileStore="$rdkvDir/$REPO_FILESTORE_PATH"
    packageScriptsDir="$rdkvFileStore/packageScripts"
    if [ -d "$packageScriptsDir" ]; then
        echo "Moving RDK-V package scripts to $rdkvFileStore..."
        find "$packageScriptsDir" -mindepth 1 -maxdepth 1 -exec mv -t "$rdkvFileStore" -- {} + || {
            echo "ERROR: Unable to move package scripts from $packageScriptsDir"
            exit 1
        }
        rmdir "$packageScriptsDir"
    else
        echo "No packageScripts folder found at $packageScriptsDir; skipping move."
    fi
fi

# Copy the fileStore of each flavor repository into the backend
mkdir -p "$FILESTORE_DEST"
firstRepo=true
for repoDir in "${FLAVOR_REPO_DIRS[@]}"; do
    repoFileStore="$repoDir/$REPO_FILESTORE_PATH"
    if [ ! -d "$repoFileStore" ]; then
        echo "ERROR: fileStore not found at $repoFileStore"
        exit 1
    fi
    echo "Copying fileStore from $repoDir..."
    if $firstRepo; then
        cp -r "$repoFileStore/." "$FILESTORE_DEST/"
        firstRepo=false
    else
        # Do not overwrite common framework files already provided by the first repository
        cp -rn "$repoFileStore/." "$FILESTORE_DEST/"
    fi
    echo "FileStore from $repoDir copied successfully."
done

# Place the app upgrade and WAR generation scripts in the backend fileStore
# (copied into the image by the Dockerfile at UPGRADE_SCRIPTS_SRC)
UPGRADE_SCRIPTS_SRC="${UPGRADE_SCRIPTS_SRC:-/opt/upgrade-scripts}"
if [ -d "$UPGRADE_SCRIPTS_SRC" ]; then
    echo "Copying app upgrade scripts to backend fileStore..."
    mkdir -p "$FILESTORE_DEST/appDeploymentScripts"
    cp "$UPGRADE_SCRIPTS_SRC/appDeploymentScripts/app_upgrade_config_backup.sh" "$FILESTORE_DEST/appDeploymentScripts/"
    cp "$UPGRADE_SCRIPTS_SRC/appDeploymentScripts/app_upgrade_deploy_new_war.sh" "$FILESTORE_DEST/appDeploymentScripts/"
    cp "$UPGRADE_SCRIPTS_SRC/war_generation.sh" "$FILESTORE_DEST/"
    chmod +x "$FILESTORE_DEST/appDeploymentScripts/app_upgrade_config_backup.sh" \
             "$FILESTORE_DEST/appDeploymentScripts/app_upgrade_deploy_new_war.sh" \
             "$FILESTORE_DEST/war_generation.sh"
    echo "App upgrade scripts copied to $FILESTORE_DEST successfully."
else
    echo "Warning: $UPGRADE_SCRIPTS_SRC not found, app upgrade scripts not placed in fileStore."
fi

# Modify tm.config with backend URL
echo "Modifying tm.config with backend URL"
TM_CONFIG_FILE="$FILESTORE_DEST/tm.config"
if [ -f "$TM_CONFIG_FILE" ]; then
    echo "BACKEND_URL is set to: $BACKEND_URL"
    sed -i 's|${BACKEND_URL}|'"${BACKEND_URL}"'|g' "$TM_CONFIG_FILE"
    echo "tm.config modified successfully."
else
    echo "Warning: tm.config not found at $TM_CONFIG_FILE"
fi

# Copy datamigration folder contents to backend resources/db folder
echo "Copying datamigration folder from deployment repo..."
if [ -d "$deploymentDir/datamigration" ]; then
    # Create the db directory if it doesn't exist
    mkdir -p "$backendDir/src/main/resources/db"

    # Copy each changelog XML and only the SQL files required for this flavor.
    changelogDir="$deploymentDir/datamigration/changelogs"
    if [ ! -d "$changelogDir" ]; then
        echo "ERROR: changelogs folder not found in $deploymentDir/datamigration"
        exit 1
    fi
    changelogDest="$backendDir/src/main/resources/db/changelogs"
    mkdir -p "$changelogDest"
    cp "$changelogDir/changelog-master.xml" "$changelogDest/"
    for releaseDir in "$changelogDir"/release-*; do
        [ -d "$releaseDir" ] || continue
        releaseDest="$changelogDest/${releaseDir##*/}"
        mkdir -p "$releaseDest"
        for xmlFile in "$releaseDir"/*.xml; do
            [ -f "$xmlFile" ] || continue
            cp "$xmlFile" "$releaseDest/"
        done

        case "$RDK_FLAVOUR" in
            RDKV)
                sqlFile="$releaseDir/data-changes-rdkv.sql"
                if [ ! -f "$sqlFile" ]; then
                    echo "ERROR: Flavor SQL file not found: $sqlFile"
                    exit 1
                fi
                cp "$sqlFile" "$releaseDest/"
                ;;
            RDKB)
                sqlFile="$releaseDir/data-changes-rdkb.sql"
                if [ ! -f "$sqlFile" ]; then
                    echo "ERROR: Flavor SQL file not found: $sqlFile"
                    exit 1
                fi
                cp "$sqlFile" "$releaseDest/"
                ;;
            RDKV,RDKB)
                for sqlFile in "$releaseDir/data-changes-rdkv.sql" "$releaseDir/data-changes-rdkb.sql"; do
                    if [ ! -f "$sqlFile" ]; then
                        echo "ERROR: Flavor SQL file not found: $sqlFile"
                        exit 1
                    fi
                    cp "$sqlFile" "$releaseDest/"
                done
                ;;
        esac
    done
    echo "Flavor-specific datamigration changelogs copied to backend src/main/resources/db successfully."

     # Copy only the selected flavor's recovery folder (db/recovery/<FLAVOR>/), which the backend resolves at runtime from RDK_FLAVOUR
    # (both flavors together, "RDKV,RDKB", use the UNIFIED folder)
    RECOVERY_FLAVOR="$RDK_FLAVOUR"
    case "$RECOVERY_FLAVOR" in
        RDKV,RDKB) RECOVERY_FLAVOR="UNIFIED" ;;
    esac
    recoveryDir="$deploymentDir/datamigration/recovery/${RECOVERY_FLAVOR,,}"
    if ! ls "$recoveryDir"/*.sql >/dev/null 2>&1; then
        echo "ERROR: No recovery dump (*.sql) found for flavor $RECOVERY_FLAVOR in $recoveryDir"
        exit 1
    fi
    mkdir -p "$backendDir/src/main/resources/db/recovery"
    cp -r "$recoveryDir" "$backendDir/src/main/resources/db/recovery/"
    echo "Datamigration files ($RECOVERY_FLAVOR recovery dump) copied to backend src/main/resources/db successfully."
else
    echo "Warning: Datamigration folder not found in deployment repo."
fi


# Build WAR file using Maven
echo "Building WAR file with Maven..."
cd "$backendDir"
mvn clean install -DskipTests=true

# Check if any WAR file exists and rename it to tdkservice.war
WAR_FILE=$(ls target/*.war 2>/dev/null)

if [ -n "$WAR_FILE" ]; then
        echo "WAR file found: $WAR_FILE"
        # Rename the WAR file to tdkservice.war
        mv "$WAR_FILE" target/tdkservice.war
        echo "WAR file renamed to tdkservice.war."
        # Copy the renamed WAR file to the Tomcat webapps directory
        echo "Copying WAR file to Tomcat webapps..."
        cp target/tdkservice.war /opt/tomcat/webapps/
else
        echo "No WAR file found in target directory."
fi

echo "Build and deployment complete."

