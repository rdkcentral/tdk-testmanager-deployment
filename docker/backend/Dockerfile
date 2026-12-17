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
FROM ubuntu:24.04

# Build argument for branch name
ARG RELEASE_TAG=main
ARG BACKEND_URL
# Deployment flavor: RDKV, RDKB or RDKV,RDKB (no default, must be provided); selects packages and test repositories
ARG RDK_FLAVOUR
# Keep the flavor at runtime so WAR generation follows the deployment flavor
ENV RDK_FLAVOUR=${RDK_FLAVOUR}
# Note: 'main' is the default branch name if not set from environment variable

# Set environment variables
ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=Etc/UTC

# Install system tools and Python 3.12, plus the system packages specific to the RDK flavor
RUN RDKV_APT_PACKAGES="cmake file=1:5.45-3build1 bc=1.07.1-3ubuntu4" \
 && RDKB_APT_PACKAGES="inetutils-ping" \
 && case "${RDK_FLAVOUR}" in \
        RDKV)    FLAVOR_APT_PACKAGES="${RDKV_APT_PACKAGES}" ;; \
        RDKB)    FLAVOR_APT_PACKAGES="${RDKB_APT_PACKAGES}" ;; \
        RDKV,RDKB) FLAVOR_APT_PACKAGES="${RDKV_APT_PACKAGES} ${RDKB_APT_PACKAGES}" ;; \
        *) echo "ERROR: RDK_FLAVOUR must be RDKV, RDKB or RDKV,RDKB (got: '${RDK_FLAVOUR}')" && exit 1 ;; \
    esac \
 && echo "Installing system packages for ${RDK_FLAVOUR}: ${FLAVOR_APT_PACKAGES}" \
 && apt-get update && apt-get upgrade -y && apt-get install -y \
    python3.12 \
    python3.12-venv \
    python3.12-dev \
    python3-pip \
    sshpass \
    openssh-client \
    vim \
    net-tools \
    unzip \
    zip \
    git \
    openjdk-25-jdk \
    wget \
    curl \
    build-essential \
    libmysqlclient21 \
    supervisor \
    ${FLAVOR_APT_PACKAGES} \
 && rm -rf /var/lib/apt/lists/*

# Set Python 3.12 as default
RUN update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.12 1

# Set JAVA_HOME
ENV JAVA_HOME=/usr/lib/jvm/java-25-openjdk-amd64
ENV PATH=$JAVA_HOME/bin:$PATH
# Create and activate virtual environment
RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# Upgrade pip and install the common + flavor specific Python libraries
# pkg-config and default-libmysqlclient-dev are only needed to compile mysqlclient, so they are removed afterwards
COPY backend/requirements/ /opt/requirements/
RUN case "${RDK_FLAVOUR}" in \
        RDKV)    FLAVOR_REQUIREMENTS="-r /opt/requirements/rdkv.txt" ;; \
        RDKB)    FLAVOR_REQUIREMENTS="-r /opt/requirements/rdkb.txt" ;; \
        RDKV,RDKB) FLAVOR_REQUIREMENTS="-r /opt/requirements/rdkv.txt -r /opt/requirements/rdkb.txt" ;; \
    esac \
 && apt-get update && apt-get install -y --no-install-recommends pkg-config default-libmysqlclient-dev \
 && pip install --no-cache-dir pip==25.1.1 \
 && pip install --no-cache-dir -r /opt/requirements/common.txt ${FLAVOR_REQUIREMENTS} \
 && apt-get purge -y --auto-remove pkg-config default-libmysqlclient-dev \
 && rm -rf /var/lib/apt/lists/*

#  Install Maven
ENV MAVEN_VERSION=3.10.2
ENV MAVEN_HOME=/opt/maven
RUN wget https://archive.apache.org/dist/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz -P /tmp \
 && tar -xzvf /tmp/apache-maven-${MAVEN_VERSION}-bin.tar.gz -C /opt \
 && ln -s /opt/apache-maven-${MAVEN_VERSION} /opt/maven \
 && rm /tmp/apache-maven-${MAVEN_VERSION}-bin.tar.gz
ENV PATH=$MAVEN_HOME/bin:$PATH

# Install Tomcat 11
ENV TOMCAT_VERSION=11.0.29
RUN wget https://archive.apache.org/dist/tomcat/tomcat-11/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz -P /tmp \
    && tar xf /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz -C /opt \
    && mv /opt/apache-tomcat-${TOMCAT_VERSION} /opt/tomcat \
    && rm /tmp/apache-tomcat-${TOMCAT_VERSION}.tar.gz

# Set Tomcat env
ENV CATALINA_HOME=/opt/tomcat
ENV PATH=$CATALINA_HOME/bin:$PATH

# Make Tomcat scripts executable
RUN chmod +x $CATALINA_HOME/bin/*.sh

# Install Node.js 24 (required to build and serve the Firebolt Certification app)
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
 && apt-get install -y nodejs \
 && rm -rf /var/lib/apt/lists/*

# Copy clone script and make it executable
COPY clone_repo.sh /opt/clone_repo.sh
RUN chmod +x /opt/clone_repo.sh

# Copy install_chromedriver.sh script and make it executable
COPY install_chromedriver.sh /opt/install_chromedriver.sh

# Add the shell script as executable
RUN chmod +x /opt/install_chromedriver.sh

# Copy the app upgrade and WAR generation scripts; clone_repo.sh places them in the backend fileStore
COPY backend/appDeploymentScripts/ /opt/upgrade-scripts/appDeploymentScripts/
COPY backend/war_generation.sh /opt/upgrade-scripts/war_generation.sh

# Set working directory
WORKDIR /opt

RUN /opt/clone_repo.sh "${RELEASE_TAG}" "${BACKEND_URL}" "${RDK_FLAVOUR}"
# Run the clone script to build the application with branch parameter

# Build the Firebolt Certification app shipped in the tdk-core fileStore (copied by clone_repo.sh).
# It is served by supervisord ("npm run preview" also starts the report server on 8090).
# FIREBOLT_DIR is the app folder name inside fileStore; it must contain package.json.
# Non-fatal: if the folder is missing or the build fails, the image is still built without Firebolt.
ARG FIREBOLT_DIR=firebolt_webapp
# The default report publish URL is derived from BACKEND_URL (http://{IP}:8443/tdkservice/ -> http://{IP}:8443/firebolt-reports/)
RUN FIREBOLT_SRC=/opt/tdk-testmanager-backend/src/main/webapp/fileStore/${FIREBOLT_DIR}; \
    REPORT_URL="${BACKEND_URL%tdkservice*}firebolt-reports/"; \
    if [ "${RDK_FLAVOUR}" = "RDKV" ] || [ "${RDK_FLAVOUR}" = "RDKV,RDKB" ]; then \
        if [ -d "$FIREBOLT_SRC" ]; then \
            cp -r "$FIREBOLT_SRC" /opt/firebolt-app \
            && cd /opt/firebolt-app \
            && { [ -z "$BACKEND_URL" ] || sed -i "s|^export const DEFAULT_REPORT_PUBLISH_URL = .*|export const DEFAULT_REPORT_PUBLISH_URL = '${REPORT_URL}';|" src/config/runtime.ts; } \
            && npm install \
            && npm run build \
            || { echo "WARNING: Firebolt build failed, continuing without Firebolt"; rm -rf /opt/firebolt-app; }; \
        else \
            echo "WARNING: $FIREBOLT_SRC not found, skipping Firebolt"; \
        fi; \
    else \
        echo "Skipping Firebolt build for ${RDK_FLAVOUR} deployment"; \
    fi


# ChromeDriver is only needed for RDK-V (video) test execution
RUN if [ "${RDK_FLAVOUR}" != "RDKB" ]; then /opt/install_chromedriver.sh || true; \
    else echo "Skipping ChromeDriver installation for RDKB deployment"; fi

# Create setenv.sh for Tomcat to pass environment variables
RUN echo '#!/bin/bash' > /opt/tomcat/bin/setenv.sh && \
    echo 'export CATALINA_OPTS="$CATALINA_OPTS $JAVA_OPTS"' >> /opt/tomcat/bin/setenv.sh && \
    chmod +x /opt/tomcat/bin/setenv.sh

# Copy Supervisor config
COPY supervisord.conf /etc/supervisor/conf.d/supervisord.conf

# Expose Tomcat port, Firebolt app port and Firebolt report server port
EXPOSE 8080 5173 8090

# Start supervisor
CMD ["/usr/bin/supervisord", "-n"]

