# Debugging

Problems met while reviewing, backing up and migrating, with the checks that find the cause.

| Page | Use it when |
|---|---|
| [Raft snapshot errors](snapshot-errors.md) | `vault operator raft snapshot save` fails (`SHA256SUMS.sealed`, redirect or TLS errors) |
| [Certificate renewal](certificate-renewal.md) | The sub CA that issued the Vault certificates is about to expire |
| [Check the unsealer link](unsealer-link.md) | A Vault can't reach or trust the unsealer, before or after the migration |
| [Seal token (later)](seal-token.md) | A Vault's auto-unseal token expires, or you want to prevent it |
| [Convert a PFX to PEM](pfx-convert.md) | Your CA gave you a `.pfx` and Vault needs PEM files |
