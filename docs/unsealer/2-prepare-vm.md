# Prepare the VM


After installing the RPM (install step 2):

```bash
sudo install -d -o vault -g vault -m 750 /opt/vault/tls /opt/vault/data
# copy vault.crt, vault.key (mode 640) and ca.pem from your internal CA into /opt/vault/tls, owned by vault
sudo firewall-cmd --permanent --add-port=8200/tcp && sudo firewall-cmd --reload   # if firewalld is used
sudo systemctl enable --now chronyd
```

Certificate requirements and checks are in §4a.

`/etc/vault.d/vault.hcl` (replace the packaged file):

```hcl
ui            = true
disable_mlock = true                 # mandatory with Raft since 1.20
cluster_name  = "vault-unseal"

storage "raft" {
  path    = "/opt/vault/data"
  node_id = "vault-unseal-1"
}

listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "127.0.0.1:8201"
  tls_cert_file   = "/opt/vault/tls/vault.crt"
  tls_key_file    = "/opt/vault/tls/vault.key"
  tls_min_version = "tls12"
  telemetry { unauthenticated_metrics_access = true }   # scrape /v1/sys/metrics; firewall 8200 to your monitoring host
}

telemetry {
  prometheus_retention_time = "30s"
  disable_hostname          = true
}

api_addr     = "https://vault-unseal.example.com:8200"
cluster_addr = "https://vault-unseal.example.com:8201"
# allow_audit_log_prefixing = true      # only for a prefixed file audit device
# plugin_directory = "/etc/vault.d/plugins"
```

```bash
sudo chown root:vault /etc/vault.d/vault.hcl && sudo chmod 640 /etc/vault.d/vault.hcl
sudo -u vault vault operator diagnose -config=/etc/vault.d/vault.hcl -skip=storage   # duplicate keys are an error
```

Don't start Vault yet.
