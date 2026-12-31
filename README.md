# pg-core

A self-hosted PostgreSQL server on DigitalOcean with connection pooling via PgBouncer. Infrastructure is managed with Terraform, provisioning with Ansible, and day-to-day operations with a small set of shell scripts.

## Architecture

- **DigitalOcean Droplet** — Ubuntu 22.04, provisioned via Terraform
- **PostgreSQL 16** — listening on localhost only (port 5432)
- **PgBouncer**: connection pooler exposed on port 6432 (transaction mode, TLS required)
- **Let's Encrypt**: certbot issues and renews the certificate PgBouncer uses, through a DNS challenge at Porkbun
- **Firewall**: inbound SSH (22), HTTP (80), HTTPS (443), and PgBouncer (6432); outbound TCP, DNS (UDP 53), NTP (UDP 123), and WireGuard (UDP 51820)
- **fail2ban** — brute-force protection
- **Ansible**: installs Docker, hardens the server, deploys platform files, provisions project databases, and sets up TLS
- **Daily backups**: scheduled via cron at 3am, kept for 30 days on the server and, once [set up](#off-server-backups), in a private S3 bucket

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) 1.11 or newer
- [Ansible](https://docs.ansible.com/ansible/latest/installation_guide/index.html)
- A [DigitalOcean](https://www.digitalocean.com/) account with an API token and SSH key registered
- A domain that uses [Porkbun](https://porkbun.com)'s nameservers, for the TLS certificate
- An AWS account and the [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) signed in to it, for the Terraform state
- For [off-server backups](#off-server-backups) only: Docker on your own computer, for the restore test

## First-time setup

### 1. DigitalOcean prep

- Generate an API token at **Account > API > Tokens** (read + write scope)
- Add your SSH public key at **Settings > Security > SSH Keys**
- Note the fingerprint: `doctl compute ssh-key list`

### 2. Configure Terraform

```bash
cp infra/terraform/terraform.tfvars.example infra/terraform/terraform.tfvars
```

Fill in your values:

```hcl
do_token        = "dop_v1_xxxxxxxxxxxx"
ssh_fingerprint = "aa:bb:cc:..."
ssh_public_key  = "ssh-ed25519 AAAAC3Nz... you@example.com"
alert_email     = "you@example.com"
```

`alert_email` gets the [disk space alert](#disk-space-alert). It must be verified in
your DigitalOcean account.

### 3. Create the Ansible vault

The vault stores the PostgreSQL root password and any project passwords so they never appear in plaintext.

```bash
ansible-vault create ansible/group_vars/pg/vault.yml
```

Add your secrets:

```yaml
vault_pg_root_password: "a-strong-root-password"

# Optional, for logs and alerts
# vault_posthog_key: "phc_..."

# Created in step 5
vault_porkbun_api_key: "pk1_..."
vault_porkbun_secret_key: "sk1_..."

# Add an entry here for each project you define in group_vars/pg/vars.yml
vault_project_passwords: {}
#  myapp: "a-strong-project-password"
```

### 4. Initialize Terraform

Terraform keeps its state in a private S3 bucket, so every computer you deploy from
sees the same infrastructure. Create the bucket once:

```bash
./infra/create-state-bucket.sh YOUR-STATE-BUCKET
```

This saves the bucket's name in `infra/state.hcl`, which git ignores. Then run:

```bash
make init
```

See [Terraform state](#terraform-state) to use another computer or to move existing
state into the bucket.

### 5. Set up the domain

Set the domain, the registered domain it belongs to, and the Let's Encrypt contact
email in `ansible/group_vars/pg/vars.yml`:

```yaml
domain: db.example.com
dns_zone: example.com
certbot_email: you@example.com
```

Create the droplet, then add a DNS A record that points the domain at its IP:

```bash
make infra
cd infra/terraform && terraform output droplet_ip
```

Certbot proves that you own the domain by adding a temporary DNS record, so it does
not need port 80. Create an API key for it at
[porkbun.com/account/api](https://porkbun.com/account/api), and restrict the key to:

- **IP address:** the droplet's IP
- **Domain:** your `dns_zone`
- **Permissions:** `dns`

If the domain has an API access setting on Porkbun, turn it on. Then save both parts
of the key in the vault:

```bash
ansible-vault edit ansible/group_vars/pg/vault.yml
```

### 6. Deploy

From the repository root:

```bash
make deploy
```

This runs `terraform apply`, waits for SSH to become available, then runs the full Ansible playbook. You will be prompted for your vault password.

## Managing projects

Projects are declared in `ansible/group_vars/pg/vars.yml` and provisioned by Ansible — each gets its own database and user.

### Add a project

**1.** Add it to `ansible/group_vars/pg/vars.yml`:

```yaml
projects:
  - name: myapp
```

**2.** Add its password to the vault:

```bash
ansible-vault edit ansible/group_vars/pg/vault.yml
```

```yaml
vault_project_passwords:
  myapp: "a-strong-project-password"
```

**3.** Apply:

```bash
make add-project DB=myapp
```

`make projects` applies every project in the list instead.

### Connect

```bash
psql "postgres://myapp_user:PASSWORD@db.example.com:6432/myapp?sslmode=verify-full&sslrootcert=system"
```

PgBouncer refuses connections without TLS. `sslrootcert=system` needs psql 16 or
newer; with an older client, use `?sslmode=require`, which encrypts the connection
but does not check the certificate.

`make psql DB=myapp` opens the same database by IP address and prompts for the password.

### Ad-hoc operations

These scripts run on the server (SSH in first with `make ssh`):

```bash
./scripts/list_projects.sh           # list all databases
./scripts/reset_password.sh myapp    # rotate a project's password
./scripts/drop_project.sh myapp      # delete a project database and user
./scripts/backup.sh                  # run a manual backup
```

## Makefile targets

| Target | Description |
|---|---|
| `make init` | `terraform init`, using the state bucket in `infra/state.hcl` |
| `make infra` | Apply Terraform (provision/update infrastructure) |
| `make ansible` | Run the full Ansible playbook |
| `make ansible TAGS=<tag>` | Run a subset: `security`, `docker`, `platform`, `projects`, `ssl` |
| `make platform` | Copy the platform files and scripts, start the containers, and schedule backups |
| `make projects` | Provision every project in `vars.yml` |
| `make add-project DB=<name>` | Provision one project from `vars.yml` |
| `make ssl` | Issue the TLS certificate and set up its renewal |
| `make deploy` | `infra` + wait for SSH + `ansible` — full deploy from scratch |
| `make ssh` | Open an SSH session to the droplet |
| `make psql DB=<name>` | Open `psql` on a project database through PgBouncer |
| `make destroy` | Tear down all infrastructure |

## Maintenance

```bash
# View logs
docker logs pg-core
docker logs pg-bouncer
cat ~/logs/backup.log

# Test certificate renewal without replacing the certificate
sudo certbot renew --dry-run

# Restart services
cd ~/platform && docker compose restart

# Update images
cd ~/platform && docker compose pull && docker compose up -d

# Restore from backup
gunzip -c ~/backups/all-YYYY-MM-DD.sql.gz | docker exec -i pg-core psql -U postgres
```

## Terraform state

**On another computer**, sign in to the same AWS account and create `infra/state.hcl`
before you run `make init`:

```hcl
bucket = "YOUR-STATE-BUCKET"
region = "us-east-1"
```

**To move existing local state into the bucket**, make a private copy of the
`terraform.tfstate` file, then run this on the computer that has it:

```bash
cd infra/terraform    # then again in infra/backups
terraform init -migrate-state -backend-config=../state.hcl
terraform plan        # in infra/backups, add -var bucket_name=YOUR-BUCKET
```

The plan should not create or replace anything. If it wants to create a droplet you
already have, the state is missing. Do not run `make infra` or `make deploy`, because
they apply changes without asking.

Terraform locks the state during a run, and the bucket keeps every earlier version.
State can contain sensitive values, so never commit it.

## Checks

GitHub Actions checks every pull request: Ansible syntax and lint, Terraform
formatting and validation, shell scripts, the Compose file, the log collector's
rules, and leaked secrets.
It needs no credentials and never connects to the server.

## Off-server backups

`scripts/backup.sh` also uploads to S3 when `~/.config/pg-backup.env` exists on
the server. Daily backups are kept for 90 days and the last one of each month
for 400 days. The server's key can only upload. It cannot read, list or delete
backups, and overwritten ones stay recoverable for 90 days.

1. Create the bucket. Its Terraform state is separate from the droplet's, so
   this cannot change the server. It needs `infra/state.hcl` from the
   [first-time setup](#4-initialize-terraform):

   ```bash
   cd infra/backups
   terraform init -backend-config=../state.hcl
   terraform apply -var bucket_name=YOUR-BUCKET
   ```

2. Create the upload key and copy it to the server:

   ```bash
   ./create-key.sh
   ssh USER@DROPLET_IP mkdir -p -m 700 .config
   scp -p pg-backup.env USER@DROPLET_IP:.config/
   ```

3. Run `make platform` to install the AWS CLI and the new script, then run
   `./scripts/backup.sh` on the server.
4. On your own computer, check that the backup restores:

   ```bash
   ./scripts/restore_test.sh s3://YOUR-BUCKET
   ```

Repeat the last step now and then.

To get an email when a backup fails or does not run, set up
[logs and alerts](#logs-and-alerts).

## Disk space alert

DigitalOcean emails `alert_email` when the droplet's disk has been more than 80% full
for 5 minutes. PostgreSQL stops accepting writes when the disk is full. The alert runs
outside the server's containers, so it still works when they are down. To change the
limit, set `disk_alert_percent` in `terraform.tfvars`.

To add the alert to an existing droplet, set `alert_email` in `terraform.tfvars`, then
check the plan before you apply it:

```bash
cd infra/terraform
terraform plan -out=tfplan
terraform apply tfplan
rm tfplan
```

The plan should only add `digitalocean_monitor_alert.disk`. If it wants to replace the
droplet, do not apply it.

When you get the alert, see what is using the space:

```bash
df -h /
docker system df
sudo du -xh --max-depth=3 / | sort -h | tail -n 20
```

`docker image prune -a` removes images that no container uses.

## Logs and alerts

With a [PostHog](https://posthog.com) project key, the server sends PostHog:

- **PostgreSQL warnings and errors.** Queries, `DETAIL` lines, quoted values and
  email addresses are removed first, because they can hold people's data.
  Messages that an application raises itself can still contain other values.
- **The backup log.**
- **A `database_backup_succeeded` event** after each backup reaches S3.

1. Add the project's key, which starts with `phc_`, to the vault as
   `vault_posthog_key`. For PostHog's EU cloud, also change `posthog_host` in
   `ansible/group_vars/pg/vars.yml`.
2. Run `make platform`. The first time, this restarts PostgreSQL for a few
   seconds.
3. Run `./scripts/backup.sh` on the server, then find the event in PostHog.
4. In PostHog, save this SQL insight and add a daily alert for a value below 1.
   Schedule it for after the backup, for example at 5:00 UTC:

   ```sql
   SELECT count() AS backups
   FROM events
   WHERE event = 'database_backup_succeeded'
     AND timestamp > now() - INTERVAL 25 HOUR
   ```

[Vector](https://vector.dev) collects the logs, using the settings in
`platform/vector/`. It can read every container's files, but only sends logs from
containers that opt in. To add a container, including one from another Compose
project on the server, give it a name and list the label in its logging options:

```yaml
labels:
  logs.service: myapp
logging:
  driver: json-file
  options:
    labels: logs.service
```

Its logs are sent in full, so keep private data out of them. The tests for these
rules also run on every pull request:

```bash
cd platform
PG_ROOT_PASSWORD=unused docker compose run --rm --no-deps vector \
  test /etc/vector/vector.yaml /etc/vector/tests.yaml
```

## Project structure

```
pg-core/
├── .github/workflows/checks.yml   # Checks for every pull request
├── Makefile
├── ansible/
│   ├── ansible.cfg
│   ├── pg.yaml                    # Main playbook
│   ├── files/
│   │   └── certbot-porkbun-hook   # Answers DNS challenges through Porkbun
│   ├── tasks/                     # security, docker, platform, projects, ssl
│   ├── templates/
│   │   ├── certbot-renewal-hook.sh.j2  # Gives PgBouncer the renewed certificate
│   │   ├── env.j2                 # .env template (rendered from vault)
│   │   └── porkbun.json.j2        # Porkbun API key for certbot (rendered from vault)
│   └── group_vars/pg/
│       ├── vars.yml               # Projects list, domain, and variable references
│       └── vault.yml              # Encrypted secrets (ansible-vault)
├── infra/create-state-bucket.sh   # S3 bucket for Terraform state
├── infra/terraform/
│   ├── main.tf                    # Droplet + firewall
│   ├── variables.tf
│   ├── outputs.tf
│   ├── cloud-init.yml.tpl         # User + SSH key bootstrap
│   └── terraform.tfvars.example
├── infra/backups/                 # S3 bucket for backups (separate Terraform state)
│   ├── main.tf                    # Bucket + upload-only IAM user
│   ├── variables.tf
│   ├── outputs.tf
│   └── create-key.sh              # Creates the server's upload key
├── platform/
│   ├── docker-compose.yml         # PostgreSQL + PgBouncer + log collector
│   ├── vector/                    # What the log collector sends, and its tests
│   └── .env                       # Generated from vault at deploy time (git-ignored)
└── scripts/
    ├── backup.sh                  # Daily backup, with optional S3 upload
    ├── create_project.sh
    ├── drop_project.sh
    ├── list_projects.sh
    ├── reset_password.sh
    └── restore_test.sh            # Proves that a backup restores
```

## Security

- SSH key-only authentication (password auth disabled via Ansible)
- Root login disabled
- PostgreSQL bound to localhost; all external connections go through PgBouncer, which requires TLS
- UFW enabled with default-deny for inbound traffic; only SSH, HTTPS, and PgBouncer allowed. Ports published by Docker containers bypass UFW
- fail2ban for brute-force protection
- Secrets managed via Ansible Vault (never in plaintext in the repo)
- Backup bucket is private, encrypted, and versioned; the server's AWS key can only upload to it
- Docker log rotation configured (50 MB / 5 files per container)
- DigitalOcean droplet monitoring and weekly snapshots enabled

## License

MIT
