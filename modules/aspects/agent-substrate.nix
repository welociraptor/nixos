{
  # Agent Substrate installed into the on-demand k3s cluster. The upstream
  # installer has no k3s/on-prem profile yet, so this uses its kind profile
  # with prebuilt release images: the kind overlays supply the in-cluster
  # RustFS, bundled PostgreSQL and OTel stack, and omit the GKE-only paths.
  # Only gVisor is installed because upstream cannot stage microVM assets on a
  # self-managed cluster yet (agent-substrate/substrate#4189).
  flake.modules.nixos.agent-substrate =
    { config, pkgs, ... }:
    let
      substrate = pkgs.callPackage ./agent-substrate/_package.nix { };

      # `ate-setup --kind` checks Docker before deploying. With prebuilt images
      # and gVisor only, `docker info` is the only Docker command it runs, so
      # satisfy the check without starting a Docker daemon. Everything the
      # cluster runs comes from the registry or from atelet's own asset cache.
      dockerCheck = pkgs.writeShellScriptBin "docker" ''
        exit 0
      '';

      # The settings a manual install used, recorded by ate-setup under
      # ~/.cache/ate-setup/installs/default.yaml at the time of the first
      # install. Regenerating this file in the store keeps the install
      # repeatable without storing any generated credentials: ate-setup creates
      # the CA pools and Secrets in the cluster on first run and reuses them.
      installConfig = pkgs.writeText "agent-substrate-install.yaml" ''
        apiVersion: install.ate.dev/v1alpha1
        kind: SubstrateInstall
        context: default
        kubeconfig: /etc/rancher/k3s/k3s.yaml
        kindCluster:
          enabled: true
        images:
          repo: ghcr.io/agent-substrate/substrate
          tag: v1.0.1
        atenet:
          egress:
            credentialProvider: '{"name":"k8s.io"}'
        ingressAllowedSPIFFEIDs: spiffe://cluster.local/ns/ate-system/sa/atenet-client
        sandboxClasses: gvisor
        rolloutTimeout: 10m
      '';

      waitForK3s = pkgs.writeShellScript "agent-substrate-wait-for-k3s" ''
        set -eu
        for _ in $(seq 1 150); do
          if ${config.services.k3s.package}/bin/k3s kubectl get --raw=/readyz >/dev/null 2>&1; then
            exit 0
          fi
          sleep 2
        done
        echo "timed out waiting for the k3s API server" >&2
        exit 1
      '';

      install = pkgs.writeShellScript "agent-substrate-install" ''
        set -eu
        if ${config.services.k3s.package}/bin/k3s kubectl -n ate-system get deployment ate-controller >/dev/null 2>&1; then
          echo "Agent Substrate is already installed; leaving the running control plane alone." >&2
          exit 0
        fi
        cd ${substrate.source}
        exec ${substrate.tools}/bin/ate-setup deploy ate-system \
          --config ${installConfig} \
          --no-report-defaults
      '';
    in
    {
      users.users.welociraptor.packages = [ substrate.kubectlAte ];

      # The k3s cluster is on demand, so the installer is wanted by k3s rather
      # than by multi-user.target: starting k3s also ensures Substrate, while a
      # machine that never starts the cluster never runs the installer. The
      # check above makes a normal k3s restart a no-op once the control plane is
      # in the cluster.
      systemd.services.agent-substrate = {
        description = "Agent Substrate control plane installer";
        wantedBy = [ "k3s.service" ];
        requires = [ "k3s.service" ];
        after = [ "k3s.service" ];
        partOf = [ "k3s.service" ];
        path = [
          dockerCheck
          pkgs.coreutils
        ];
        environment = {
          KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
          ATE_RECORD_DIR = "/var/lib/agent-substrate";
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStartPre = waitForK3s;
          ExecStart = install;
          TimeoutStartSec = "20min";
        };
      };
    };
}
