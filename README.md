# GitOps Demo — Multi-Service Platform

A production-style GitOps demo showcasing three interdependent microservices built, scanned, and deployed using the **gitops-platform** CI system and **Flux CD** for continuous delivery.

## Architecture

```
Browser
   │
   ▼
Node.js Frontend  (:3000 / NodePort 30090)
   │
   ├──▶ Go Products Catalog   (:8081 / ClusterIP)
   │      └─ 5 products, lightweight stdlib HTTP server
   │
   └──▶ Java Inventory Service (:8080 / ClusterIP)
          └─ Spring Boot, Products + Orders REST API, H2 DB
```

All three services run in the `demo` namespace. Only the Node.js frontend is exposed externally.

## Application Repositories

| Service | Repo | Language | Port |
|---------|------|----------|------|
| Frontend | [k8secops/nodejs](https://github.com/k8secops/nodejs) | Node.js 20 | 3000 |
| Inventory API | [k8secops/java](https://github.com/k8secops/java) | Java 17 / Spring Boot | 8080 |
| Products Catalog | [k8secops/go](https://github.com/k8secops/go) | Go 1.21 | 8081 |

## What the Dashboard Shows

- **Service health indicators** — live status of all 3 services
- **Product Catalog cards** — data fetched from the Go service
- **Inventory table** — product stock levels from the Java service
- **Orders table** — recent orders from the Java service
- **Place Demo Order** button — creates a live order via Java API, auto-refreshes

## GitOps Flow

```
Code Push → gitops-platform CI
               │
               ├─ Clone → Secrets Scan → SAST → SCA
               ├─ Compile → Unit Tests
               ├─ Build Image (Kaniko) → Image Scan (Trivy/Grype)
               ├─ AI Security Analysis
               ├─ Human Gate (approve/reject)
               └─ Push Image to Docker Hub ──▶ Flux detects new tag
                                                    │
                                                    ├─ Updates deployment.yaml in git
                                                    └─ Reconciles cluster
```

## Prerequisites

- Kubernetes cluster (Kind, k3s, or any cloud cluster)
- `kubectl` configured and connected to the cluster
- Docker Hub account with images pushed by gitops-platform
- GitHub Personal Access Token (PAT) with `repo` scope
- Docker Hub Access Token with `read` scope

## Quick Start

```bash
git clone https://github.com/k8secops/k8secops_demo.git
cd k8secops_demo
chmod +x install.sh
./install.sh
```

The script will:
1. Install Flux CLI v2.4.0 (if not present)
2. Install Flux controllers including image automation
3. Prompt for your GitHub PAT and Docker Hub token
4. Create the required secrets in `flux-system`
5. Apply all Flux resources
6. Reconcile and show status

## Manual Installation

If you prefer step-by-step:

### 1. Install Flux CLI

```bash
curl -s https://fluxcd.io/install.sh | sudo FLUX_VERSION=2.4.0 bash
```

### 2. Install Flux controllers

```bash
flux install \
  --components-extra=image-reflector-controller,image-automation-controller
```

### 3. Create secrets

```bash
# GitHub credentials (Flux uses this to read manifests and push image tag updates)
kubectl create secret generic github-credentials \
  --from-literal=username=k8secops \
  --from-literal=password=<GITHUB_PAT> \
  -n flux-system

# Docker Hub credentials (Flux uses this to scan for new image tags)
kubectl create secret docker-registry dockerhub-credentials \
  --docker-server=index.docker.io \
  --docker-username=k8secops \
  --docker-password=<DOCKERHUB_TOKEN> \
  -n flux-system
```

### 4. Apply Flux resources

```bash
kubectl apply -k ./flux/
```

### 5. Reconcile

```bash
flux reconcile source git demo-go
flux reconcile source git demo-java
flux reconcile source git demo-nodejs

flux reconcile image repository demo-go
flux reconcile image repository demo-java
flux reconcile image repository demo-nodejs
```

## Accessing the Dashboard

**On WSL / local machine:**
```bash
kubectl port-forward -n demo svc/nodejs-frontend 3000:3000
# Open http://localhost:3000
```

**On a server with node access:**
```bash
kubectl get nodes -o wide   # get node IP
# Open http://<node-ip>:30090
```

## Flux Resources

All Flux resources live in [`flux/`](flux/):

| File | Purpose |
|------|---------|
| `gitrepository-*.yaml` | Watches each GitHub repo every 1 minute |
| `kustomization-*.yaml` | Deploys from each repo's `kubernetes/` folder |
| `imagerepository-*.yaml` | Scans Docker Hub for new image tags every 1 minute |
| `imagepolicy-*.yaml` | Selects latest tag matching `<app>-main-<hex>-<date>-<time>` |
| `imageupdateautomation-*.yaml` | Auto-commits new image tags back to git |

## Image Tag Format

The gitops-platform tags images as:

```
k8secops/<app>:<app>-main-<build-id>-<YYYYMMDD>-<HHMMSS>
```

Example: `k8secops/java:java-main-0000019f-20260628-063653`

Flux ImagePolicy selects the latest by alphabetical order (date+time suffix is ISO format so it sorts correctly).

## Useful Commands

```bash
# Check all Flux resources
flux get all -n flux-system

# Check pods
kubectl get pods -n demo

# Force reconcile everything
flux reconcile source git demo-go && flux reconcile kustomization demo-go
flux reconcile source git demo-java && flux reconcile kustomization demo-java
flux reconcile source git demo-nodejs && flux reconcile kustomization demo-nodejs

# Force image scan and update
flux reconcile image repository demo-java
flux reconcile image update demo-java

# View logs
kubectl logs -n demo deployment/nodejs-frontend
kubectl logs -n demo deployment/java-inventory
kubectl logs -n demo deployment/go-catalog
```

## How Image Automation Works

When a new image is pushed to Docker Hub by the gitops-platform:

1. Flux `ImageRepository` detects the new tag (scans every 1 min)
2. Flux `ImagePolicy` selects it as the latest matching tag
3. Flux `ImageUpdateAutomation` updates the `image:` line in `kubernetes/deployment.yaml` in the GitHub repo
4. Flux `GitRepository` detects the new commit
5. Flux `Kustomization` applies the updated deployment to the cluster
6. Kubernetes rolls out the new pod automatically

Zero manual steps after the initial setup.
