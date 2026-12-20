# Architecture

Every resource described here is defined in [env/dev/main.tf](env/dev/main.tf) or in one of the six modules it calls. Names use the `dev` values: `project_name = "bluegreen"`, `environment = "dev"`.

## Topology

```
                              Internet
                                  │
              bluegreen-dns-dev-<hex>.<region>.cloudapp.azure.com
                         (static public IP)
                                  │
 ┌────────────────────────────────┼─────────────────────────────────────┐
 │  VNet  bluegreen-vnet-dev  10.0.0.0/16                               │
 │                                │                                     │
 │  appgw subnet 10.0.4.0/24      ▼                                     │
 │     Application Gateway WAF_v2  bluegreen-appgw-dev  (autoscale 1–5) │
 │     listener HTTP:80 → WAF policy (Prevention) → backend HTTP:80     │
 │                                │                                     │
 │  web subnet 10.0.1.0/24        ▼         [NSG bluegreen-nsg-dev-web] │
 │     Private endpoint  bluegreen-pe-webapp-dev  (sites)               │
 │                                │                                     │
 │                                ▼                                     │
 │     App Service Plan  bluegreen-asp-dev  (Linux, S1, 2 workers)      │
 │       ├─ bluegreen-webapp-prod-dev        production  SLOT_NAME=prod │
 │       └─ bluegreen-webapp-staging-dev     blue slot   SLOT_NAME=blue │
 │                                │                                     │
 │  app subnet 10.0.2.0/24        │  VNet integration (outbound)        │
 │     delegation: Microsoft.Web/serverFarms                            │
 │     service endpoints: Microsoft.KeyVault, Microsoft.Sql             │
 │     production and blue slot integrated   [NSG bluegreen-app-nsg-dev]│
 │                                │                                     │
 │  database subnet 10.0.3.0/24   ▼         [NSG bluegreen-nsg-dev-data]│
 │     Private endpoint  bluegreen-pe-sql-dev       (sqlServer)         │
 │     Private endpoint  bluegreen-pe-keyvault-dev  (vault)             │
 └──────────────────────────────────────────────────────────────────────┘

  Private DNS zones linked to the VNet
    privatelink.azurewebsites.net     ← bluegreen-dns-link-webapp-dev
    privatelink.database.windows.net  ← bluegreen-dns-link-sql-dev
    privatelink.vaultcore.azure.net   ← bluegreen-dns-link-keyvault-dev

  Platform resources
    bluegreen-mssqlsrv-dev / bluegreen-mssqldb-dev   (S0, 10 GB, private only)
    bluegreen-dev-<suffix>                           (Key Vault, RBAC)
    bluegreen-identity-dev                           (user-assigned identity)
    bluegreen-loganalytics-dev + bluegreen-appinsights-dev
```

## Root module

[env/dev/main.tf](env/dev/main.tf) creates the shared resources, calls the modules and adds the private networking layer.

| Resource | Detail |
|---|---|
| `azurerm_resource_group.name` | `bluegreen-rg-dev` in `var.location` |
| `azurerm_user_assigned_identity.uai` | `bluegreen-identity-dev`. Its ID, principal ID and tenant ID are passed to `compute`, `security` and `appgw` |

### Private endpoints and DNS

| Endpoint | Subnet | Target | Sub-resource | Private DNS zone |
|---|---|---|---|---|
| `bluegreen-pe-webapp-dev` | `web` | Production web app | `sites` | `privatelink.azurewebsites.net` |
| `bluegreen-pe-sql-dev` | `database` | SQL Server | `sqlServer` | `privatelink.database.windows.net` |
| `bluegreen-pe-keyvault-dev` | `database` | Key Vault | `vault` | `privatelink.vaultcore.azure.net` |

Each endpoint registers its address in its zone through a `private_dns_zone_group`. Each zone is linked to `bluegreen-vnet-dev`, so names resolved inside the VNet return the private endpoint addresses.

### Module wiring

```
resource group ─────────────► every module
user-assigned identity ─────► compute, security, appgw

networking ─► subnet_ids (map), public_ip_id, vnet_id
     ├──► compute    subnet IDs: web, app, database
     ├──► security   subnet IDs: web, app, database, appgw
     ├──► database   subnet IDs: web, app, database
     ├──► appgw      subnet_ids map, public_ip_id
     └──► root       vnet_id for the DNS zone links

security ─► compute   keyvault_name, keyvault_id, key_vault_uri
security ─► database  generated SQL admin username and password
database ─► security  server_name, database_name, server_id
database ─► compute   server_name, database_name, server_id, database_id
compute  ─► appgw     fqdn (production default hostname)
compute  ─► root      webapp_id for the web app private endpoint

monitoring takes only name, location, environment and resource group
```

