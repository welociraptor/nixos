{
  lib,
  stdenv,
  fetchurl,
}:
let
  version = "1.0.1";
in
stdenv.mkDerivation {
  pname = "kagent";
  inherit version;

  # Upstream publishes the CLI as a static Go binary, one asset per
  # platform. Pull the linux-amd64 asset directly rather than building the
  # whole Go monorepo for a 100 MB command-line client.
  src = fetchurl {
    url = "https://github.com/kagent-dev/kagent/releases/download/v${version}/kagent-linux-amd64";
    hash = "sha256-8YgYKq9EXlcHq400WPOU+jD4dcwXhuxPEqMLn6Co138=";
  };

  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/kagent
    runHook postInstall
  '';

  meta = {
    description = "Command line tool for the kagent Kubernetes AI agent framework";
    homepage = "https://kagent.dev/";
    license = lib.licenses.asl20;
    mainProgram = "kagent";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
