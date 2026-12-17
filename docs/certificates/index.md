# 2. Certificates

**Goal:** replace the certificates of all four Vaults (TST, STG, PRD and the unsealer). They were issued by a Microsoft PKI, and the sub CA **expires in February 2027**.

**Order:** TST first, to test the whole procedure, then STG, then PRD, then the unsealer. Aim to finish by mid-January.

| Page | Use it for |
|---|---|
| [Requirements and issuing](requirements.md) | What the certificate must contain, how to request it from the Microsoft CA, and the checks around it |
| [Renewal](renewal.md) | Scoping what depends on the sub CA, and the rollout order |
| [Convert a PFX to PEM](pfx-convert.md) | Turn the `.pfx` you receive into `fullchain.pem` and `privkey.pem` |

Before you start, run the [pre-checks](../plan/checks.md), in particular the TLS trust check (step 2), and note the exact expiry dates.

The unsealer is last. Until it is replaced or migrated it keeps the old chain, and the three Vaults must trust the new one first: [Renewal, §4](renewal.md#4-the-unsealer-is-separate).
