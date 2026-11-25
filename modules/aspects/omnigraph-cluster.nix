{
  # Omnigraph serves the loa cluster from the same in-cluster RustFS that
  # Agent Substrate's kind profile deploys for actor snapshots. One store, two
  # buckets: `omnigraph` here and `ate-snapshots` there.
  #
  # Substrate owns RustFS, its bucket-init Job and the bundled PostgreSQL, so
  # this aspect only adds the Omnigraph deployment on top. That is why the host
  # no longer runs rustfs or omnigraph-server as systemd services: they would
  # duplicate the store and fight over the same data.
  #
  # The kind profile's RustFS credentials are the fixed `rustfsadmin` pair, so
  # this stage reuses them. Replace them with a Secret once the Substrate
  # manifests stop hardcoding them; a local single-node development cluster
  # should not be the place to invent a credential split.
  #
  # The server binds host loopback through `hostNetwork`, preserving the
  # existing `loa-served` target at http://127.0.0.1:8080 without exposing a
  # NodePort on the LAN. The one-time cluster apply cannot run while the server
  # holds the root, so:
  #
  #   sudo k3s kubectl -n ate-system scale deployment omnigraph-server --replicas=0
  #   sudo k3s kubectl -n ate-system port-forward svc/rustfs 9000:9000
  #   # in another shell
  #   export AWS_ACCESS_KEY_ID=rustfsadmin AWS_SECRET_ACCESS_KEY=rustfsadmin
  #   export AWS_REGION=us-east-1 AWS_ENDPOINT_URL_S3=http://127.0.0.1:9000
  #   export AWS_S3_FORCE_PATH_STYLE=true AWS_ALLOW_HTTP=true
  #   omnigraph cluster plan  --target s3://omnigraph/loa --config ~/Repositories/loa
  #   omnigraph cluster apply --target s3://omnigraph/loa --config ~/Repositories/loa
  #   sudo k3s kubectl -n ate-system scale deployment omnigraph-server --replicas=1
  #   omnigraph load --data seed.jsonl --mode merge --target loa-served --graph loa
  #
  # Data writes afterwards go through `loa-served`; only this initial apply
  # needs direct S3 access.
  flake.modules.nixos.omnigraph-cluster =
    { pkgs, ... }:
    let
      omnigraph = pkgs.callPackage ./omnigraph/_package.nix { };
      image = pkgs.callPackage ./omnigraph/_image.nix { inherit omnigraph; };
      imageRef = "omnigraph-server:${omnigraph.version}";

      s3Env = endpoint: [
        {
          name = "AWS_REGION";
          value = "us-east-1";
        }
        {
          name = "AWS_ACCESS_KEY_ID";
          value = "rustfsadmin";
        }
        {
          name = "AWS_SECRET_ACCESS_KEY";
          value = "rustfsadmin";
        }
        {
          name = "AWS_ENDPOINT_URL";
          value = endpoint;
        }
        {
          name = "AWS_ENDPOINT_URL_S3";
          value = endpoint;
        }
        {
          name = "AWS_S3_FORCE_PATH_STYLE";
          value = "true";
        }
        {
          name = "AWS_ALLOW_HTTP";
          value = "true";
        }
      ];
    in
    {
      services.k3s.images = [ image ];

      services.k3s.manifests.omnigraph-server.content = [
        {
          apiVersion = "v1";
          kind = "Namespace";
          metadata.name = "ate-system";
        }
        {
          apiVersion = "apps/v1";
          kind = "Deployment";
          metadata = {
            name = "omnigraph-server";
            namespace = "ate-system";
            labels.app = "omnigraph-server";
          };
          spec = {
            replicas = 1;
            # hostNetwork binds 127.0.0.1:8080, so two pods cannot overlap.
            strategy.type = "Recreate";
            selector.matchLabels.app = "omnigraph-server";
            template = {
              metadata.labels.app = "omnigraph-server";
              spec = {
                hostNetwork = true;
                dnsPolicy = "ClusterFirstWithHostNet";
                automountServiceAccountToken = false;
                terminationGracePeriodSeconds = 60;
                securityContext = {
                  runAsNonRoot = true;
                  runAsUser = 65534;
                  runAsGroup = 65534;
                  fsGroup = 65534;
                };
                initContainers = [
                  {
                    name = "create-bucket";
                    image = "amazon/aws-cli:2.38.5@sha256:c8156a0e74e13929a42d7e60f0d4e14e7d28d980cd21822505d4bff80e5460c1";
                    imagePullPolicy = "IfNotPresent";
                    env = s3Env "http://rustfs.ate-system.svc:9000" ++ [
                      {
                        name = "HOME";
                        value = "/tmp";
                      }
                    ];
                    command = [
                      "/bin/sh"
                      "-c"
                      ''
                        set -eu
                        for i in $(seq 1 120); do
                          if aws s3api head-bucket --bucket omnigraph 2>/dev/null; then
                            exit 0
                          fi
                          if aws s3api create-bucket --bucket omnigraph 2>/dev/null; then
                            exit 0
                          fi
                          sleep 5
                        done
                        echo "timed out waiting for RustFS" >&2
                        exit 1
                      ''
                    ];
                    securityContext = {
                      allowPrivilegeEscalation = false;
                      readOnlyRootFilesystem = true;
                      capabilities.drop = [ "ALL" ];
                    };
                    volumeMounts = [
                      {
                        name = "tmp";
                        mountPath = "/tmp";
                      }
                    ];
                  }
                ];
                containers = [
                  {
                    name = "omnigraph-server";
                    image = imageRef;
                    imagePullPolicy = "IfNotPresent";
                    args = [
                      "--cluster"
                      "s3://omnigraph/loa"
                      "--bind"
                      "127.0.0.1:8080"
                      "--unauthenticated"
                    ];
                    env = s3Env "http://rustfs.ate-system.svc:9000";
                    ports = [
                      {
                        name = "http";
                        containerPort = 8080;
                        protocol = "TCP";
                      }
                    ];
                    startupProbe = {
                      httpGet = {
                        host = "127.0.0.1";
                        path = "/healthz";
                        port = 8080;
                      };
                      failureThreshold = 60;
                      periodSeconds = 5;
                    };
                    readinessProbe = {
                      httpGet = {
                        host = "127.0.0.1";
                        path = "/readyz";
                        port = 8080;
                      };
                      failureThreshold = 30;
                      periodSeconds = 5;
                    };
                    livenessProbe = {
                      httpGet = {
                        host = "127.0.0.1";
                        path = "/healthz";
                        port = 8080;
                      };
                      failureThreshold = 6;
                      periodSeconds = 10;
                    };
                    resources = {
                      requests = {
                        cpu = "100m";
                        memory = "256Mi";
                      };
                      limits.memory = "1Gi";
                    };
                    securityContext = {
                      allowPrivilegeEscalation = false;
                      readOnlyRootFilesystem = true;
                      capabilities.drop = [ "ALL" ];
                    };
                    volumeMounts = [
                      {
                        name = "tmp";
                        mountPath = "/tmp";
                      }
                    ];
                  }
                ];
                volumes = [
                  {
                    name = "tmp";
                    emptyDir = { };
                  }
                ];
              };
            };
          };
        }
        {
          # Substrate's default-deny in ate-system admits RustFS only from its
          # own control plane; this adds the Omnigraph bucket init and server.
          apiVersion = "networking.k8s.io/v1";
          kind = "NetworkPolicy";
          metadata = {
            name = "rustfs-omnigraph";
            namespace = "ate-system";
          };
          spec = {
            podSelector.matchLabels.app = "rustfs";
            policyTypes = [ "Ingress" ];
            ingress = [
              {
                from = [
                  {
                    podSelector.matchLabels.app = "omnigraph-server";
                  }
                ];
                ports = [
                  {
                    protocol = "TCP";
                    port = "api";
                  }
                ];
              }
            ];
          };
        }
      ];
    };
}
