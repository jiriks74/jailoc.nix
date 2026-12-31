{
  lib,
  stdenv,
  buildGoModule,
  fetchFromGitHub,
  installShellFiles,
  git,
  cacert,
  bash,
  coreutils,
  gnugrep,
  gnused,
  util-linux,
  versionCheckHook,
  go-microvm-runner,
  libkrun,
  libkrunfw,
}:
assert lib.assertMsg (libkrun ? init) "jailoc needs jailoc's libkrun from pkgs/libkrun, not nixpkgs' libkrun";
  buildGoModule (finalAttrs: {
    pname = "jailoc";
    version = "2.14.0";

    src = fetchFromGitHub {
      owner = "seznam";
      repo = "jailoc";
      tag = "v${finalAttrs.version}";
      hash = "sha256-WEgQzvEqMrHOvXKRW64U27G4t6eMhhZbbHHJStG+q5o=";
    };

    vendorHash = "sha256-GWc4i6/Oh413q2rfdBNE7TNu34k0vUU8/b9kx801/6w=";

    subPackages = ["cmd/jailoc"];

    env.CGO_ENABLED = 0;

    postPatch = ''
      # The VM test harness resets PATH; keep its stubs before the Nix tools.
      substituteInPlace internal/vm/init_test.go \
        --replace-fail 'h.bin + ":/usr/bin:/bin"' 'h.bin + ":${lib.makeBinPath [coreutils gnused]}"'
      substituteInPlace internal/guest/services_linux_test.go \
        --replace-fail '"PATH=/usr/bin:/bin"' '"PATH=${lib.makeBinPath [bash coreutils util-linux]}"'
      substituteInPlace internal/guest/session/holder_test.go \
        --replace-fail '"/bin/sleep"' '"${lib.getExe' coreutils "sleep"}"'
      substituteInPlace internal/cmd/proxyresolve_unix_test.go \
        --replace-fail 'string(os.PathListSeparator) + "/usr/bin:/bin"' 'string(os.PathListSeparator) + "${lib.makeBinPath [coreutils gnugrep]}"'
    '';

    ldflags = [
      "-s"
      "-w"
      # Version without a v, as in jailoc's GoReleaser {{.Version}}.
      "-X main.version=${finalAttrs.version}"
      "-X main.commit=${finalAttrs.src.tag}"
      "-X github.com/seznam/jailoc/internal/cmd.defaultVMRunner=${lib.getExe go-microvm-runner}"
      "-X github.com/seznam/jailoc/internal/cmd.defaultVMLibDir=${lib.makeLibraryPath [libkrun libkrunfw]}"
    ];

    preBuild = ''
      # The runner must come from the go-microvm revision jailoc's go.mod pins.
      replace=$(grep -E '^replace github.com/stacklok/go-microvm ' go.mod || true)
      if [[ ! $replace =~ =\>\ github.com/${go-microvm-runner.src.owner}/${go-microvm-runner.src.repo}\ v[^\ ]*-${builtins.substring 0 12 go-microvm-runner.src.rev}$ ]]; then
        echo "error: go.mod has '$replace', expected ${go-microvm-runner.src.owner}/${go-microvm-runner.src.repo} at ${go-microvm-runner.src.rev}; update pkgs/go-microvm-runner/package.nix" >&2
        exit 1
      fi
      # Embed jailoc-guest for linux/arm64 and linux/amd64, as GoReleaser does.
      go generate ./internal/guestbin
    '';
    # The vendored-modules derivation runs preBuild too, before vendor/ exists.
    overrideModAttrs = _: {preBuild = "";};

    checkPhase = ''
      runHook preCheck
      # Like upstream CI: all packages, without the runtime -X ldflags.
      go test -vet=off $checkFlags ./...
      runHook postCheck
    '';
    preCheck = ''
      export HOME=$(mktemp -d)
      # The guest accepts plain PEM bundles, without NSS certificate labels.
      awk '/^-----BEGIN CERTIFICATE-----$/,/^-----END CERTIFICATE-----$/' \
        ${cacert}/etc/ssl/certs/ca-bundle.crt > "$TMPDIR/jailoc-ca-bundle.crt"
      export SSL_CERT_FILE="$TMPDIR/jailoc-ca-bundle.crt"
    '';
    # Sandbox-only failures, not jailoc bugs:
    # - TestConfinedRunnerAccess/read_dynamic_loader_cache: /etc/ld.so.cache does not exist
    #   in the Nix sandbox, where binaries resolve libraries via RPATH/RUNPATH.
    # - TestReplaceExecutable/strips_setuid_bits: Nix's syscall filter rejects the
    #   fixture's setuid/setgid chmod before the replacement code runs.
    checkFlags = ["-skip=^(TestConfinedRunnerAccess|TestReplaceExecutable)$/^(read_dynamic_loader_cache|strips_setuid_bits)$"];

    doInstallCheck = true;
    nativeInstallCheckInputs = [versionCheckHook];
    versionCheckProgramArg = "--version";
    postInstallCheck = ''
      grep -qF ${lib.getExe go-microvm-runner} $out/bin/jailoc || { echo "error: jailoc does not embed the runner path" >&2; exit 1; }
    '';

    nativeBuildInputs = [installShellFiles git cacert];

    postInstall = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
      installShellCompletion --cmd jailoc \
        --bash <($out/bin/jailoc completion bash) \
        --fish <($out/bin/jailoc completion fish) \
        --zsh <($out/bin/jailoc completion zsh)
    '';

    passthru.runtime = {
      inherit go-microvm-runner libkrun libkrunfw;
      inherit (libkrun) init;
    };

    meta = {
      description = "Manage sandboxed environments for headless OpenCode coding agents";
      homepage = "https://github.com/seznam/jailoc";
      changelog = "https://github.com/seznam/jailoc/releases/tag/v${finalAttrs.version}";
      license = lib.licenses.mit;
      mainProgram = "jailoc";
      platforms = [
        "x86_64-linux"
        "aarch64-linux"
      ];
    };
  })
