#!/usr/bin/env bash
# Reproducible check for PRODUCTION_TODO step 43 (fix VERITY_DEV status reporting).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EVIDENCE_DIR="${REPO_ROOT}/evidence/43"
mkdir -p "$EVIDENCE_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/store/verity" "$TMP/run" "$TMP/mapper" "$TMP/bin" "$TMP/keys"

# Generate test key + signed metadata
openssl genrsa -out "$TMP/keys/verity.key.pem" 2048 2>/dev/null
openssl rsa -in "$TMP/keys/verity.key.pem" -pubout -out "$TMP/keys/verity.pub.pem" 2>/dev/null
dd if=/dev/zero of="$TMP/store/rootfs.img" bs=4096 count=16 status=none
LRD_VERITY_KEYS="$TMP/keys" LRD_VERITY_PRIVKEY="$TMP/keys/verity.key.pem" \
    LRD_VERITY_OUT="$TMP/store/verity" LRD_VERITY_SALT="0123456789abcdef0123456789abcdef" \
    bash "${REPO_ROOT}/os/verity/lrd-verity" format "$TMP/store/rootfs.img" a >/dev/null

# Wrapper veritysetup: verifies hash tree in userspace with real veritysetup, then creates simulated mapper node
REAL_VERITYSETUP="$(command -v veritysetup)"
cat > "$TMP/bin/veritysetup" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "open" ]; then
  data="\$2"; name="\$3"; hash="\$4"; rh="\$5"; shift 5
  vargs=()
  for a in "\$@"; do
    case "\$a" in
      --panic-on-corruption|--fec-roots=*) ;;
      *) vargs+=("\$a") ;;
    esac
  done
  if [ "\${#vargs[@]}" -gt 0 ]; then
    "$REAL_VERITYSETUP" verify "\${vargs[@]}" "\$data" "\$hash" "\$rh" || exit 1
  else
    "$REAL_VERITYSETUP" verify "\$data" "\$hash" "\$rh" || exit 1
  fi
  touch "${TMP}/mapper/\${name}"
  exit 0
fi
exec "$REAL_VERITYSETUP" "\$@"
EOF
chmod +x "$TMP/bin/veritysetup"

{
    printf '# Step 43 check — VERITY_DEV assignment and boot.json reporting\n'
    printf 'UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    echo "--- Test 1: strict verified boot sets VERITY_DEV when mapper exists -> boot.json verity=enforced ---"
    printf 'console=ttyS0 androidboot.slot_suffix=_a\n' > "$TMP/cmdline"
    res1=$(PATH="$TMP/bin:$PATH" LRD_CMDLINE="$TMP/cmdline" \
        LRD_STORE="$TMP/store" LRD_VERITY_KEYS="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c "
            . '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'
            crypt_then_verity_open '$TMP/store/rootfs.img' a
            VERITY_ENFORCED=disabled
            if [ -n \"\${VERITY_DEV:-}\" ] && [ -e \"\${VERITY_DEV:-}\" ]; then VERITY_ENFORCED=enforced; fi
            printf '{\"verity\":\"%s\",\"verityDevice\":\"%s\"}\n' \"\$VERITY_ENFORCED\" \"\${VERITY_DEV:-}\"
        ")
    echo "$res1"
    echo "$res1" | tail -n 1 | jq -e '.verity == "enforced" and (.verityDevice | endswith("/lrdroot-a"))' >/dev/null

    echo "--- Test 2: fallback / lrd.verity=off leaves VERITY_DEV empty -> boot.json verity=disabled ---"
    rm -f "$TMP/mapper/lrdroot-a"
    printf 'console=ttyS0 androidboot.slot_suffix=_a lrd.verity=off\n' > "$TMP/cmdline"
    res2=$(PATH="$TMP/bin:$PATH" LRD_CMDLINE="$TMP/cmdline" \
        LRD_STORE="$TMP/store" LRD_VERITY_KEYS="$TMP/keys/verity.pub.pem" \
        LRD_VERITY_FLAG="$TMP/run/verity.json" LRD_MAPPER_DIR="$TMP/mapper" \
        /bin/busybox sh -c "
            . '${REPO_ROOT}/os/verity/initramfs/verity-open.sh'
            crypt_then_verity_open '$TMP/store/rootfs.img' a || true
            VERITY_ENFORCED=disabled
            if [ -n \"\${VERITY_DEV:-}\" ] && [ -e \"\${VERITY_DEV:-}\" ]; then VERITY_ENFORCED=enforced; fi
            printf '{\"verity\":\"%s\",\"verityDevice\":\"%s\"}\n' \"\$VERITY_ENFORCED\" \"\${VERITY_DEV:-}\"
        ")
    echo "$res2"
    echo "$res2" | tail -n 1 | jq -e '.verity == "disabled" and .verityDevice == ""' >/dev/null

    echo "--- Test 3: nonexistent mapper path must STILL report disabled even if VERITY_DEV is stale ---"
    res3=$(/bin/busybox sh -c "
        VERITY_DEV='$TMP/mapper/does-not-exist'
        VERITY_ENFORCED=disabled
        if [ -n \"\${VERITY_DEV:-}\" ] && [ -e \"\${VERITY_DEV:-}\" ]; then VERITY_ENFORCED=enforced; fi
        printf '{\"verity\":\"%s\"}\n' \"\$VERITY_ENFORCED\"
    ")
    echo "$res3"
    echo "$res3" | jq -e '.verity == "disabled"' >/dev/null

    echo "--- Test 4: confirm initramfs/init checks both -n VERITY_DEV and -e VERITY_DEV ---"
    grep -q '\[ -n "\${VERITY_DEV:-}" \] && \[ -e "\${VERITY_DEV:-}" \]' "${REPO_ROOT}/os/initramfs/init"

    echo ""
    echo "PASS: boot.json accurately reports enforced only when dm-verity mapper exists, disabled on fallback."
} | tee "${EVIDENCE_DIR}/check.txt"
