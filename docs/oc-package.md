---
title: oc CLI package
nav_order: 5
---

# oc CLI offline package

`oc` is not in the Vault package or the RHEL repos. Build a separate package for it, on a machine with internet:

```bash
./make-oc-package.sh                          # bundles oc 4.18 and 4.22 (RHEL 9 x86_64 builds)
./make-oc-package.sh -v "4.18 4.20" -p http://proxy.corp:3128 --proxy-user alice
```

It verifies Red Hat's signature on the checksums (key `567E 347A D004 4ADE 55BA 8A5F 199E 2F91 FD43 1D51`, check it against <https://access.redhat.com/security/team/key>) and writes `oc-offline-<versions>-rhel9-x86_64.tar.gz` plus a `.sha256` file. The mirror's `stable` channel now points to OpenShift 5, so the script uses explicit 4.x versions only.

On the host that reaches the cluster:

```bash
sha256sum -c oc-offline-*.tar.gz.sha256
tar xzf oc-offline-*.tar.gz && cd oc-offline-*
sudo ./install.sh --list       # bundled versions
sudo ./install.sh              # installs all, links the newest as /usr/local/bin/oc
sudo ./install.sh 4.18         # or link the 4.18 build
oc version                     # client and server
```

Use the build within one minor version of your cluster when you can. Either build handles the basic commands the runbook needs.

