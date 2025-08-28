# K3D Cluster Automation

A comprehensive automation script for setting up local Kubernetes development environments using k3d with optional GitOps tooling.

## 🚀 Features

- **Dual Cluster Setup**: Automatically creates separate dev and prod k3d clusters
- **GitOps Ready**: Optional ArgoCD installation for GitOps workflows
- **Secrets Management**: Optional Sealed Secrets controller installation
- **Demo Applications**: Automatically deploys sample applications for testing
- **Port Management**: Intelligent port conflict detection and resolution
- **Interactive Menu**: User-friendly menu system for all operations
- **Comprehensive Cleanup**: Thorough cleanup of all resources when needed

## 📋 Prerequisites

### Required Tools
- **macOS** (this script is designed for macOS)
- **Homebrew** - [Install from https://brew.sh/](https://brew.sh/)
- **Docker Desktop** - Must be running before script execution

### Auto-Installed Tools
The script will automatically install these tools via Homebrew if not present:
- `kubectl` - Kubernetes command-line tool
- `k3d` - Lightweight Kubernetes distribution in Docker
- `helm` - Kubernetes package manager

## 🏗️ Infrastructure Setup

### Default Configuration

| Component | Dev Cluster | Prod Cluster |
|-----------|-------------|--------------|
| Cluster Name | `dev` | `prod` |
| HTTP Port | `8080` | `9080` |
| HTTPS Port | `8443` | `9443` |
| ArgoCD Port | `30080` | `30081` |

### Network Architecture
```
┌─────────────────┐    ┌─────────────────┐
│   Dev Cluster   │    │  Prod Cluster   │
│                 │    │                 │
│ HTTP:  :8080    │    │ HTTP:  :9080    │
│ HTTPS: :8443    │    │ HTTPS: :9443    │
│ ArgoCD: :30080  │    │ ArgoCD: :30081  │
└─────────────────┘    └─────────────────┘
```

## 🚀 Quick Start

1. **Clone and navigate to the repository:**
   ```bash
   cd k3d-cluster-automation
   ```

2. **Make the script executable:**
   ```bash
   chmod +x scripts/k3d_setup.sh
   ```

3. **Run the setup script:**
   ```bash
   ./scripts/k3d_setup.sh
   ```

4. **Choose your setup type:**
   - **Basic Setup**: Clusters + Demo Apps
   - **Full Setup**: Basic + ArgoCD + Sealed Secrets

## 🎯 Usage Examples

### Basic Development Setup
1. Run the script and select option `1) 🚀 Create/Setup Clusters`
2. Choose `1) 📦 Basic Setup`
3. Accept default configuration or customize ports/names
4. Access your clusters:
   - Dev: http://127.0.0.1:8080/
   - Prod: http://127.0.0.1:9080/

### GitOps-Ready Setup
1. Run the script and select option `1) 🚀 Create/Setup Clusters`
2. Choose `2) 🎯 Full Setup`
3. Accept default configuration
4. Access services:
   - Dev App: http://127.0.0.1:8080/
   - Prod App: http://127.0.0.1:9080/
   - Dev ArgoCD: https://127.0.0.1:30080/
   - Prod ArgoCD: https://127.0.0.1:30081/

## 🔐 ArgoCD Access

When using the Full Setup, ArgoCD will be automatically configured:

- **Dev ArgoCD**: https://127.0.0.1:30080/
- **Prod ArgoCD**: https://127.0.0.1:30081/
- **Username**: `admin`
- **Password**: Automatically displayed after setup completion

> **Note**: Your browser will show a security warning for the self-signed certificate. Click "Advanced" → "Proceed" to continue.

## ⚙️ Configuration Options

### Custom Cluster Configuration
During setup, you can customize:
- Cluster names (default: dev, prod)
- HTTP ports (default: 8080, 9080)
- HTTPS ports (default: 8443, 9443)

### Port Requirements
Ensure these ports are available:
- **8080, 8443** - Dev cluster
- **9080, 9443** - Prod cluster  
- **30080, 30081** - ArgoCD services

## 🧹 Maintenance

### View Current Status
```bash
./scripts/k3d_setup.sh
# Select option 3) 📋 Show Current Status
```

### Complete Cleanup
```bash
./scripts/k3d_setup.sh
# Select option 2) 🧹 Cleanup Everything
```

This will remove:
- All k3d clusters
- Associated Docker containers and networks
- kubectl contexts
- Docker volumes

## 🔧 Troubleshooting

### Common Issues

**Port Conflicts**
```bash
# Check what's using your ports
lsof -iTCP:8080 -sTCP:LISTEN -nP
```

**Docker Issues**
```bash
# Ensure Docker Desktop is running
docker info
```

**ArgoCD Access Issues**
```bash
# Get current ArgoCD password
kubectl --context k3d-dev -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d
```

**Cluster Not Ready**
```bash
# Check cluster status
k3d cluster list
kubectl --context k3d-dev get nodes
```

### Manual Cleanup
If the automated cleanup fails:
```bash
# Remove all k3d clusters
k3d cluster delete --all

# Remove leftover containers
docker ps -a --filter "name=k3d" -q | xargs -r docker rm -f

# Remove networks
docker network ls --filter "name=k3d" -q | xargs -r docker network rm
```

## 📁 Project Structure

```
k3d-cluster-automation/
├── scripts/
│   └── k3d_setup.sh          # Main automation script
├── docs/                     # Additional documentation
├── examples/                 # Configuration examples
├── README.md                 # This file
└── .gitignore               # Git ignore patterns
```

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/improvement`)
3. Make your changes
4. Test thoroughly with both setup options
5. Commit your changes (`git commit -am 'Add improvement'`)
6. Push to the branch (`git push origin feature/improvement`)
7. Create a Pull Request

### Development Guidelines
- Test on clean macOS environments
- Ensure backward compatibility
- Update documentation for new features
- Follow shell scripting best practices
- Include error handling for edge cases

## 📝 License

This project is licensed under the MIT License - see the LICENSE file for details.

## 🆘 Support

If you encounter issues:

1. Check the [Troubleshooting](#-troubleshooting) section
2. Run the status check: `./scripts/k3d_setup.sh` → option 3
3. Create an issue with:
   - Your macOS version
   - Docker Desktop version
   - Complete error output
   - Steps to reproduce

## 🔄 Version History

- **v1.0.0** - Initial release with dual cluster setup
- **v1.1.0** - Added ArgoCD integration
- **v1.2.0** - Added Sealed Secrets support
- **v1.3.0** - Improved error handling and port conflict resolution

---

**Happy Kubernetes Development!** 🎉
