#!/usr/bin/env bash
set -euo pipefail

############################
# Default Configuration
############################
DEFAULT_DEV_NAME="dev"
DEFAULT_PROD_NAME="prod"
DEFAULT_DEV_HTTP_PORT="8080"
DEFAULT_DEV_HTTPS_PORT="8443"
DEFAULT_PROD_HTTP_PORT="9080"
DEFAULT_PROD_HTTPS_PORT="9443"

# Global variables
DEV_NAME=""
PROD_NAME=""
DEV_HTTP_PORT=""
DEV_HTTPS_PORT=""
PROD_HTTP_PORT=""
PROD_HTTPS_PORT=""
DEPLOY_DEMO=0
ACTION=""

############################
# Color helpers
############################
log()    { printf "\033[1;34m[INFO]\033[0m %s\n" "$*" >&2; }
ok()     { printf "\033[1;32m[ OK ]\033[0m %s\n" "$*" >&2; }
warn()   { printf "\033[1;33m[WARN]\033[0m %s\n" "$*" >&2; }
err()    { printf "\033[1;31m[FAIL]\033[0m %s\n" "$*" >&2; }
header() { printf "\033[1;36m%s\033[0m\n" "$*"; }
menu()   { printf "\033[1;37m%s\033[0m\n" "$*"; }

############################
# Utility functions
############################
require_cmd() {
  command -v "$1" >/dev/null 2>&1 || return 1
}

brew_install_if_missing() {
  local formula="$1"
  if ! brew list --versions "$formula" >/dev/null 2>&1; then
    log "Installing $formula via Homebrew..."
    brew install "$formula"
  else
    ok "$formula already installed"
  fi
}

check_port_free() {
  local port="$1"
  if lsof -iTCP:"$port" -sTCP:LISTEN -nP >/dev/null 2>&1; then
    err "Host port $port is already in use. Please free the port or choose a different one."
    return 1
  fi
}

create_cluster() {
  local name="$1" http="$2" https="$3"
  local ctx="k3d-$name"
  
  # Determine ArgoCD port based on cluster name
  local argocd_port
  if [[ "$name" == "$DEV_NAME" ]]; then
    argocd_port="30080"
  else
    argocd_port="30081"
  fi
  
  # Delete if exists (idempotent script)
  if k3d cluster list | awk 'NR>1{print $1}' | grep -qx "$name"; then
    warn "Cluster '$name' exists; deleting to recreate..."
    k3d cluster delete "$name" >/dev/null || true
    # Wait a moment for cleanup to complete
    sleep 2
  fi
  
  # Clean up any leftover containers for this cluster
  docker ps -a --filter "name=k3d-$name" -q | while read -r container; do
    if [[ -n "$container" ]]; then
      log "Cleaning up leftover container for cluster '$name'"
      docker rm -f "$container" 2>/dev/null || true
    fi
  done
  
  if ! check_port_free "$http" || ! check_port_free "$https" || ! check_port_free "$argocd_port"; then
    return 1
  fi
  
  log "Creating k3d cluster '$name' (ports $http->80, $https->443, ArgoCD: $argocd_port)..."
  # Use bundled Traefik - no custom installation needed
  if ! k3d cluster create "$name" \
    --servers 1 \
    --agents 0 \
    --port "${http}:80@loadbalancer" \
    --port "${https}:443@loadbalancer" \
    --port "${argocd_port}:30080@server:0" >/dev/null 2>&1; then
    err "Failed to create cluster '$name'. This may be due to port conflicts or Docker issues."
    err "Try running the cleanup option first, or check that Docker Desktop is running properly."
    return 1
  fi
  
  # Wait for cluster to be ready
  log "Waiting for cluster '$name' to be ready..."
  local max_attempts=30
  local attempt=1
  while ! kubectl --context "$ctx" get nodes >/dev/null 2>&1; do
    if [[ $attempt -ge $max_attempts ]]; then
      err "Cluster '$name' failed to become ready after $max_attempts attempts"
      return 1
    fi
    sleep 2
    ((attempt++))
  done
  
  ok "Cluster '$name' created (context: $ctx)"
  echo "$ctx"
}

