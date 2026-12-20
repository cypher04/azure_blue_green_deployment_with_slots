# Traffic Flow

This document covers how a request reaches the application, how the application gets its secrets and reaches the database, and what changes when the slots swap. All values come from the `dev` configuration (`project_name = "bluegreen"`, `environment = "dev"`).

## Ingress

All user traffic enters through one front door: the Application Gateway behind the static public IP.

```
                ┌──────────────────────────────┐
                │            Client            │
                └──────────────┬───────────────┘
                               │
         http://bluegreen-dns-dev-<hex>.<region>.cloudapp.azure.com
                               │
                ┌──────────────▼───────────────┐
                │  Static public IP            │
                │  bluegreen-pip-dev           │
                └──────────────┬───────────────┘
                               │
                ┌──────────────▼───────────────┐
                │  Application Gateway WAF_v2  │
                │  bluegreen-appgw-dev         │
                │  WAF policy (Prevention)     │
                └──────────────┬───────────────┘
                               │  HTTP:80, Host = production hostname
                ┌──────────────▼───────────────┐
                │  Private endpoint            │
                │  bluegreen-pe-webapp-dev     │
                │  (web subnet)                │
                └──────────────┬───────────────┘
                               │
                ┌──────────────▼───────────────┐
                │  bluegreen-webapp-prod-dev   │
                │  production slot             │
                └──────────────────────────────┘
```

## Request path through the Application Gateway

```
1. Client → http://bluegreen-dns-dev-<hex>.<region>.cloudapp.azure.com/
              │
2. Static public IP → frontend IP configuration "appgw-frontend-ip"
              │
3. Listener "appgw-http-listener", HTTP, port 80
              │
4. WAF policy bluegreen-wafpolicy-dev, Prevention mode
     • Custom Rule1 (priority 1): block source IPs in 192.168.1.0/24, 10.0.0.0/24
     • Custom Rule2 (priority 2): block source IPs in 192.168.1.0/24
                                  when the User-Agent contains "Windows"
     • OWASP 3.2 managed rules (920300 → Log, 920440 → Block)
     • Exclusions: header x-company-secret-header, cookies ending in too-tasty
     • Request body inspected: 128 KB max body, 100 MB max upload
              │
5. Routing rule "appgw-routing-rule" (Basic, priority 9)
              │
6. Gateway instances in bluegreen-subnet-appgw-dev (10.0.4.0/24),
   autoscaling from 1 to 5
              │
7. Backend HTTP settings "appgw-backend-http-settings"
     HTTP:80, cookie affinity disabled,
     Host header = backend address (the production hostname)
              │
8. Health probe "appgw-health-probe" keeps only healthy backends in rotation
     HTTP GET /health, host from the backend HTTP settings,
     every 30 s, 30 s timeout, unhealthy after 3 failures
              │
9. Backend pool "appgw-backend-pool"
     bluegreen-webapp-prod-dev.azurewebsites.net
              │
10. DNS inside the VNet: privatelink.azurewebsites.net
    → private endpoint address in the web subnet (10.0.1.0/24)
              │
11. Production web app → Node process listening on port 3000 (WEBSITES_PORT)
```

The probe and the forwarded requests both carry the app's own hostname, which App Service uses to route the request to the right site.

## Network security groups

| Subnet | NSG | Rules |
|---|---|---|
| `web` 10.0.1.0/24 | `bluegreen-nsg-dev-web` | Inbound TCP/443 from any. Inbound TCP/65200–65535 from `GatewayManager` |
| `app` 10.0.2.0/24 | `bluegreen-app-nsg-dev` | Inbound TCP/443 from any. Outbound TCP/443 to any |
| `database` 10.0.3.0/24 | `bluegreen-nsg-dev-data` | Inbound TCP/1433 from the `app` subnet (10.0.2.0/24) |

## Application to Key Vault (secret resolution)

`DATABASE_URL` is stored in the app settings as a Key Vault reference, not as a connection string. App Service resolves it before the app starts.

```
Production app / blue slot
  DATABASE_URL = @Microsoft.KeyVault(SecretUri=<vault-uri>secrets/database-url)
              │
  App Service authenticates as key_vault_reference_identity_id
  → bluegreen-identity-dev (user-assigned)
              │
  vnet_route_all_enabled → the request leaves through the app subnet
              │
  DNS: privatelink.vaultcore.azure.net (linked to the VNet)
  → private endpoint bluegreen-pe-keyvault-dev in the database subnet
              │
  Key Vault RBAC: Key Vault Secrets User on the vault → read allowed
              │
  The secret value is injected into the process as DATABASE_URL
```

## Application to database

```
Production app / blue slot
  (both integrated into bluegreen-subnet-app-dev, 10.0.2.0/24)
  vnet_route_all_enabled → all outbound traffic goes through the VNet
              │
  app/db.js parses DATABASE_URL into server, database, user, password
  encrypt: true, trustServerCertificate: false
              │
  DNS lookup for bluegreen-mssqlsrv-dev.database.windows.net
              │
  privatelink.database.windows.net (linked to the VNet)
  → private endpoint address in 10.0.3.0/24
              │
  TCP/1433 from the app subnet
              │
  bluegreen-nsg-dev-data: Allow-https-Inbound-data admits TCP/1433 from 10.0.2.0/24
              │
  Private endpoint bluegreen-pe-sql-dev (sub-resource sqlServer)
              │
  bluegreen-mssqlsrv-dev (public network access disabled)
  → bluegreen-mssqldb-dev (S0, 10 GB)
```

