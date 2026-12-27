#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$(dirname "$0")/../justfile" "$work"
cd "$work"
system=$(nix eval --raw --impure --expr builtins.currentSystem)
printf '"%s"\n' "$system" >first.nix
cat >flake.nix <<EOF
{
  outputs = { self }: {
    nixosConfigurations = {
      first.pkgs.stdenv.hostPlatform.system = import ./first.nix;
      foreign.pkgs.stdenv.hostPlatform.system = "other-linux";
      last.pkgs.stdenv.hostPlatform.system = "$system";
    };
  };
}
EOF

nix() {
    case "$1:$2" in
        eval:*) command nix "$@" ;;
        build:*)
            local host=${!#}
            host=${host#.#nixosConfigurations.}
            host=${host%%.*}
            if [[ " $* " == *" --print-out-paths "* ]]; then
                echo "/nix/store/$host"
            else
                echo "build $host" >>trace
                [[ "$FAIL" != "build $host" ]]
            fi
            ;;
        run:nixpkgs#nix-output-monitor) cat ;;
        run:nixpkgs#attic-client)
            echo "$4 $5 $6" >>trace
            [[ "$FAIL" != "push $6" ]]
            ;;
        *) return 1 ;;
    esac
}
export -f nix

check() {
    local status=0
    : >trace
    FAIL="$1" just build_cache test-cache </dev/null >log 2>&1 || status=$?
    if [[ "$status" != "$2" ]] || ! diff -u - trace; then
        cat log >&2
        exit 1
    fi
}

both='build first
push test-cache /nix/store/first
build last
push test-cache /nix/store/last'
check "" 0 <<<"$both"
check "push /nix/store/first" 1 <<<"$both"
check "build first" 1 <<EOF
build first
build last
push test-cache /nix/store/last
EOF
echo 'throw "broken platform"' >first.nix
check "" 1 <<EOF
build last
push test-cache /nix/store/last
EOF
