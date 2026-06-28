# Testing the Demo — End to End Guide

This guide covers the full lifecycle: onboarding apps in the gitops-platform, building images through the CI pipeline, and Flux using those image tags to deploy to the cluster.

## Overview

```
Developer pushes code
        │
        ▼
gitops-platform CI Pipeline
  ├─ Clone → Secrets Scan → SAST → SCA
  ├─ Compile → Unit Tests
  ├─ Build Image (Kaniko) → Image Scan
  ├─ AI Security Analysis
  ├─ Human Gate ──── approve ────▶ Push image to Docker Hub
                                         │
                                         ▼
                                  Flux detects new tag
                                         │
                                         ▼
                                  Updates deployment.yaml in git
                                         │
                                         ▼
                                  Reconciles cluster → New pod
                                         │
                                         ▼
                                  Browser sees updated app
```

---

## Part 1 — Onboard the 3 Apps in gitops-platform

Open the gitops-platform UI and onboard each app using the settings below.

### App 1 — Go Products Catalog

| Field | Value |
|-------|-------|
| App name | `go` |
| Git URL | `https://github.com/k8secops/go` |
| Branch | `main` |
| Language | Go |
| Go version | `1.21` |
| Dockerfile | `Dockerfile` |
| Build context | `.` |
| Image name | `k8secops/go` |

### App 2 — Java Inventory Service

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
| Image name | `k8secops/java` |

> The Dockerfile copies `target/gitops-app-1.0.0.jar` — the compile task must run `mvn package` before the Docker build. Set this as the compile command during onboarding.

### App 3 — Node.js Frontend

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
| Image name | `k8secops/nodejs` |

---

## Part 2 — Configure Webhooks on GitHub

After onboarding each app, the platform shows a webhook URL and HMAC secret.

Go to each GitHub repo → **Settings → Webhooks → Add webhook**:

| Field | Value |
|-------|-------|
| Payload URL | `http://<platform-url>/api/v1/webhook/<app-name>` |
| Content type | `application/json` |
| Secret | *(from the platform UI)* |
| Events | Just the push event |

> If your platform is only accessible on `localhost`, expose it with ngrok:
> ```bash
> ngrok http 8080
> # Use the ngrok URL as the webhook payload URL
> ```

---

## Part 3 — Trigger the CI Pipeline

Push a commit to any of the 3 repos to trigger the pipeline automatically:

```bash
# Example — trigger go pipeline
cd ~/demo/go
git commit --allow-empty -m "trigger pipeline"
git push origin main
```

Or use the **Trigger** button in the gitops-platform UI.

### Pipeline stages

Watch the pipeline progress in the platform UI:

```
clone → secrets-scan → sast → sca → compile → unit-tests
     → build-image → image-scan → ai-analysis → human-gate → image-push
```

---

## Part 4 — Approve the Human Gate

Once the pipeline reaches the **Human Gate** stage:

1. Open the gitops-platform UI
2. Review the AI security analysis report (findings, risk grade, SBOM)
3. Click **Approve** to allow the image to be pushed to Docker Hub

After approval the platform pushes the image with this tag format:

```
index.docker.io/k8secops/<app>:<app>-main-<build-id>-<YYYYMMDD>-<HHMMSS>
```

Examples:
```
index.docker.io/k8secops/go:go-main-0000019f-20260628-063206
index.docker.io/k8secops/java:java-main-0000019f-20260628-063653
index.docker.io/k8secops/nodejs:nodejs-main-0000019f-20260628-063921
```

---

## Part 5 — Flux Picks Up the New Image

Flux scans Docker Hub every minute for new tags matching the pattern:

| App | Pattern |
|-----|---------|
| go | `^go-main-[a-f0-9]+-[0-9]{8}-[0-9]{6}$` |
| java | `^java-main-[a-f0-9]+-[0-9]{8}-[0-9]{6}$` |
| nodejs | `^nodejs-main-[a-f0-9]+-[0-9]{8}-[0-9]{6}$` |

When a new tag is detected:

1. **ImagePolicy** selects it as the latest (alphabetical order = chronological since tags include date+time)
2. **ImageUpdateAutomation** commits the updated image tag to `kubernetes/deployment.yaml` in the GitHub repo
3. **GitRepository** detects the new commit
4. **Kustomization** applies the updated deployment to the cluster
5. Kubernetes rolls out the new pod

Force an immediate check without waiting:

```bash
flux reconcile image repository demo-go
flux reconcile image repository demo-java
flux reconcile image repository demo-nodejs

flux get image policy
# LATEST IMAGE column shows the tag Flux selected
```

---

## Part 6 — Verify the Deployment

```bash
# Check all pods are running
kubectl get pods -n demo

# Check Flux applied the latest image
kubectl get deployment go-catalog -n demo \
  -o jsonpath='{.spec.template.spec.containers[0].image}'

# Check the git commit Flux made
# Go to: https://github.com/k8secops/go/commits/main
# Look for commit: "chore: update demo-go image to ..."
```

---

## Part 7 — Test the Application

### Access the dashboard

```bash
kubectl port-forward -n demo svc/nodejs-frontend 3000:3000
```

Open **http://localhost:3000**

You should see:
- Green health dots for all 3 services
- Product catalog cards (from Go)
- Inventory table (from Java)
- Orders table (from Java)

### Verify all 3 services are connected via Node.js

```bash
# All 3 services health
curl http://localhost:3000/api/services/health | jq

# Products from Go service
curl http://localhost:3000/api/catalog | jq

# Inventory from Java service
curl http://localhost:3000/api/inventory/products | jq

# Orders from Java service
curl http://localhost:3000/api/inventory/orders | jq
```

### Place a live order (writes to Java, visible in dashboard)

```bash
curl -X POST http://localhost:3000/api/inventory/orders \
  -H 'Content-Type: application/json' \
  -d '{
    "customerName": "Demo User",
    "customerEmail": "demo@test.com",
    "items": [{"productId": 1, "quantity": 2}]
  }'
```

Refresh the dashboard — the new order appears in the orders table.

---

## Flux Status Commands

```bash
# Overall status
flux get all -n flux-system

# Image scanning status
flux get image repository
flux get image policy

# Deployment reconciliation status
flux get kustomization

# Force full reconcile for one app
flux reconcile source git demo-java
flux reconcile image repository demo-java
flux reconcile image update demo-java
flux reconcile kustomization demo-java

# View logs for a pod
kubectl logs -n demo deployment/nodejs-frontend
kubectl logs -n demo deployment/java-inventory
kubectl logs -n demo deployment/go-catalog
```
