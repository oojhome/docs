# Bootstrapping the WSL cluster

## Host setup

1. Enable flakes for the bootstrap shell:

   ```sh
   export NIX_CONFIG="experimental-features = nix-command flakes"
   ```

2. Clone the infrastructure repo and enter the dev shell:

   ```sh
   nix shell nixpkgs#git
   git clone https://github.com/oojhome/gitops.git ~/gitops
   cd ~/gitops
   nix develop
   ```

3. Apply the WSL host configuration:

   ```sh
   just switch homelab-wsl
   ```

   `just switch` prints a warning, requires typing `yes`, and runs `nh os switch .#homelab-wsl`. The WSL host imports the microVM host module and starts `kube-1/2/3` (QEMU/KVM, static IPs `10.0.0.11–13` on `virbr0`).

4. Confirm the cluster came up (from the host):

   ```sh
   systemctl status microvm@kube-1 microvm@kube-2 microvm@kube-3
   ssh root@10.0.0.11 'systemctl is-active k3s'
   ```

   Host settings that make WSL work: `networking.nat.externalInterface = "eth0"`, forced `firewall.service`, no `vhost-net`, only `/run/k3s-token` mounted into guests, guest static network matching `en*` only, and k3s ports open.

5. Get kubeconfig from `kube-1` and point it at the host bridge IP:

   ```sh
   ssh root@10.0.0.11 'cat /etc/rancher/k3s/k3s.yaml' > /tmp/k3s.yaml
   sed 's#https://127.0.0.1:6443#https://10.0.0.11:6443#' /tmp/k3s.yaml > ~/.kube/config
   chmod 600 ~/.kube/config
   kubectl get nodes
   ```

6. Bootstrap Flux once (manifests live in `oojhome/k8s`):

   ```sh
   git clone git@github.com:oojhome/k8s.git ~/k8s
   cd ~/k8s
   kubectl apply --server-side -f clusters/homelab/flux-system/gotk-components.yaml
   kubectl apply -f clusters/homelab/flux-system/gotk-sync.yaml
   flux get sources git
   flux get kustomizations
   kubectl -n hello get pods -o wide
   ```

Flux watches the public `k8s` repo over HTTPS — no deploy key or GitHub App is needed.

## Host identity

Every host has an SSH host key at `/etc/ssh/ssh_host_ed25519_key`. That key is also the SOPS/age decryption identity for host secrets. It is **not** stored in Nix, git, CI-built images, or the Nix store.

Before relying on host secrets, back up the host key pair and admin key out of band, and keep at least one private key outside the host. See [Secrets and backups](secrets-and-backups.md).
