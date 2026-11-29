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

      # Docker Distribution v3, pinned by the digest behind the upstream
      # `registry:3` tag. It is a plain OCI registry, not part of k3s.
      registryImage = "docker.io/library/registry:3@sha256:52b489ad8e6f40d1a676702e3ce398ec796ce38f08fbb786e1f324baa12d84b8";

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
          # Reconcile just the node daemon so an existing install picks up the
          # registry endpoint in the patched kind overlay.
          cd ${substrate.installSource}
          exec ${substrate.tools}/bin/ate-setup deploy atelet \
            --config ${installConfig} \
            --no-report-defaults
        fi
        cd ${substrate.installSource}
        exec ${substrate.tools}/bin/ate-setup deploy ate-system \
          --config ${installConfig} \
          --no-report-defaults
      '';
    in
    {
      users.users.welociraptor.packages = [ substrate.kubectlAte ];

      # A local Docker Distribution v3 registry. It is named `registry` in
      # ate-system so the patched kind overlay's image rewrite is simply
      # localhost:5000/... -> registry:5000/.... The default-deny NetworkPolicy
      # in ate-system does not admit it, so allow the one client that pulls
      # actor images, atelet.
      #
      # Push from the host through the loopback tunnel below. A port-forward
      # bypasses NetworkPolicy, so the registry can stay ClusterIP-only.
      services.k3s.manifests.agent-substrate-registry.content = [
        {
          apiVersion = "v1";
          kind = "Namespace";
          metadata.name = "ate-system";
        }
        {
          apiVersion = "v1";
          kind = "PersistentVolumeClaim";
          metadata = {
            name = "registry-data";
            namespace = "ate-system";
          };
          spec = {
            accessModes = [ "ReadWriteOnce" ];
            resources.requests.storage = "10Gi";
          };
        }
        {
          apiVersion = "apps/v1";
          kind = "Deployment";
          metadata = {
            name = "registry";
            namespace = "ate-system";
            labels.app = "registry";
          };
          spec = {
            replicas = 1;
            strategy.type = "Recreate";
            selector.matchLabels.app = "registry";
            template = {
              metadata.labels.app = "registry";
              spec = {
                containers = [
                  {
                    name = "registry";
                    image = registryImage;
                    imagePullPolicy = "IfNotPresent";
                    ports = [
                      {
                        name = "http";
                        containerPort = 5000;
                        protocol = "TCP";
                      }
                    ];
                    env = [
                      {
                        name = "REGISTRY_HTTP_ADDR";
                        value = ":5000";
                      }
                      {
                        name = "REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY";
                        value = "/var/lib/registry";
                      }
                      {
                        name = "REGISTRY_STORAGE_DELETE_ENABLED";
                        value = "true";
                      }
                    ];
                    volumeMounts = [
                      {
                        name = "data";
                        mountPath = "/var/lib/registry";
                      }
                    ];
                    readinessProbe = {
                      httpGet = {
                        path = "/v2/";
                        port = "http";
                      };
                      initialDelaySeconds = 2;
                      periodSeconds = 5;
                    };
                    livenessProbe = {
                      httpGet = {
                        path = "/v2/";
                        port = "http";
                      };
                      initialDelaySeconds = 10;
                      periodSeconds = 10;
                    };
                    resources = {
                      requests = {
                        cpu = "50m";
                        memory = "64Mi";
                      };
                      limits.memory = "256Mi";
                    };
                    securityContext = {
                      allowPrivilegeEscalation = false;
                      capabilities.drop = [ "ALL" ];
                    };
                  }
                ];
                volumes = [
                  {
                    name = "data";
                    persistentVolumeClaim.claimName = "registry-data";
                  }
                ];
              };
            };
          };
        }
        {
          apiVersion = "v1";
          kind = "Service";
          metadata = {
            name = "registry";
            namespace = "ate-system";
            labels.app = "registry";
          };
          spec = {
            selector.app = "registry";
            ports = [
              {
                name = "http";
                port = 5000;
                targetPort = "http";
                protocol = "TCP";
              }
            ];
          };
        }
        {
          apiVersion = "networking.k8s.io/v1";
          kind = "NetworkPolicy";
          metadata = {
            name = "registry";
            namespace = "ate-system";
          };
          spec = {
            podSelector.matchLabels.app = "registry";
            policyTypes = [ "Ingress" ];
            ingress = [
              {
                from = [
                  {
                    podSelector.matchLabels.app = "atelet";
                  }
                ];
                ports = [
                  {
                    protocol = "TCP";
                    port = "http";
                  }
                ];
              }
            ];
          };
        }
      ];

      # k3s is on demand, so both units below are wanted by k3s rather than by
      # multi-user.target: starting k3s also starts Substrate and the registry
      # tunnel, while a machine that never starts the cluster runs neither.
      #
      # A systemd --user unit cannot order itself after a system unit, so this
      # runs in the system manager with User= to get the k3s dependency while
      # still giving the process the developer's identity and kubeconfig access.
      systemd.services.agent-substrate-registry-tunnel = {
        description = "Loopback push tunnel to the Agent Substrate registry";
        wantedBy = [ "k3s.service" ];
        requires = [ "k3s.service" ];
        after = [ "k3s.service" ];
        partOf = [ "k3s.service" ];
        startLimitIntervalSec = 0;
        environment.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
        serviceConfig = {
          Type = "simple";
          User = "welociraptor";
          Group = "users";
          SupplementaryGroups = [ "k3s" ];
          ExecStart = "${pkgs.kubectl}/bin/kubectl -n ate-system port-forward --address 127.0.0.1 svc/registry 5000:5000";
          Restart = "always";
          RestartSec = 2;
          NoNewPrivileges = true;
          PrivateTmp = true;
        };
      };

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