[app/db.js](app/db.js) keeps one `mssql` connection pool per instance: up to 10 connections and a 30-second idle timeout, created on first use and reused afterwards.

## Terraform to Key Vault

When Terraform writes the secrets, it reaches the vault's public endpoint from the operator's machine:

```
Machine running Terraform (public IP = var.ip)
              │
  Key Vault firewall: default Deny, ip_rules = [var.ip], bypass AzureServices
              │
  RBAC: Key Vault Secrets Officer for the Terraform identity
  (time_sleep waits 60 s after the role assignment)
              │
  Writes mssql-server-name, mssql-database-name,
         mssql-database-username, mssql-database-password, database-url
```

## Application routes

| Request | Handler | Database interaction |
|---|---|---|
| `GET /` | [app/server.js](app/server.js) | `SELECT 1 AS connected`. Renders `index.ejs` with `Connected` or `Disconnected` |
| `GET /health` | [app/server.js](app/server.js) | `SELECT 1`. Returns `200` healthy or `503` unhealthy |
| `GET /api/items` | [app/routes/items.js](app/routes/items.js) | `SELECT * FROM items ORDER BY created_at DESC` |
| `GET /api/items/:id` | [app/routes/items.js](app/routes/items.js) | Parameterised `SELECT` by id |
| `POST /api/items` | [app/routes/items.js](app/routes/items.js) | `INSERT … OUTPUT INSERTED.*` |
| `PUT /api/items/:id` | [app/routes/items.js](app/routes/items.js) | `UPDATE`, then `SELECT` the updated row |
| `DELETE /api/items/:id` | [app/routes/items.js](app/routes/items.js) | `DELETE` by id |

On startup the app runs `CREATE TABLE items` guarded by an `IF NOT EXISTS` check.

## Health checks

Two health checks use the app's `/health` endpoint, which also tests the database connection:

| Check | Configured in | Behaviour |
|---|---|---|
| App Service health check | `site_config.health_check_path = "/health"` on production and the blue slot | App Service pings each instance and replaces an instance that stays unhealthy for 10 minutes |
| Application Gateway probe | `appgw-health-probe` | Every 30 s. The backend is taken out of rotation after 3 failures |

## Managed identity

```
bluegreen-identity-dev (user-assigned)
  │
  ├─ identity of bluegreen-webapp-prod-dev and its blue slot,
  │    and their key_vault_reference_identity_id
  │
  ├─ identity of bluegreen-appgw-dev
  │
  ├─ Key Vault Secrets User   scope: Key Vault
  │    → reads database-url at runtime
  │
  └─ Contributor              scope: SQL Server
```

## Slot swap

The production app and its blue slot share the plan `bluegreen-asp-dev`, and each has its own hostname:

| Site | Hostname |
|---|---|
| Production | `bluegreen-webapp-prod-dev.azurewebsites.net` |
| Blue slot | `bluegreen-webapp-prod-dev-bluegreen-webapp-staging-dev.azurewebsites.net` |

```
Before the swap
   Production  ── v1.0  ◄── Application Gateway backend pool
   Blue        ── v2.0      new release, checked on the slot hostname

Swap blue ⇄ production
   Production  ── v2.0  ◄── Application Gateway now serves v2.0
   Blue        ── v1.0      previous release, ready to swap back

Roll back: swap again
   Production  ── v1.0
   Blue        ── v2.0
```

A swap exchanges the code and settings behind the two hostnames. The hostnames don't change, so the Application Gateway backend pool doesn't need updating: it keeps pointing at the production hostname and serves whatever is in production.

What moves and what stays:

| Setting | On swap |
|---|---|
| `SLOT_NAME` | Stays with the slot (sticky). Production is always `prod`, the slot is always `blue` |
| `DATABASE_URL`, `WEBSITES_PORT`, `SCM_DO_BUILD_DURING_DEPLOYMENT`, `WEBSITES_ENABLE_APP_SERVICE_STORAGE` | Move with the code. Both sites have the same values, so both use `bluegreen-mssqldb-dev` |

Swap command:

```bash
az webapp deployment slot swap \
  --resource-group bluegreen-rg-dev \
  --name bluegreen-webapp-prod-dev \
  --slot bluegreen-webapp-staging-dev \
  --target-slot production
```

## Deployment traffic

```
Local machine / CI
      │  az webapp deploy --src-path app.zip --type zip
      │    --slot bluegreen-webapp-staging-dev
      ▼
Kudu / SCM endpoint of the blue slot
      │  SCM_DO_BUILD_DURING_DEPLOYMENT=true → Oryx runs npm install
      ▼
Blue slot restarts, resolves DATABASE_URL from Key Vault, listens on port 3000
      │  check https://<blue slot hostname>/health
      ▼
Swap into production
```