deploy_demo_app() {
  local ctx="$1" env="$2"
  log "Deploying demo app to $env..."
  kubectl --context "$ctx" create ns apps --dry-run=client -o yaml | kubectl --context "$ctx" apply -f - >/dev/null
  
  cat <<YAML | kubectl --context "$ctx" -n apps apply -f - >/dev/null
apiVersion: apps/v1
kind: Deployment
metadata: { name: my-api }
spec:
  replicas: 1
  selector: { matchLabels: { app: my-api } }
  template:
    metadata: { labels: { app: my-api } }
    spec:
      containers:
      - name: app
        image: hashicorp/http-echo:0.2.3
        args: ["-text=Hello from $env cluster!","-listen=:80"]
        ports: [{ containerPort: 80 }]
---
apiVersion: v1
kind: Service
metadata: { name: my-api }
spec:
  selector: { app: my-api }
  ports:
  - name: http
    port: 80
    targetPort: 80
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata: 
  name: my-api
spec:
  ingressClassName: traefik
  rules:
  - http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: my-api
            port: { number: 80 }
YAML
  
  kubectl --context "$ctx" -n apps rollout status deploy/my-api --timeout=120s
  ok "Demo app deployed to $env cluster"
}

install_argocd() {
  local ctx="$1" env="$2"
  log "Installing ArgoCD on $env cluster..."
  
  kubectl --context "$ctx" create namespace argocd --dry-run=client -o yaml | kubectl --context "$ctx" apply -f - >/dev/null
  
  # Add ArgoCD Helm repo
  helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
  helm repo update >/dev/null
  
  # Install ArgoCD with simple configuration
  if ! helm upgrade --install argocd argo/argo-cd \
    --namespace argocd \
    --kube-context "$ctx" \
    --set server.service.type=NodePort \
    --set server.service.nodePortHttp=30080 \
    --set server.insecure=true \
    --timeout=300s \
    --wait 2>&1; then
    err "Failed to install ArgoCD on $env cluster"
    return 1
  fi
  
  # Wait for ArgoCD initial admin secret to be created and ready
  log "Waiting for ArgoCD initial password to be generated..."
  local max_attempts=60
  local attempt=1
  while ! kubectl --context "$ctx" -n argocd get secret argocd-initial-admin-secret >/dev/null 2>&1; do
    if [[ $attempt -ge $max_attempts ]]; then
      warn "ArgoCD initial password not ready after $max_attempts attempts"
      break
    fi
    sleep 2
    ((attempt++))
  done
  
  # Additional wait to ensure password is fully populated
  sleep 5
  
  ok "ArgoCD installed on $env cluster"
}

