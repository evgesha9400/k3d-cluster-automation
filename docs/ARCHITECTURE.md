# Architecture Overview

## System Components

### K3D Clusters
The automation creates two lightweight Kubernetes clusters using k3d:

```
┌─────────────────────────────────────────────────────────────┐
│                        Host Machine                         │
│  ┌─────────────────┐              ┌─────────────────┐      │
│  │   Dev Cluster   │              │  Prod Cluster   │      │
│  │                 │              │                 │      │
│  │ ┌─────────────┐ │              │ ┌─────────────┐ │      │
│  │ │   Traefik   │ │              │ │   Traefik   │ │      │
│  │ │ (Ingress)   │ │              │ │ (Ingress)   │ │      │
│  │ └─────────────┘ │              │ └─────────────┘ │      │
│  │                 │              │                 │      │
│  │ ┌─────────────┐ │              │ ┌─────────────┐ │      │
│  │ │   ArgoCD    │ │              │ │   ArgoCD    │ │      │
│  │ │ (Optional)  │ │              │ │ (Optional)  │ │      │
│  │ └─────────────┘ │              │ └─────────────┘ │      │
│  │                 │              │                 │      │
│  │ ┌─────────────┐ │              │ ┌─────────────┐ │      │
│  │ │   Sealed    │ │              │ │   Sealed    │ │      │
│  │ │  Secrets    │ │              │ │  Secrets    │ │      │
│  │ │ (Optional)  │ │              │ │ (Optional)  │ │      │
│  │ └─────────────┘ │              │ └─────────────┘ │      │
│  └─────────────────┘              └─────────────────┘      │
│         │                                   │              │
│    Port Mappings                       Port Mappings       │
│  8080→80, 8443→443                   9080→80, 9443→443     │
│     30080→30080                          30081→30080       │
└─────────────────────────────────────────────────────────────┘
```

### Port Allocation Strategy

| Service | Dev Cluster | Prod Cluster | Purpose |
|---------|-------------|--------------|---------|
| HTTP | 8080 | 9080 | Main application traffic |
| HTTPS | 8443 | 9443 | Secure application traffic |
| ArgoCD | 30080 | 30081 | GitOps management interface |

### Network Flow

1. **External Request** → Host ports (8080/9080)
2. **Docker Port Mapping** → Container ports (80/443)
3. **Traefik Ingress** → Service routing
4. **Service** → Pod endpoints

## Security Considerations

### ArgoCD Security
- Uses NodePort service type for local development
- Self-signed certificates (development only)
- Initial admin password auto-generated
- RBAC enabled by default

### Sealed Secrets
- Encrypts secrets at rest in Git repositories
- Controller manages decryption within cluster
- Public/private key pair per cluster

### Network Isolation
- Each cluster runs in isolated Docker networks
- No cross-cluster communication by default
- Host-only access via mapped ports

## Storage

### Persistent Volumes
- k3d provides local storage class
- Data persists across pod restarts
- Destroyed with cluster deletion

### Configuration Storage
- ConfigMaps for application configuration
- Secrets for sensitive data (encrypted via Sealed Secrets)
- Helm charts stored in remote repositories

## Scalability Considerations

### Resource Limits
- Single node clusters (development focused)
- Resource limits enforced by Docker Desktop
- Suitable for development/testing workflows

### Extension Points
- Additional clusters can be created with different ports
- Custom k3d configurations possible
- Integration with external registries supported

## Monitoring & Observability

### Built-in Components
- k3d metrics-server (optional)
- Traefik dashboard available
- ArgoCD application health monitoring

### Extension Options
- Prometheus/Grafana stack can be added
- Jaeger for distributed tracing
- ELK stack for logging

## Backup & Recovery

### Cluster State
- k3d clusters are ephemeral by design
- Configuration stored in Git (GitOps)
- Persistent data should use external storage

### Disaster Recovery
- Complete cluster recreation via automation
- Application state restored via GitOps
- Secrets restored via Sealed Secrets

## Development Workflow

### Typical Flow
1. **Code Change** → Push to Git
2. **ArgoCD Sync** → Automatic deployment
3. **Testing** → Access via localhost ports
4. **Iteration** → Repeat cycle

### Environment Promotion
1. **Dev Testing** → Validate in dev cluster
2. **Configuration Update** → Modify prod manifests
3. **Prod Deployment** → ArgoCD syncs prod cluster
4. **Verification** → Test via prod ports
