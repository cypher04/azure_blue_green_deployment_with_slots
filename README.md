# Azure Blue-Green Deployment with App Service Slots

Terraform infrastructure for a blue-green deployment on Azure App Service, plus the Node.js application that runs on it. The production web app has a blue deployment slot. New releases go to blue, are checked there, and are swapped into production with no downtime. Rolling back is a second swap.

Traffic enters through an Application Gateway with a WAF policy, which reaches the web app privately through a private endpoint. The web app reads its database connection string from Key Vault at runtime using a managed identity. Key Vault and Azure SQL are both reached through private endpoints. Terraform generates the SQL administrator credentials, so no passwords are kept in variable files or app settings.

![The deployed web app running and healthy in the Azure portal](screenshot/2E065B0D-DCDE-467B-A26D-BD2694C20A41.png)

*The deployed web app in the Azure portal, with the production slot running and healthy.*

## Contents

| Path | Purpose |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Resource-by-resource description of the infrastructure |
| [TRAFFIC_FLOW.md](TRAFFIC_FLOW.md) | How a request travels from the internet to the database, how secrets are resolved, and how the slots swap |
| [backend/](backend/) | Storage account and container for the remote Terraform state |
| [env/dev/](env/dev/) | The deployable root module |
| [env/stage/](env/stage/), [env/prod/](env/prod/) | Directory layout for further environments |
| [modules/](modules/) | `networking`, `compute`, `security`, `appgw`, `database`, `monitoring` |
| [app/](app/) | Express + MSSQL application deployed to the web app and its slot |
| [screenshot/](screenshot/) | Azure portal screenshots of the deployed web app |
| [portfolio.json](portfolio.json) | Project summary used by the portfolio website |
| [create_structure.sh](create_structure.sh) | Script that generated the original directory layout |

## Infrastructure summary

The `dev` root module ([env/dev/main.tf](env/dev/main.tf)) creates a resource group and a user-assigned managed identity, calls the six modules, and adds three private endpoints, for the web app, the SQL Server and Key Vault, each with its own private DNS zone linked to the VNet.

**Networking** ([modules/networking](modules/networking/)): a VNet with four subnets (`web`, `appgw`, `app`, `database`). The `app` subnet is delegated to `Microsoft.Web/serverFarms` for App Service VNet integration and has service endpoints for Key Vault and SQL. A static public IP with a randomised DNS label is the Application Gateway's frontend.

**Compute** ([modules/compute](modules/compute/)): a Linux S1 App Service Plan with two workers, the production web app running Node 24 LTS, and its blue slot. Both use the user-assigned identity, have an App Service health check on `/health`, are always on, route all outbound traffic through the VNet, and are integrated into the `app` subnet. `DATABASE_URL` is a Key Vault reference, and `SLOT_NAME` is a sticky setting, so each slot keeps its own value through a swap.

**Application Gateway** ([modules/appgw](modules/appgw/)): a WAF_v2 gateway that autoscales from 1 to 5 instances in the `appgw` subnet. Its backend is the production web app's hostname. It sends that hostname to the app and probes `/health`. The attached WAF policy runs in Prevention mode with OWASP 3.2 and two custom IP-match rules.

**Security** ([modules/security](modules/security/)): NSGs for the `web`, `app` and `database` subnets, and a Key Vault that uses RBAC authorisation. The vault's firewall denies by default and allows only trusted Azure services and the IP address of the machine running Terraform. Terraform generates the SQL administrator username and password and stores them in the vault, along with the server name, database name and the full `database-url` connection string. The managed identity gets Key Vault Secrets User on the vault and Contributor on the SQL Server. The identity running Terraform gets Key Vault Secrets Officer so it can write the secrets.

**Database** ([modules/database](modules/database/)): an Azure SQL Server (v12.0) with a system-assigned identity and public network access disabled, and an S0 / 10 GB database. The server runs in its own region, `mssql_server_location`, which can differ from the rest of the stack. The app reaches it only through the private endpoint in the `database` subnet.

**Monitoring** ([modules/monitoring](modules/monitoring/)): a Log Analytics workspace (PerGB2018, 30-day retention) and an Application Insights instance linked to it, with ingestion and query over the public internet disabled.

## Application

[app/](app/) is an Express app that renders an EJS page and exposes a CRUD API:

| Route | Method | Behaviour |
|---|---|---|
| `/` | GET | Renders `index.ejs` with the database connection status |
| `/health` | GET | Returns `200` with `{status: "healthy"}`, or `503` when the database is unreachable |
| `/api/items` | GET, POST | List all items, create an item |
| `/api/items/:id` | GET, PUT, DELETE | Read, update, delete one item |

App Service resolves the `DATABASE_URL` Key Vault reference before the app starts, so the app receives an ordinary connection string. [app/db.js](app/db.js) parses it (`Server=…;Database=…;User Id=…;Password=…;`) into an `mssql` pool config with encryption on. For local development it falls back to `DB_SERVER`, `DB_NAME`, `DB_USER` and `DB_PASSWORD` (see [app/.env.example](app/.env.example)). On start, [app/server.js](app/server.js) creates the `items` table if it doesn't exist. The app listens on `PORT`, which defaults to 3000 and matches the `WEBSITES_PORT` app setting.