get_argocd_password() {
  local ctx="$1"
  local max_attempts=10
  local attempt=1
  local password=""
  
  while [[ $attempt -le $max_attempts ]]; do
    password=$(kubectl --context "$ctx" -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" 2>/dev/null | base64 -d 2>/dev/null)
    if [[ -n "$password" && "$password" != "Password not ready yet" ]]; then
      echo "$password"
      return 0
    fi
    log "Attempt $attempt/$max_attempts: Waiting for ArgoCD password to be ready..."
    sleep 3
    ((attempt++))
  done
  
  warn "Could not retrieve ArgoCD password after $max_attempts attempts"
  echo "Check manually with: kubectl --context $ctx -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}

install_sealed_secrets() {
  local ctx="$1" env="$2"
  log "Installing Sealed Secrets on $env cluster..."
  
  if ! kubectl --context "$ctx" apply -f https://github.com/bitnami-labs/sealed-secrets/releases/download/v0.24.0/controller.yaml >/dev/null 2>&1; then
    err "Failed to install Sealed Secrets on $env cluster"
    return 1
  fi
  
  if ! kubectl --context "$ctx" -n kube-system rollout status deploy/sealed-secrets-controller --timeout=180s; then
    err "Sealed Secrets deployment failed to become ready on $env cluster"
    return 1
  fi
  ok "Sealed Secrets installed on $env cluster"
}

############################
# Menu functions
############################
show_main_menu() {
  clear
  header "╔══════════════════════════════════════════════════╗"
  header "║           K3D Kubernetes Cluster Setup           ║"
  header "╚══════════════════════════════════════════════════╝"
  echo
  menu "1) 🚀 Create/Setup Clusters"
  menu "2) 🧹 Cleanup Everything"
  menu "3) 📋 Show Current Status"
  menu "4) ⚙️  Configuration Settings"
  menu "5) 🚪 Exit"
  echo
}

show_setup_menu() {
  clear
  header "╔══════════════════════════════════════════════════╗"
  header "║              Cluster Setup Options               ║"
  header "╚══════════════════════════════════════════════════╝"
  echo
  menu "1) 📦 Basic Setup (Clusters + Demo Apps)"
  menu "2) 🎯 Full Setup (Basic + ArgoCD + Sealed Secrets)"
  menu "3) 🔙 Back to Main Menu"
  echo
}

get_cluster_config() {
  echo
  header "Cluster Configuration"
  echo "Press Enter to use defaults shown in [brackets]"
  echo
  
  read -p "Dev cluster name [$DEFAULT_DEV_NAME]: " DEV_NAME
  DEV_NAME=${DEV_NAME:-$DEFAULT_DEV_NAME}
  
  read -p "Prod cluster name [$DEFAULT_PROD_NAME]: " PROD_NAME
  PROD_NAME=${PROD_NAME:-$DEFAULT_PROD_NAME}
  
  read -p "Dev HTTP port [$DEFAULT_DEV_HTTP_PORT]: " DEV_HTTP_PORT
  DEV_HTTP_PORT=${DEV_HTTP_PORT:-$DEFAULT_DEV_HTTP_PORT}
  
  read -p "Dev HTTPS port [$DEFAULT_DEV_HTTPS_PORT]: " DEV_HTTPS_PORT
  DEV_HTTPS_PORT=${DEV_HTTPS_PORT:-$DEFAULT_DEV_HTTPS_PORT}
  
  read -p "Prod HTTP port [$DEFAULT_PROD_HTTP_PORT]: " PROD_HTTP_PORT
  PROD_HTTP_PORT=${PROD_HTTP_PORT:-$DEFAULT_PROD_HTTP_PORT}
  
  read -p "Prod HTTPS port [$DEFAULT_PROD_HTTPS_PORT]: " PROD_HTTPS_PORT
  PROD_HTTPS_PORT=${PROD_HTTPS_PORT:-$DEFAULT_PROD_HTTPS_PORT}
  
  echo
  log "Configuration:"
  log "  Dev cluster: $DEV_NAME (ports $DEV_HTTP_PORT, $DEV_HTTPS_PORT)"
  log "  Prod cluster: $PROD_NAME (ports $PROD_HTTP_PORT, $PROD_HTTPS_PORT)"
  echo
}

show_current_status() {
  clear
  header "╔══════════════════════════════════════════════════╗"
  header "║                Current Status                    ║"
  header "╚══════════════════════════════════════════════════╝"
  echo
  
  log "K3D Clusters:"
  if k3d cluster list >/dev/null 2>&1; then
    local cluster_output
    cluster_output=$(k3d cluster list)
    if echo "$cluster_output" | grep -q "NAME"; then
      echo "$cluster_output" | sed 's/^/  /'
    else
      echo "  No k3d clusters found"
    fi
  else
    warn "k3d not available"
  fi
  
  echo
  log "Kubernetes Contexts:"
  if kubectl config get-contexts >/dev/null 2>&1; then
    local context_output
    context_output=$(kubectl config get-contexts | awk 'NR==1 || /k3d-/')
    if [[ -n "$context_output" ]]; then
      echo "$context_output" | sed 's/^/  /'
    else
      echo "  No k3d contexts found"
    fi
  else
    warn "kubectl not available"
  fi
  
  echo
  log "Port Usage:"
  for port in 8080 8443 9080 9443 30080 30081; do
    if lsof -iTCP:"$port" -sTCP:LISTEN -nP >/dev/null 2>&1; then
      warn "  Port $port: IN USE"
    else
      ok "  Port $port: available"
    fi
  done
  
  echo
  read -p "Press Enter to continue..."
}

cleanup_everything() {
  clear
  header "╔══════════════════════════════════════════════════╗"
  header "║                   CLEANUP                        ║"
  header "╚══════════════════════════════════════════════════╝"
  echo
  warn "This will DELETE ALL k3d clusters and related resources!"
  echo
  read -p "Are you sure? Type 'yes' to confirm: " confirm
  
  if [[ "$confirm" != "yes" ]]; then
    warn "Cleanup cancelled"
    sleep 2
    return
  fi
  
  log "Cleaning up all k3d clusters..."
  
  # Enhanced cleanup - delete all k3d clusters
  if k3d cluster list >/dev/null 2>&1; then
    k3d cluster list | awk 'NR>1 {print $1}' | while read -r cluster; do
      if [[ -n "$cluster" ]]; then
        log "Deleting cluster: $cluster"
        k3d cluster delete "$cluster" 2>/dev/null || true
      fi
    done
  fi
  
  # Clean up any remaining k3d containers
  log "Cleaning up remaining k3d containers..."
  docker ps -a --filter "name=k3d" -q | while read -r container; do
    if [[ -n "$container" ]]; then
      log "Removing container: $container"
      docker rm -f "$container" 2>/dev/null || true
    fi
  done
  
  # Clean up k3d networks
  log "Cleaning up k3d networks..."
  docker network ls --filter "name=k3d" -q | while read -r network; do
    if [[ -n "$network" ]]; then
      log "Removing network: $network"
      docker network rm "$network" 2>/dev/null || true
    fi
  done
  
  # Clean up k3d volumes
  log "Cleaning up k3d volumes..."
  docker volume ls --filter "name=k3d" -q | while read -r volume; do
    if [[ -n "$volume" ]]; then
      log "Removing volume: $volume"
      docker volume rm "$volume" 2>/dev/null || true
    fi
  done
  
  # Clean up kubectl contexts
  log "Cleaning up kubectl contexts..."
  kubectl config get-contexts -o name 2>/dev/null | grep "k3d-" | while read -r ctx; do
    kubectl config delete-context "$ctx" >/dev/null 2>&1 || true
  done
  
  ok "Cleanup completed!"
  echo
  read -p "Press Enter to continue..."
}

############################
# Pre-flight checks
############################
preflight_checks() {
  log "Running preflight checks..."
  
  if [[ "$(uname -s)" != "Darwin" ]]; then
    err "This script targets macOS. Detected: $(uname -a)"
    exit 1
  fi
  
  if ! require_cmd brew; then
    err "Homebrew not found. Install from https://brew.sh/ then re-run."
    exit 1
  fi
  
  # Docker Desktop: CLI + daemon
  if ! require_cmd docker; then
    warn "'docker' CLI not in PATH. If Docker Desktop is installed, try symlinking:"
    cat <<EOF
  sudo mkdir -p /usr/local/bin
  sudo ln -sf /Applications/Docker.app/Contents/Resources/bin/docker /usr/local/bin/docker
EOF
    exit 1
  fi
  
  if ! docker info >/dev/null 2>&1; then
    err "Docker daemon not reachable. Start Docker Desktop (whale icon) and re-run."
    exit 1
  fi
  
  ok "Docker Desktop is running"
}

install_tools() {
  log "Installing/Updating required tools..."
  brew_install_if_missing kubernetes-cli  # kubectl
  brew_install_if_missing k3d
  brew_install_if_missing helm
  
  # Helm repos (only add what we need)
  helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
  helm repo update >/dev/null
  ok "All tools ready"
}

create_clusters() {
  log "Creating clusters with configuration:"
  log "  Dev: $DEV_NAME (ports $DEV_HTTP_PORT, $DEV_HTTPS_PORT)"
  log "  Prod: $PROD_NAME (ports $PROD_HTTP_PORT, $PROD_HTTPS_PORT)"
  echo
  
  DEV_CTX="$(create_cluster "$DEV_NAME" "$DEV_HTTP_PORT" "$DEV_HTTPS_PORT")"
  PROD_CTX="$(create_cluster "$PROD_NAME" "$PROD_HTTP_PORT" "$PROD_HTTPS_PORT")"
  
  # Deploy demo apps by default for basic setup
  deploy_demo_app "$DEV_CTX" "$DEV_NAME"
  deploy_demo_app "$PROD_CTX" "$PROD_NAME"
  
  # Set dev cluster as default kubectl context
  log "Setting dev cluster ($DEV_CTX) as default kubectl context..."
  kubectl config use-context "$DEV_CTX" >/dev/null
  ok "Default kubectl context set to $DEV_CTX"
}

setup_gitops_tools() {
  local dev_ctx="k3d-$DEV_NAME"
  local prod_ctx="k3d-$PROD_NAME"
  
  # Install ArgoCD
  install_argocd "$dev_ctx" "$DEV_NAME"
  install_argocd "$prod_ctx" "$PROD_NAME"
  
  # Install Sealed Secrets
  install_sealed_secrets "$dev_ctx" "$DEV_NAME"
  install_sealed_secrets "$prod_ctx" "$PROD_NAME"
}

show_completion_summary() {
  clear
  header "╔══════════════════════════════════════════════════╗"
  header "║                Setup Complete!                   ║"
  header "╚══════════════════════════════════════════════════╝"
  echo
  
  ok "Clusters created successfully:"
  kubectl config get-contexts | awk 'NR==1 || /k3d-/ {print "  " $0}'
  echo
  
  log "✅ WORKING URLs (accessible immediately):"
  echo "  🌐 Dev cluster:   http://127.0.0.1:${DEV_HTTP_PORT}/"
  echo "  🌐 Prod cluster:  http://127.0.0.1:${PROD_HTTP_PORT}/"
  echo
  
  if [[ "$ACTION" == "full" ]]; then
    echo
    log "🎯 ArgoCD Access (NodePort - no /etc/hosts needed):"
    
    # Get ArgoCD admin password with retry logic
    local admin_password
    admin_password=$(get_argocd_password "k3d-$DEV_NAME")
    
    echo "  🔗 Dev ArgoCD:   https://127.0.0.1:30080/"
    echo "  🔗 Prod ArgoCD:  https://127.0.0.1:30081/"
    echo "  👤 Username:     admin"
    echo "  🔑 Password:     $admin_password"
  fi
  
  echo
  ok "🎉 All services are ready and accessible via the URLs above!"
  echo
  read -p "Press Enter to return to main menu..."
}

############################
# Main execution flow
############################
main() {
  while true; do
    show_main_menu
    read -p "Choose an option [1-5]: " choice
    
    case $choice in
      1)
        # Setup clusters
        while true; do
          show_setup_menu
          read -p "Choose setup type [1-3]: " setup_choice
          
          case $setup_choice in
            1) ACTION="basic"; break ;;
            2) ACTION="full"; break ;;
            3) break ;;
            *) warn "Invalid choice. Please try again."; sleep 1 ;;
          esac
        done
        
        if [[ -n "$ACTION" ]]; then
          get_cluster_config
          
          read -p "Proceed with setup? [Y/n]: " confirm
          if [[ "$confirm" =~ ^[Nn]$ ]]; then
            warn "Setup cancelled"
            sleep 2
            ACTION=""
            continue
          fi
          
          # Run setup
          preflight_checks
          install_tools
          create_clusters
          
          if [[ "$ACTION" == "full" ]]; then
            setup_gitops_tools
          fi
          
          show_completion_summary
          ACTION=""
        fi
        ;;
      2)
        cleanup_everything
        ;;
      3)
        show_current_status
        ;;
      4)
        get_cluster_config
        ;;
      5)
        ok "Goodbye!"
        exit 0
        ;;
      *)
        warn "Invalid choice. Please try again."
        sleep 1
        ;;
    esac
  done
}

# Run main function
main "$@"