## Networking module

[modules/networking/main.tf](modules/networking/main.tf)

| Resource | Configuration |
|---|---|
| `random_id.server` | 4 bytes. Provides the public IP DNS label suffix |
| `azurerm_virtual_network.vnet` | `bluegreen-vnet-dev`, `10.0.0.0/16` |
| `azurerm_subnet.web` | `bluegreen-subnet-web-dev`, `10.0.1.0/24`. Holds the web app private endpoint |
| `azurerm_subnet.appgw` | `bluegreen-subnet-appgw-dev`, `10.0.4.0/24`. Dedicated to the Application Gateway |
| `azurerm_subnet.app` | `bluegreen-subnet-app-dev`, `10.0.2.0/24`. Delegated to `Microsoft.Web/serverFarms`. Service endpoints `Microsoft.KeyVault` and `Microsoft.Sql` |
| `azurerm_subnet.database` | `bluegreen-subnet-database-dev`, `10.0.3.0/24`. Holds the SQL and Key Vault private endpoints |
| `azurerm_public_ip.pip` | `bluegreen-pip-dev`, static, DNS label `bluegreen-dns-dev-<hex>` |

Outputs: `subnet_ids` (map keyed `web`, `app`, `database`, `appgw`), `public_ip_id`, `public_ip`, `vnet_id`.

## Compute module

[modules/compute/main.tf](modules/compute/main.tf)

| Resource | Configuration |
|---|---|
| `azurerm_service_plan.serveplan` | `bluegreen-asp-dev`, Linux, `S1`, 2 workers, per-site scaling enabled |
| `azurerm_linux_web_app.webapp-prod` | `bluegreen-webapp-prod-dev`, the production site |
| `azurerm_linux_web_app_slot.blue` | `bluegreen-webapp-staging-dev`, the blue slot of the production app |
| `azurerm_app_service_virtual_network_swift_connection.asvnet-conn-webapp` | Production app → `app` subnet |
| `azurerm_app_service_slot_virtual_network_swift_connection.asvnet-conn-blue` | Blue slot → `app` subnet |

The production app and the blue slot share the same configuration:

| Setting | Value |
|---|---|
| Runtime | Node `24-lts` |
| Identity | `UserAssigned`, `bluegreen-identity-dev` |
| `key_vault_reference_identity_id` | `bluegreen-identity-dev`, used to resolve Key Vault references |
| Health check | `/health`, unhealthy instances evicted after 10 minutes |
| `always_on` | `true` |
| `vnet_route_all_enabled` | `true`, so all outbound traffic goes through the VNet |

App settings:

| Setting | Production | Blue slot |
|---|---|---|
| `SLOT_NAME` | `prod` | `blue` |
| `DATABASE_URL` | `@Microsoft.KeyVault(SecretUri=<vault-uri>secrets/database-url)` | same |
| `WEBSITES_PORT` | `3000` | `3000` |
| `SCM_DO_BUILD_DURING_DEPLOYMENT` | `true` | `true` |
| `WEBSITES_ENABLE_APP_SERVICE_STORAGE` | `true` | `true` |

`sticky_settings` marks `SLOT_NAME` as a slot setting, so it stays with its slot when the slots swap. All other settings move with the code.