## Prerequisites

- Terraform 1.x
- Azure CLI, signed in with `az login`
- An Azure subscription with quota for an S1 App Service Plan, a WAF_v2 Application Gateway and an S0 SQL database in the chosen regions
- Node.js 20 or later to run or package the app locally (the web app runs Node 24 LTS)

## Deploy

### 1. Create the state backend

```bash
cd backend
terraform init
terraform apply
```

This creates the resource group `myprojectdev-bg-rg`, the storage account `myprojectstatedevbg` and the `tfstate` container. The account has blob versioning, a 30-day delete retention policy, TLS 1.2 and HTTPS-only. These are the names [env/dev/backend.tf](env/dev/backend.tf) expects.

### 2. Create `env/dev/terraform.tfvars`

```hcl
project_name          = "bluegreen"
resource_group        = "bluegreen-rg-dev"
environment           = "dev"
subscription_id       = "<subscription-id>"
location              = "West Europe"
mssql_server_location = "centralus"
ip                    = "<your-public-ip>"
address_space         = ["10.0.0.0/16"]

subnet_prefixes = {
  web      = "10.0.1.0/24"
  app      = "10.0.2.0/24"
  database = "10.0.3.0/24"
  appgw    = "10.0.4.0/24"
}
```

All four subnet keys are required. `ip` is the public IP address of the machine running Terraform. It's added to the Key Vault firewall so Terraform can write the secrets. `*.tfvars` is git-ignored.

You don't supply SQL credentials. Terraform generates them and stores them in Key Vault.

### 3. Apply

```bash
cd env/dev
terraform init
terraform plan
terraform apply
```

### 4. Deploy the application to the blue slot

```bash
cd app
npm install
zip -r ../app.zip . -x "node_modules/*" ".env"

az webapp deploy \
  --resource-group bluegreen-rg-dev \
  --name bluegreen-webapp-prod-dev \
  --slot bluegreen-webapp-staging-dev \
  --src-path ../app.zip \
  --type zip
```

`SCM_DO_BUILD_DURING_DEPLOYMENT` is `true`, so Oryx runs `npm install` on the platform during deployment.

## Blue-green workflow

1. Deploy the new version to the blue slot (`bluegreen-webapp-staging-dev`).
2. Check it on the slot's own hostname, `https://bluegreen-webapp-prod-dev-bluegreen-webapp-staging-dev.azurewebsites.net/health`.
3. Swap blue into production:
   ```bash
   az webapp deployment slot swap \
     --resource-group bluegreen-rg-dev \
     --name bluegreen-webapp-prod-dev \
     --slot bluegreen-webapp-staging-dev \
     --target-slot production
   ```
4. To roll back, swap again. The previous release is still in the blue slot.

The Application Gateway always targets the production hostname, so it serves the new release as soon as the swap completes. `SLOT_NAME` is sticky, so production always reports `prod` and the slot always reports `blue`.

## Input variables

| Variable | Type | Default | Description |
|---|---|---|---|
| `project_name` | `string` | n/a | Name prefix for every resource |
| `resource_group` | `string` | n/a | Resource group name |
| `environment` | `string` | n/a | Environment suffix (`dev`) |
| `subscription_id` | `string` | n/a | Target Azure subscription |
| `location` | `string` | `East US` | Azure region for everything except the SQL Server |
| `mssql_server_location` | `string` | n/a | Azure region for the SQL Server and database |
| `address_space` | `list(string)` | n/a | VNet address space |
| `subnet_prefixes` | `map(string)` | n/a | CIDR for each subnet: `web`, `app`, `database`, `appgw` |
| `ip` | `string` | n/a | Public IP allowed through the Key Vault firewall |

## Outputs

| Output | Description |
|---|---|
| `resource_group_name` | Name of the resource group |
| `location` | Region of the resource group |
| `environment` | Environment suffix |
| `subnet_prefixes` | The subnet CIDR map that was passed in |
| `subnet_ids` | The networking module's outputs (subnet IDs, public IP, VNet ID) |
| `public_ip_id` | ID of the static public IP |
| `user_assigned_identity_id` | Resource ID of the managed identity |
| `user_assigned_identity_principal_id` | Principal ID of the managed identity |
| `user_assigned_identity_tenant_id` | Tenant ID of the managed identity |

## Providers and state

The `dev` environment pins `hashicorp/azurerm` `5.16.0`, `hashicorp/random` `3.5.1` (public IP DNS label, Key Vault name suffix and SQL credentials) and `hashicorp/time` `0.10.0` (waits for the Key Vault role assignment to take effect before writing secrets). The azurerm provider sets `key_vault.purge_soft_delete_on_destroy = true` and `resource_group.prevent_deletion_if_contains_resources = true`. State is stored remotely in the storage account created by `backend/`, which uses azurerm `~> 3.0` and keeps its own state locally.

## Tear down

```bash
cd env/dev
terraform destroy

cd ../../backend
terraform destroy
```

Purge protection is off on Key Vault and the provider purges soft-deleted vaults on destroy, so the vault is removed completely. Each new deployment gets a vault name with a fresh random suffix. The database and the state storage account both set `prevent_destroy = false`.
