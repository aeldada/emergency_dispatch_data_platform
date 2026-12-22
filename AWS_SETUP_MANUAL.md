# AWS setup — manual steps

Emergency Dispatch Data Platform · companion to `aws_setup.sh`

These steps need the AWS console, the Snowflake UI or your phone (MFA), so
they cannot be scripted. Everything else is done by `aws_setup.sh`.

```
 MANUAL (before)          SCRIPT                               MANUAL           SCRIPT
 M1 root MFA         ─►   preflight → setup → keys → verify ─► M5 Snowflake ─►  snowflake-trust
 M2 no root keys                                                integration      → verify
 M3 admin user + MFA
 M4 CLI profile
```

*M1-M4 are done once, before the first script run. M5 comes after `setup`,
because Snowflake needs the role ARN that `setup` prints, and the script then
needs two values that only Snowflake can give.*

---

## Before the first script run

### M1 Root user has MFA
- Console → account menu (top right) → **Security credentials** →
  **Multi-factor authentication (MFA)** → assign a device.
- Status: **done**.

### M2 Root user has no access keys
- Console → account menu → **Security credentials** → **Access keys**.
- Delete every access key listed there.
- Check from the Mac (any profile):
  `aws sts get-caller-identity --profile default`
  If the `Arn` ends with `:root`, the `default` profile uses root keys:
  delete them in the console and remove them from `~/.aws/credentials`.
- Checked by the script: test **IA-06**.

### M3 Admin IAM user for yourself
1. Console → **IAM** → **Users** → **Create user** → name `capstone-admin`.
2. Permissions → **Attach policies directly** → `AdministratorAccess`.
3. Open the user → **Security credentials** → **Assign MFA device**.
4. Same tab → **Create access key** → use case **Command Line Interface (CLI)**.
   Keep the key and secret only until step M4.

Why: the script refuses to run as root. Root stays for billing and account
settings only.

### M4 CLI profile on the Mac
```bash
aws configure --profile capstone-admin
#   AWS Access Key ID:     <from M3>
#   AWS Secret Access Key: <from M3>
#   Default region name:   eu-central-1
#   Default output format: json

aws sts get-caller-identity --profile capstone-admin
#   Arn must end with :user/capstone-admin
```

Then run the script (see `aws_setup.sh`, header):
```bash
./aws_setup.sh preflight
BUDGET_EMAIL=you@example.com ./aws_setup.sh setup
./aws_setup.sh keys
./aws_setup.sh verify --roundtrip --idempotency
```
Expected after this point: all tests pass except **IA-11 PENDING** (needs M5)
and **IA-14 PENDING** for the Git checks until the repository exists.

---

## After Snowflake is set up

### M5 Snowflake storage integration
Prerequisites: Snowflake trial (Standard Edition, AWS, Europe (Frankfurt)),
signed up on the day building starts (trial ends 30 days later).

1. In Snowflake (role `ACCOUNTADMIN`), create the integration. Use the bucket
   name and role ARN that `./aws_setup.sh setup` printed:
   ```sql
   CREATE STORAGE INTEGRATION s3_bronze
     TYPE = EXTERNAL_STAGE
     STORAGE_PROVIDER = 'S3'
     ENABLED = TRUE
     STORAGE_AWS_ROLE_ARN = '<role ARN from setup>'
     STORAGE_ALLOWED_LOCATIONS = ('s3://<bucket>/raw/', 's3://<bucket>/parquet/', 's3://<bucket>/events/');
   ```
2. Read the two values Snowflake generated:
   ```sql
   DESC INTEGRATION s3_bronze;
   ```
   Copy `STORAGE_AWS_IAM_USER_ARN` and `STORAGE_AWS_EXTERNAL_ID`.
3. Back on the Mac:
   ```bash
   ./aws_setup.sh snowflake-trust <STORAGE_AWS_IAM_USER_ARN> <STORAGE_AWS_EXTERNAL_ID>
   ./aws_setup.sh verify
   ```
   **IA-11** must now be **PASS**.

Note: re-creating the integration (`CREATE OR REPLACE`) generates a new
external ID. Repeat steps 2-3 whenever that happens.

---

## When to repeat a manual step

| Situation | Manual step | Then run |
|---|---|---|
| New Mac / lost CLI profile | M4 | `./aws_setup.sh preflight` |
| Admin key leaked or old | M3 (new key, delete old), M4 | `./aws_setup.sh preflight` |
| Ingestion key leaked or old | — | `./aws_setup.sh keys --rotate` |
| Snowflake integration re-created or new trial account | M5 | `snowflake-trust …`, `verify` |
| Any setting changed (bucket, budget, region) | — | `./aws_setup.sh setup`, `verify` |

## Checklist

- [x] M1 Root MFA
- [ ] M2 No root access keys
- [ ] M3 Admin user `capstone-admin` with MFA
- [ ] M4 CLI profile `capstone-admin` works
- [ ] Script: `preflight`, `setup`, `keys`, `verify`
- [ ] M5 Snowflake storage integration
- [ ] Script: `snowflake-trust`, `verify` (IA-11 PASS)