Outputs: `service_plan_id`, `app_service_id`, `webapp_id`, `fqdn` (the production app's default hostname), `webapp_tenant_id`, `webapp_principal_id`, `blue_slot_id`.

## Application Gateway module

[modules/appgw/main.tf](modules/appgw/main.tf)

### Application Gateway: `bluegreen-appgw-dev`

| Setting | Value |
|---|---|
| SKU / tier | `WAF_v2` / `WAF_v2` |
| Identity | `UserAssigned`, `bluegreen-identity-dev` |
| Autoscale | min 1, max 5 |
| Gateway IP configuration | `appgw` subnet |
| Frontend | static public IP, port 80 |
| Listener | `appgw-http-listener`, HTTP |
| Routing rule | `appgw-routing-rule`, `Basic`, priority 9 |
| Backend pool | `appgw-backend-pool`, `fqdns = [production default hostname]` |
| Backend HTTP settings | Port 80, HTTP, cookie affinity disabled, `pick_host_name_from_backend_address = true` |
| Health probe | `appgw-health-probe`, HTTP `GET /health`, host name taken from the backend HTTP settings, interval 30 s, timeout 30 s, unhealthy threshold 3 |
| Firewall policy | `bluegreen-wafpolicy-dev` |

### WAF policy: `bluegreen-wafpolicy-dev`

Policy settings: enabled, `Prevention` mode, request body inspection on, 100 MB file upload limit, 128 KB maximum request body.

Custom rules:

| Rule | Priority | Match | Action |
|---|---|---|---|
| `Rule1` | 1 | `RemoteAddr` IPMatch `192.168.1.0/24`, `10.0.0.0/24` | Block |
| `Rule2` | 2 | `RemoteAddr` IPMatch `192.168.1.0/24` **and** `RequestHeaders:UserAgent` contains `Windows` | Block |

Managed rules: OWASP 3.2, with a `REQUEST-920-PROTOCOL-ENFORCEMENT` override that sets rule `920300` to `Log` and rule `920440` to `Block`. Exclusions: request header name `x-company-secret-header` (Equals) and request cookie names ending in `too-tasty`.

Outputs: `app_gateway_id`, `firewall_id`.

## Security module

[modules/security/main.tf](modules/security/main.tf)

### Network Security Groups

| Terraform name | Resource name | Subnet |
|---|---|---|
| `web-nsg` | `bluegreen-nsg-dev-web` | `web` |
| `app-nsg` | `bluegreen-app-nsg-dev` | `app` |
| `data-nsg` | `bluegreen-nsg-dev-data` | `database` |

Rules:

| NSG | Rule | Priority | Direction | Port | Source |
|---|---|---|---|---|---|
| web | `Allow-https-Inbound-web` | 100 | Inbound | 443 | Any |
| web | `Allow-AppGW-Management` | 200 | Inbound | 65200–65535 | `GatewayManager` |
| app | `Allow-https-Inbound-app` | 100 | Inbound | 443 | Any |
| app | `Allow-https-Outbound-app` | 110 | Outbound | 443 | Any |
| database | `Allow-https-Inbound-data` | 110 | Inbound | 1433 | `app` subnet prefix |

### Key Vault: `bluegreen-dev-<suffix>`

The name ends in an 8-character random lowercase suffix from `random_string.name_for_kv`.

| Setting | Value |
|---|---|
| SKU | Standard |
| Tenant | Tenant of the user-assigned identity |
| Authorisation | Azure RBAC (`rbac_authorization_enabled = true`) |
| Soft delete | 7-day retention, purge protection off |
| Disk encryption access | Enabled |
| Network | Public network access on, `network_acls` default action `Deny`, bypass `AzureServices`, IP rule for `var.ip`. Private endpoint in the `database` subnet |

Role assignments:

| Principal | Role | Scope |
|---|---|---|
| Identity running Terraform (`azurerm_client_config.current`) | Key Vault Secrets Officer | Key Vault |
| `bluegreen-identity-dev` | Key Vault Secrets User | Key Vault |
| `bluegreen-identity-dev` | Contributor | SQL Server |

`time_sleep.wait_60_seconds` depends on the Secrets Officer assignment, and every secret depends on the sleep. Terraform therefore waits 60 seconds for the role to take effect before writing secrets.

Secrets:

| Secret | Content |
|---|---|
| `mssql-server-name` | SQL Server name |
| `mssql-database-name` | Database name |
| `mssql-database-username` | Generated SQL admin login (8 characters, letters and digits) |
| `mssql-database-password` | Generated SQL admin password (20 characters, at least 3 upper, 1 lower, 2 numeric, 3 special) |
| `database-url` | Full connection string `Server=<server>.database.windows.net;Database=<db>;User Id=<login>;Password=<password>;` |

The username and password come from `random_password` resources, and the same values are passed to the database module as the server's administrator credentials.

Outputs: `nsg_ids`, `keyvault_name`, `keyvault_id`, `key_vault_uri`, and the generated credential values used by the database module.

## Database module

[modules/database/main.tf](modules/database/main.tf)

| Resource | Configuration |
|---|---|
| `azurerm_mssql_server.mssqlsrv` | `bluegreen-mssqlsrv-dev` in `var.mssql_server_location`, version `12.0`, SQL authentication with the generated credentials, `public_network_access_enabled = false`, `SystemAssigned` identity, tagged with environment and project |
| `azurerm_mssql_database.mssqldb` | `bluegreen-mssqldb-dev`, `S0`, 10 GB, collation `SQL_Latin1_General_CP1_CI_AS`, license `BasePrice`, enclave type `VBS` |

The server is reached only through `bluegreen-pe-sql-dev` in the root module.

Outputs: `server_id`, `database_id`, `server_name`, `database_name`.

## Monitoring module

[modules/monitoring/main.tf](modules/monitoring/main.tf)

| Resource | Configuration |
|---|---|
| `azurerm_log_analytics_workspace.log_analytics` | `bluegreen-loganalytics-dev`, `PerGB2018`, 30-day retention |
| `azurerm_application_insights.app_insights` | `bluegreen-appinsights-dev`, type `web`, workspace-based on the Log Analytics workspace, `internet_ingestion_enabled = false`, `internet_query_enabled = false` |

Outputs: `instrumentation_key`, `app_insights_id`.

## Naming convention

| Resource | Pattern | `dev` value |
|---|---|---|
| Resource group | `{project}-rg-{env}` | `bluegreen-rg-dev` |
| Managed identity | `{project}-identity-{env}` | `bluegreen-identity-dev` |
| Virtual network | `{project}-vnet-{env}` | `bluegreen-vnet-dev` |
| Subnet | `{project}-subnet-{tier}-{env}` | `bluegreen-subnet-app-dev` |
| Public IP | `{project}-pip-{env}` | `bluegreen-pip-dev` |
| Public IP DNS label | `{project}-dns-{env}-{hex}` | `bluegreen-dns-dev-<hex>` |
| App Service Plan | `{project}-asp-{env}` | `bluegreen-asp-dev` |
| Web app (production) | `{project}-webapp-prod-{env}` | `bluegreen-webapp-prod-dev` |
| Blue slot | `{project}-webapp-staging-{env}` | `bluegreen-webapp-staging-dev` |
| Application Gateway | `{project}-appgw-{env}` | `bluegreen-appgw-dev` |
| WAF policy | `{project}-wafpolicy-{env}` | `bluegreen-wafpolicy-dev` |
| Web / database NSG | `{project}-nsg-{env}-{tier}` | `bluegreen-nsg-dev-web`, `bluegreen-nsg-dev-data` |
| App NSG | `{project}-app-nsg-{env}` | `bluegreen-app-nsg-dev` |
| Key Vault | `{project}-{env}-{random}` | `bluegreen-dev-<suffix>` |
| SQL Server | `{project}-mssqlsrv-{env}` | `bluegreen-mssqlsrv-dev` |
| SQL database | `{project}-mssqldb-{env}` | `bluegreen-mssqldb-dev` |
| Private endpoint | `{project}-pe-{target}-{env}` | `bluegreen-pe-keyvault-dev` |
| Private service connection | `{project}-psc-{target}-{env}` | `bluegreen-psc-sql-dev` |
| Private DNS zone link | `{project}-dns-link-{target}-{env}` | `bluegreen-dns-link-webapp-dev` |
| Log Analytics | `{project}-loganalytics-{env}` | `bluegreen-loganalytics-dev` |
| Application Insights | `{project}-appinsights-{env}` | `bluegreen-appinsights-dev` |

## Providers

| Provider | Version | Used for |
|---|---|---|
| `hashicorp/azurerm` | `5.16.0` | All Azure resources. Features: `key_vault.purge_soft_delete_on_destroy = true`, `resource_group.prevent_deletion_if_contains_resources = true` |
| `hashicorp/random` | `3.5.1` | Public IP DNS label, Key Vault name suffix, SQL admin credentials |
| `hashicorp/time` | `0.10.0` | 60-second wait for the Key Vault role assignment |

## State

[env/dev/backend.tf](env/dev/backend.tf) stores state in the `tfstate` container of storage account `myprojectstatedevbg` in resource group `myprojectdev-bg-rg`, under the key `terraform.tfstate`. [backend/main.tf](backend/main.tf) creates that account: Standard LRS, TLS 1.2 minimum, HTTPS-only, blob versioning on, 30-day delete retention, private container access.
