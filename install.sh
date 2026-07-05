#!/usr/bin/env bash
set -euo pipefail

# ── Colours ──────────────────────────────────────────────────────────────────
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
die()     { echo -e "${RED}[ERROR]${NC} $*"; exit 1; }

echo ""
echo -e "${BLUE}╔══════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   GitOps Demo — Flux Installation Script    ║${NC}"
echo -e "${BLUE}║   Deploys: Go · Java · Node.js · java2      ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════╝${NC}"
echo ""

# ── 1. Prerequisites ──────────────────────────────────────────────────────────
info "Checking prerequisites..."

command -v kubectl >/dev/null 2>&1 || die "kubectl not found. Install kubectl first."
kubectl cluster-info >/dev/null 2>&1   || die "Cannot connect to Kubernetes cluster. Check your kubeconfig."
success "kubectl connected to cluster"

# ── 2. Flux CLI ───────────────────────────────────────────────────────────────
if ! command -v flux >/dev/null 2>&1; then
  info "Installing Flux CLI v2.4.0..."
  curl -s https://fluxcd.io/install.sh | sudo FLUX_VERSION=2.4.0 bash
  success "Flux CLI installed"
else
  success "Flux CLI already installed ($(flux version --client 2>/dev/null | head -1))"
fi

# ── 3. Check Kubernetes version compatibility ─────────────────────────────────
info "Checking cluster prerequisites..."
flux check --pre || warn "Some pre-checks failed — continuing anyway"

# ── 4. Install Flux controllers ───────────────────────────────────────────────
info "Installing Flux controllers (including image automation)..."
flux install \
  --components-extra=image-reflector-controller,image-automation-controller \
  --timeout=3m
success "Flux controllers installed"

# ── 5. Collect credentials ───────────────────────────────────────────────────
echo ""
echo -e "${YELLOW}You need two tokens to continue:${NC}"
echo "  1. GitHub Personal Access Token (PAT) — repo read+write scope"
echo "     Create at: https://github.com/settings/tokens"
echo "  2. Docker Hub Access Token — read scope"
echo "     Create at: https://hub.docker.com/settings/security"
echo ""

read -rsp "$(echo -e "${BLUE}Enter GitHub PAT:${NC} ")" GITHUB_PAT; echo ""
[ -z "$GITHUB_PAT" ] && die "GitHub PAT cannot be empty"

read -rsp "$(echo -e "${BLUE}Enter Docker Hub Token:${NC} ")" DOCKERHUB_TOKEN; echo ""
[ -z "$DOCKERHUB_TOKEN" ] && die "Docker Hub token cannot be empty"

# ── 6. Create secrets ─────────────────────────────────────────────────────────
info "Creating GitHub credentials secret..."
kubectl create secret generic github-credentials \
  --from-literal=username=k8secops \
  --from-literal=password="${GITHUB_PAT}" \
  -n flux-system \
  --dry-run=client -o yaml | kubectl apply -f -
success "GitHub credentials secret created"

info "Creating Docker Hub credentials secret..."
kubectl create secret docker-registry dockerhub-credentials \
  --docker-server=index.docker.io \
  --docker-username=k8secops \
  --docker-password="${DOCKERHUB_TOKEN}" \
  -n flux-system \
  --dry-run=client -o yaml | kubectl apply -f -
success "Docker Hub credentials secret created"

# ── 7. Apply Flux resources ───────────────────────────────────────────────────
info "Applying Flux GitRepositories, Kustomizations, ImageRepositories, ImagePolicies and ImageUpdateAutomations..."
kubectl apply -k ./flux/
success "Flux resources applied"

# ── 8. Wait for GitRepositories to be ready ───────────────────────────────────
info "Waiting for GitRepositories to sync (up to 2 minutes)..."
for repo in demo-go demo-java demo-java2 demo-nodejs; do
  flux reconcile source git "$repo" --timeout=2m || warn "Timeout waiting for $repo"
done

# ── 9. Reconcile image repositories ──────────────────────────────────────────
info "Scanning Docker Hub for latest images..."
for repo in demo-go demo-java demo-java2 demo-nodejs; do
  flux reconcile image repository "$repo" || warn "Could not reconcile image repository $repo"
done

# ── 10. Reconcile kustomizations ─────────────────────────────────────────────
info "Reconciling app deployments..."
for ks in demo-go demo-java demo-java2 demo-nodejs; do
  flux reconcile kustomization "$ks" --timeout=3m || warn "Timeout reconciling $ks"
done

# ── 11. Status ────────────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}══════════════════════════════════════════════${NC}"
echo -e "${GREEN}  Installation complete!${NC}"
echo -e "${GREEN}══════════════════════════════════════════════${NC}"
echo ""
info "Flux status:"
flux get all -n flux-system
echo ""
info "App pods:"
kubectl get pods -n demo
echo ""
echo -e "${YELLOW}Access the dashboard:${NC}"
echo "  kubectl port-forward -n demo svc/nodejs-frontend 3000:3000"
echo "  Then open: http://localhost:3000"
echo ""
echo -e "${YELLOW}Or if running on a server:${NC}"
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[0].address}' 2>/dev/null || echo "<node-ip>")
echo "  http://${NODE_IP}:30090"
echo ""
echo -e "${YELLOW}Secret propagation bonus demo (java2):${NC}"
echo "  kubectl port-forward -n demo svc/java2 8080:8080"
echo "  curl http://localhost:8080/"
echo ""
