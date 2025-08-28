#!/usr/bin/env bash

# Example custom configuration for k3d_setup.sh
# Copy this file and modify the values as needed

# Cluster Names
export DEV_CLUSTER_NAME="development"
export PROD_CLUSTER_NAME="production"

# Custom Ports (ensure these are available)
export DEV_HTTP_PORT="8081"
export DEV_HTTPS_PORT="8444"
export PROD_HTTP_PORT="9081"
export PROD_HTTPS_PORT="9444"

# Usage:
# 1. Modify the values above
# 2. Source this file: source examples/custom-config.sh
# 3. Run the setup script: ./scripts/k3d_setup.sh

echo "Custom configuration loaded:"
echo "  Dev cluster: ${DEV_CLUSTER_NAME} (ports ${DEV_HTTP_PORT}, ${DEV_HTTPS_PORT})"
echo "  Prod cluster: ${PROD_CLUSTER_NAME} (ports ${PROD_HTTP_PORT}, ${PROD_HTTPS_PORT})"
