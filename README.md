# k8secops Demo — GitOps Platform Testing Guide

This is the **starting point** for testing the [gitops-platform](https://github.com/k8secops/gitops-platform) — a one-command Kubernetes CI system that builds, scans, signs, and pushes container images through a 30+ tool security pipeline.

You can test the platform in two ways:

| | Path |
|--|------|
| **A** | Use our ready-made demo apps (Go + Java + Node.js) |
| **B** | Bring your own application |

---

## Repository Overview

This demo uses 5 repositories working together:

### 1. [`k8secops/go`](https://github.com/k8secops/go) — Products Catalog Service
- **Language:** Go 1.21 (stdlib only, no external deps)
- **What it does:** Serves a product catalog over HTTP — `GET /products`, `GET /health`
- **Port:** 8081 (ClusterIP — internal only)
- **Tests:** 3 unit tests using `net/http/httptest`
- **Kubernetes manifests:** `kubernetes/` folder inside the repo

### 2. [`k8secops/java`](https://github.com/k8secops/java) — Inventory & Orders Service
- **Language:** Java 17 / Spring Boot 3.2
- **What it does:** Full inventory management — Products CRUD + Orders API backed by H2 in-memory DB, seeded with 8 products on startup
- **Port:** 8080 (ClusterIP — internal only)
- **Health:** `/actuator/health`
- **Tests:** Service and controller unit tests with Spring Boot Test
- **Kubernetes manifests:** `kubernetes/` folder inside the repo

### 3. [`k8secops/nodejs`](https://github.com/k8secops/nodejs) — Frontend Dashboard
- **Language:** Node.js 20 / Express
- **What it does:** Serves the browser dashboard, proxies API calls to Go and Java services
- **Port:** 3000 (NodePort 30090 — browser accessible)
- **Tests:** 8 Jest tests covering all routes
- **Kubernetes manifests:** `kubernetes/` folder inside the repo

### 4. [`k8secops/k8secops_demo`](https://github.com/k8secops/k8secops_demo) — This Repo (Starting Point)
- **What it does:** Install script, all documentation, and Flux CD configuration
- **`install.sh`** — one-command setup that installs Flux and deploys all 3 apps
- **`flux/`** — all Flux YAML resources (GitRepository, Kustomization, ImageRepository, ImagePolicy, ImageUpdateAutomation) for all 3 apps

---

## How the 3 Apps Work Together

```
Browser
   │
   ▼
Node.js Frontend  (NodePort :30090)
   │
   ├──▶ GET /api/catalog          ──▶ Go Service :8081  (/products)
   │
   ├──▶ GET /api/inventory/products ──▶ Java Service :8080 (/api/v1/products)
   ├──▶ GET /api/inventory/orders   ──▶ Java Service :8080 (/api/v1/orders)
   └──▶ POST /api/inventory/orders  ──▶ Java Service :8080 (/api/v1/orders)
```

The Node.js frontend aggregates health from all 3 services and renders a live dashboard. All services run in the `demo` namespace.

---

## How the GitOps Pipeline Works

```
git push
   │
   ▼
gitops-platform receives webhook
   │
   ├─ Clone repository
   ├─ Secrets scan      (Gitleaks, TruffleHog)
   ├─ SAST              (Semgrep, Bearer, SonarQube)
   ├─ SCA               (OSV, OWASP Dependency Check)
   ├─ Compile + Tests   (language-specific)
   ├─ Build image       (Kaniko — no Docker daemon needed)
   ├─ Image scan        (Trivy, Grype, Syft SBOM, ClamAV)
   ├─ AI Analysis       (Claude/GPT-4o — risk grade A-F, findings, recommendations)
   ├─ Human Gate        ◀── you review and approve/reject here
   └─ Push image ──────▶ Docker Hub
                              │
                              ▼
                         Flux detects new tag (every 1 min)
                              │
                         Flux commits updated image tag to git
                              │
                         Flux reconciles cluster
                              │
                         New pod rolls out automatically
```

### Image tag format

Every image the platform pushes follows this format:

```
index.docker.io/<registry-user>/<app>:<app>-<branch>-<build-id>-<YYYYMMDD>-<HHMMSS>
```

Example:
```
index.docker.io/k8secops/java:java-main-0000019f-20260628-063653
```

Flux ImagePolicy matches this pattern and always selects the most recent build using alphabetical order (ISO timestamp = lexicographic = chronological).

---

## Prerequisites

- Kubernetes cluster (Kind, k3s, EKS, GKE, AKS — any)
- `kubectl` configured and pointing to your cluster
- `git` installed
- GitHub Personal Access Token — `repo` scope (read + write)
  - Create at: https://github.com/settings/tokens
- Docker Hub Access Token — `read` scope
  - Create at: https://hub.docker.com/settings/security

---

## Path A — Test with Demo Apps

Use our pre-built Go + Java + Node.js apps to see the full pipeline in action.

### Step 1 — Clone this repo

```bash
git clone https://github.com/k8secops/k8secops_demo.git
cd k8secops_demo
chmod +x install.sh
```

### Step 2 — Onboard each app in the gitops-platform UI

Open the platform UI and onboard 3 apps with these settings:

**Go Products Catalog**

| Field | Value |
|-------|-------|
| App name | `go` |
| Git URL | `https://github.com/k8secops/go` |
| Branch | `main` |
| Language | Go |
| Go version | `1.21` |
| Dockerfile | `Dockerfile` |
| Build context | `.` |
| Image name | `<your-dockerhub-username>/go` |

**Java Inventory Service**

| Field | Value |
|-------|-------|
| App name | `java` |
| Git URL | `https://github.com/k8secops/java` |
| Branch | `main` |
| Language | Java |
| Java version | `17` |
| Dockerfile | `Dockerfile` |
| Build context | `.` |
| Compile command | `mvn package -DskipTests` |
| Image name | `<your-dockerhub-username>/java` |

**Node.js Frontend**

| Field | Value |
|-------|-------|
| App name | `nodejs` |
| Git URL | `https://github.com/k8secops/nodejs` |
| Branch | `main` |
| Language | Node.js |
| Node version | `20` |
| Dockerfile | `Dockerfile` |
| Build context | `.` |
| Compile command | `npm install` |
| Image name | `<your-dockerhub-username>/nodejs` |

### Step 3 — Set up webhooks

After onboarding each app, the platform shows you a webhook URL and HMAC secret.

For each of the 3 GitHub repos go to **Settings → Webhooks → Add webhook**:

```
Payload URL:  http://<your-platform-url>/api/v1/webhook/<app-name>
Content type: application/json
Secret:       <from the platform UI>
Events:       Just the push event
```

> **Running locally?** Use ngrok to expose the platform:
> ```bash
> ngrok http 8080
> # Use the ngrok HTTPS URL as the webhook payload URL
> ```

### Step 4 — Trigger the pipelines

Push a commit to each repo or click **Trigger** in the platform UI:

```bash
# Trigger all 3 pipelines at once
for repo in go java nodejs; do
  git clone https://github.com/k8secops/$repo /tmp/k8secops-$repo
  cd /tmp/k8secops-$repo
  git commit --allow-empty -m "trigger pipeline"
  git push origin main
  cd -
done
```

### Step 5 — Approve the human gate

In the platform UI, for each pipeline run:
1. Wait for the pipeline to reach the **Human Gate** stage
2. Review the AI security report (risk grade, findings, SBOM)
3. Click **Approve**

The platform then pushes the image to Docker Hub with the tag format shown above.

### Step 6 — Install Flux and deploy

Run the install script — it installs Flux, creates secrets, and applies all Flux resources:

```bash
./install.sh
```

When prompted, enter:
- Your **GitHub PAT** (needs `repo` scope for Flux to push image tag commits back to git)
- Your **Docker Hub token** (needs `read` scope for Flux to scan for new tags)

### Step 7 — Access the dashboard

```bash
kubectl port-forward -n demo svc/nodejs-frontend 3000:3000
```

Open **http://localhost:3000**

You should see:
- Green health dots for Go, Java, and Node.js
- Product catalog cards from the Go service
- Inventory table from the Java service
- Orders table from the Java service
- **Place Demo Order** button — click it to create a live order

---

## Path B — Use Your Own Application

### Step 1 — Onboard your app

Open the platform UI → **Onboard App** and fill in your:
- Git repository URL
- Branch
- Language and version
- Dockerfile path
- Image registry and name

### Step 2 — Set up a webhook on your repo

`GitHub / GitLab / Bitbucket → Settings → Webhooks`

```
Payload URL:  http://<platform-url>/api/v1/webhook/<your-app-name>
Content type: application/json
Secret:       <from the platform UI>
```

### Step 3 — Push code to trigger the pipeline

Any push to your configured branch triggers the pipeline automatically.

### Step 4 — Approve the human gate and push the image

Review the AI security analysis in the platform UI and approve. Your image is pushed to your registry.

### Step 5 — Deploy with Flux

Add a `kubernetes/` folder to your repo with a `deployment.yaml` that includes the `$imagepolicy` marker:

```yaml
image: <your-registry>/<your-app>:<initial-tag> # {"$imagepolicy": "flux-system:<your-app>"}
```

Then create Flux resources pointing to your repo and registry (use the files in `flux/` as a reference).

---

## Flux Resources Explained

All files live in [`flux/`](flux/):

| Resource | File | What it does |
|----------|------|-------------|
| `GitRepository` | `gitrepository-*.yaml` | Clones the app repo every 1 minute |
| `Kustomization` | `kustomization-*.yaml` | Applies manifests from `kubernetes/` folder |
| `ImageRepository` | `imagerepository-*.yaml` | Scans Docker Hub for new tags every 1 minute |
| `ImagePolicy` | `imagepolicy-*.yaml` | Selects the latest tag matching the platform tag pattern |
| `ImageUpdateAutomation` | `imageupdateautomation-*.yaml` | Commits updated image tag back to GitHub, triggers reconcile |

### What happens on every new build

```
New image pushed to Docker Hub
          │
          ▼  (within 1 minute)
ImageRepository scans and finds new tag
          │
          ▼
ImagePolicy selects it as latest
          │
          ▼
ImageUpdateAutomation commits to GitHub:
  "chore: update demo-java image to k8secops/java:java-main-..."
          │
          ▼  (within 1 minute)
GitRepository detects new commit
          │
          ▼
Kustomization applies updated deployment.yaml
          │
          ▼
Kubernetes rolls out new pod — zero manual steps
```

---

## Useful Commands

```bash
# Check all Flux resources and their status
flux get all -n flux-system

# Check running pods
kubectl get pods -n demo

# Force reconcile one app end to end
flux reconcile source git demo-java
flux reconcile image repository demo-java
flux reconcile image update demo-java
flux reconcile kustomization demo-java

# Check what image is currently deployed
kubectl get deployment java-inventory -n demo \
  -o jsonpath='{.spec.template.spec.containers[0].image}'

# View app logs
kubectl logs -n demo deployment/go-catalog
kubectl logs -n demo deployment/java-inventory
kubectl logs -n demo deployment/nodejs-frontend

# Test services directly (with port-forward active)
curl http://localhost:3000/api/services/health
curl http://localhost:3000/api/catalog
curl http://localhost:3000/api/inventory/products
curl http://localhost:3000/api/inventory/orders

# Place a test order
curl -X POST http://localhost:3000/api/inventory/orders \
  -H 'Content-Type: application/json' \
  -d '{"customerName":"Test User","customerEmail":"test@demo.com","items":[{"productId":1,"quantity":1}]}'
```

---

## Troubleshooting

**Pod in ImagePullBackOff**
```bash
kubectl describe pod -n demo <pod-name> | grep -A5 Events
# Check the image tag — update deployment.yaml with the correct tag from Docker Hub
```

**ImageRepository not scanning**
```bash
flux get image repository
# If secret error: recreate as docker-registry type (not generic)
kubectl delete secret dockerhub-credentials -n flux-system
kubectl create secret docker-registry dockerhub-credentials \
  --docker-server=index.docker.io \
  --docker-username=<username> \
  --docker-password=<token> \
  -n flux-system
```

**Kustomization failing**
```bash
flux get kustomization
# Read the MESSAGE column for the exact error
flux logs --kind=Kustomization --name=demo-java -n flux-system
```

**NodePort conflict**
```bash
# If port 30090 is taken, edit nodejs/kubernetes/service.yaml
# Change nodePort to any free port between 30000-32767
```

---

## Detailed Testing Guide

See [TESTING.md](TESTING.md) for the full step-by-step walkthrough including onboarding screenshots, pipeline stage explanations, and Flux automation verification.
