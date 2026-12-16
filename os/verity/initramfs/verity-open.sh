#!/bin/busybox sh
# verity-open.sh — open the rootfs through dm-verity, or explain why not.
# Sets ROOTDEV to the verity mapper device on success.
# Returns 0 verified, 1 unverified-but-allowed, 2 refused.

VERITY_POLICY="${VERITY_POLICY:-strict}"
VERITY_KEYS="${LRD_VERITY_KEYS:-/etc/lrd/keys/verity.pub.pem}"
VERITY_FLAG="${LRD_VERITY_FLAG:-/run/lrd/verity.json}"
VERITY_CONF="${LRD_VERITY_CONF:-/etc/lrd/verity.conf}"
VERITY_PINNED="${LRD_VERITY_PINNED:-/etc/lrd/verity.pinned}"
VERITY_STORE="${LRD_STORE:-/lrdstore}"
VERITY_MAPPER_DIR="${LRD_MAPPER_DIR:-/dev/mapper}"
VERITY_DEV=""

vlog() { echo "[verity] $*"; [ -w /dev/kmsg ] && echo "[verity] $*" > /dev/kmsg 2>/dev/null || true; }

verity_record() { # ok, tier, reason
  mkdir -p "$(dirname "$VERITY_FLAG")"
  printf '{"verified":%s,"tier":%s,"reason":%s,"slot":%s,"at":%s}\n' \
    "$1" "${2:-0}" "$(printf '%s' "${3:-}" | sed 's/"/\\"/g; s/^/"/; s/$/"/')" \
    "\"${SLOTC:-}\"" "\"$(date -Is)\"" > "$VERITY_FLAG"
}

verity_policy() {
  # cmdline wins, then the conf, then strict
  local cmdline p
  cmdline="${CMDLINE:-$(cat "${LRD_CMDLINE:-/proc/cmdline}" 2>/dev/null || true)}"
  p="$(printf '%s' "$cmdline" | tr ' ' '\n' | sed -n 's/^lrd\.verity=//p' | head -1)"
  [ -n "$p" ] && { echo "$p"; return; }
  [ -f "$VERITY_CONF" ] && {
    p="$(sed -n 's/^policy=//p' "$VERITY_CONF" | head -1)"
    [ -n "$p" ] && { echo "$p"; return; }
  }
  echo strict
}

verify_rsa_sig() {
  local key="$1" sig="$2" file="$3" bits expected actual
  [ -f "$key" ] && [ -f "$sig" ] && [ -f "$file" ] || return 1
  command -v openssl >/dev/null 2>&1 || return 1
  bits="$(openssl pkey -pubin -in "$key" -text -noout 2>/dev/null | sed -n 's/.*(\([0-9]*\) bit).*/\1/p' | head -1)"
  if [ -n "$bits" ] && [ "$bits" -gt 0 ] 2>/dev/null; then
    expected=$(( bits / 8 ))
    actual="$(wc -c < "$sig" | tr -d ' ')"
    [ "$actual" = "$expected" ] || return 1
  fi
  openssl dgst -sha256 -verify "$key" -signature "$sig" "$file" >/dev/null 2>&1
}

find_verity_meta() {
  local slot="$1" c
  for c in "$VERITY_STORE/verity/lrd-verity_${slot}.json" \
           "$VERITY_STORE/verity/lrd-verity_a.json" \
           "$VERITY_STORE/verity/lrd-verity_b.json"; do
    [ -f "$c" ] && { echo "$c"; return 0; }
  done
  return 1
}

resolve_hash_dev() {
  local base="$1" meta="$2" hash_rel meta_dir
  meta_dir="$(dirname "$meta")"
  hash_rel="$(sed -n 's/.*"hashPath":"\([^"]*\)".*/\1/p' "$meta" | head -1)"
  if [ -n "$hash_rel" ]; then
    [ -f "$hash_rel" ] && { echo "$hash_rel"; return 0; }
    [ -f "$meta_dir/$hash_rel" ] && { echo "$meta_dir/$hash_rel"; return 0; }
    [ -f "$VERITY_STORE/$hash_rel" ] && { echo "$VERITY_STORE/$hash_rel"; return 0; }
    [ -f "$(dirname "$base")/$hash_rel" ] && { echo "$(dirname "$base")/$hash_rel"; return 0; }
  fi
  echo "$base"
}

verity_open() {
  local img="$1" slot="$2"
  local policy; policy="$(verity_policy)"
  VERITY_DEV=""
  vlog "policy=$policy image=$img slot=$slot"

  [ "$policy" = off ] && { verity_record false 0 "policy=off"; vlog "disabled"; return 1; }

  local meta=""
  meta="$(find_verity_meta "$slot" || true)"

  if [ -z "$meta" ]; then
    vlog "no verity metadata"
    verity_record false 0 "no metadata"
    [ "$policy" = strict ] && return 2
    return 1
  fi

  local roothash hash_offset data_blocks
  roothash="$(sed -n 's/.*"rootHash":"\([^"]*\)".*/\1/p' "$meta" | head -1)"
  hash_offset="$(sed -n 's/.*"hashOffset":\([0-9]*\).*/\1/p' "$meta" | head -1)"
  data_blocks="$(sed -n 's/.*"dataBlocks":\([0-9]*\).*/\1/p' "$meta" | head -1)"
  [ -n "$roothash" ] && [ -n "$hash_offset" ] && [ -n "$data_blocks" ] || {
    vlog "metadata unparseable"
    verity_record false 0 "metadata unparseable"
    [ "$policy" = strict ] && return 2
    return 1
  }

  # ---------- Tier 1: the kernel verifies the PKCS#7 signature itself ----------
  local tier=0
  if [ -f "${meta}.p7s" ] && [ -r /sys/module/dm_verity/parameters/require_signatures ]; then
    local req; req="$(cat /sys/module/dm_verity/parameters/require_signatures 2>/dev/null)"
    if [ "$req" = Y ] || [ "$req" = y ]; then
      vlog "tier 1: kernel signature enforcement is on"
      tier=1
    fi
  fi

  # ---------- Tier 2: verify the metadata signature in userspace ----------
  local sig_ok=no
  if verify_rsa_sig "$VERITY_KEYS" "${meta}.sig" "$meta"; then
    sig_ok=yes
    [ "$tier" = 0 ] && tier=2
  else
    [ -f "${meta}.sig" ] && vlog "SIGNATURE INVALID"
  fi

  # ---------- Tier 3: pinned hash (explicit non-strict fallback only) ----------
  local pinned=no
  if [ "$policy" != "strict" ] && [ "$sig_ok" = no ] && [ -f "$VERITY_PINNED" ]; then
    if grep -q "$roothash" "$VERITY_PINNED" 2>/dev/null; then
      pinned=yes
      [ "$tier" = 0 ] && tier=3
    fi
  fi

  if [ "$sig_ok" = no ] && [ "$pinned" = no ]; then
    if [ "$policy" = strict ]; then
      vlog "unverified and policy=strict"
      verity_record false 0 "signature invalid or missing under policy=strict"
      return 2
    fi
    vlog "unverified — booting flagged"
    verity_record false 0 "signature invalid and no pinned hash"
    return 1
  fi

  # ---------- open ----------
  local mapper="lrdroot-${slot}"
  local hash_dev; hash_dev="$(resolve_hash_dev "$img" "$meta")"
  local p7s=""
  [ "$sig_ok" = yes ] && [ "$tier" = 1 ] && [ -f "${meta}.p7s" ] && p7s="${meta}.p7s"

  veritysetup open "$img" "$mapper" "$hash_dev" "$roothash" \
      --hash-offset="$hash_offset" \
      --data-blocks="$data_blocks" \
      --data-block-size=4096 --hash-block-size=4096 \
      --fec-roots=2 \
      --panic-on-corruption \
      ${p7s:+--root-hash-signature="$p7s"} \
      2>&1 | tail -2 || true

  if [ ! -e "$VERITY_MAPPER_DIR/$mapper" ]; then
    vlog "veritysetup open FAILED"
    VERITY_DEV=""
    verity_record false "$tier" "open failed"
    [ "$policy" = strict ] && return 2
    return 1
  fi

  VERITY_DEV="$VERITY_MAPPER_DIR/$mapper"
  ROOTDEV="$VERITY_DEV"
  vlog "opened $ROOTDEV via tier $tier"
  verity_record true "$tier" "$([ "$tier" = 1 ] && echo kernel-verified || { [ "$tier" = 2 ] && echo initramfs-verified || echo pinned-hash; })"
  return 0
}

crypt_then_verity_open() {
  local img="$1" slot="$2"
  local policy; policy="$(verity_policy)"
  VERITY_DEV=""
  vlog "policy=$policy image=$img slot=$slot"

  [ "$policy" = off ] && { verity_record false 0 "policy=off"; return 1; }

  local meta=""
  meta="$(find_verity_meta "$slot" || true)"
  if [ -z "$meta" ] || [ ! -f "$meta" ]; then
    vlog "no verity metadata"
    verity_record false 0 "no metadata"
    [ "$policy" = strict ] && return 2
    return 1
  fi

  local tier=0
  if [ -f "${meta}.p7s" ] && [ -r /sys/module/dm_verity/parameters/require_signatures ]; then
    local req; req="$(cat /sys/module/dm_verity/parameters/require_signatures 2>/dev/null)"
    if [ "$req" = Y ] || [ "$req" = y ]; then
      tier=1
    fi
  fi

  # signature first: never unlock or mount with an untrusted root hash
  local sig_ok=no
  if verify_rsa_sig "$VERITY_KEYS" "${meta}.sig" "$meta"; then
    sig_ok=yes
    [ "$tier" = 0 ] && tier=2
  else
    [ -f "${meta}.sig" ] && vlog "SIGNATURE INVALID"
  fi

  local pinned=no
  local roothash hash_offset data_blocks layout
  roothash="$(sed -n 's/.*"rootHash":"\([^"]*\)".*/\1/p' "$meta" | head -1)"
  hash_offset="$(sed -n 's/.*"hashOffset":\([0-9]*\).*/\1/p' "$meta" | head -1)"
  data_blocks="$(sed -n 's/.*"dataBlocks":\([0-9]*\).*/\1/p' "$meta" | head -1)"
  layout="$(sed -n 's/.*"layout":"\([^"]*\)".*/\1/p' "$meta" | head -1)"
  [ -n "$roothash" ] && [ -n "$hash_offset" ] && [ -n "$data_blocks" ] || {
    vlog "metadata unparseable"
    verity_record false 0 "metadata unparseable"
    [ "$policy" = strict ] && return 2
    return 1
  }

  if [ "$policy" != "strict" ] && [ "$sig_ok" = no ] && [ -f "$VERITY_PINNED" ]; then
    grep -q "$roothash" "$VERITY_PINNED" 2>/dev/null && { pinned=yes; [ "$tier" = 0 ] && tier=3; }
  fi

  if [ "$sig_ok" = no ] && [ "$pinned" = no ]; then
    vlog "metadata signature missing/invalid under policy=$policy"
    verity_record false 0 "signature invalid or missing"
    [ "$policy" = strict ] && return 2
    return 1
  fi

  local meta_ri cmdline_ri imm_ri
  meta_ri="$(sed -n 's/.*"rollbackIndex":\([0-9]*\).*/\1/p' "$meta" | head -1)"
  meta_ri="${meta_ri:-0}"
  cmdline_ri="$(printf '%s' "${CMDLINE:-$(cat "${LRD_CMDLINE:-/proc/cmdline}" 2>/dev/null || true)}" | tr ' ' '\n' | sed -n -e 's/^lrd\.rollback_index=//p' -e 's/^androidboot\.vbmeta\.rollback_index=//p' | sort -n | tail -1 || true)"
  cmdline_ri="${cmdline_ri:-0}"
  imm_ri="${LRD_ROLLBACK_MIN:-0}"
  [ "$cmdline_ri" -gt "$imm_ri" ] 2>/dev/null && imm_ri="$cmdline_ri"
  if [ "$imm_ri" -gt 0 ] 2>/dev/null && [ "$meta_ri" -lt "$imm_ri" ] 2>/dev/null; then
    vlog "ANTI-ROLLBACK REJECT: metadata rollbackIndex=$meta_ri < immutable floor=$imm_ri"
    verity_record false 0 "anti-rollback floor violation"
    [ "$policy" = strict ] && return 2
    return 1
  fi

  # ---- unlock if this is a LUKS layout ----
  local base="$img"
  if [ "$layout" = "luks2+verity-inside" ]; then
    if ! cryptsetup isLuks --header "$img" 2>/dev/null; then
      vlog "metadata says luks but the image is not LUKS"
      verity_record false 0 "not a luks image"
      [ "$policy" = strict ] && return 2
      return 1
    fi
    local pf=""
    for c in "$VERITY_STORE/luks_${slot}.key" "$VERITY_STORE/luks.key" "$VERITY_STORE/keys/luks_${slot}.key"; do
      [ -f "$c" ] && { pf="$c"; break; }
    done
    vlog "unlocking LUKS2"
    if [ -n "$pf" ]; then
      cryptsetup luksOpen "$img" "lrdcrypt-${slot}" --key-file "$pf" --header "$img" || {
        vlog "unlock failed with the key file"
        verity_record false 0 "luks unlock failed"
        [ "$policy" = strict ] && return 2
        return 1
      }
    else
      echo
      echo "  LibreDroid: enter the disk passphrase for slot $slot"
      cryptsetup luksOpen "$img" "lrdcrypt-${slot}" --header "$img" || {
        vlog "unlock failed"
        verity_record false 0 "luks unlock failed"
        [ "$policy" = strict ] && return 2
        return 1
      }
    fi
    base="$VERITY_MAPPER_DIR/lrdcrypt-${slot}"
  fi

  # ---- verity on top of the plaintext ----
  local mapper="lrdroot-${slot}"
  local hash_dev; hash_dev="$(resolve_hash_dev "$base" "$meta")"
  local p7s=""
  [ "$sig_ok" = yes ] && [ "$tier" = 1 ] && [ -f "${meta}.p7s" ] && p7s="${meta}.p7s"

  veritysetup open "$base" "$mapper" "$hash_dev" "$roothash" \
    --hash-offset="$hash_offset" --data-blocks="$data_blocks" \
    --data-block-size=4096 --hash-block-size=4096 \
    --fec-roots=2 --panic-on-corruption \
    ${p7s:+--root-hash-signature="$p7s"} \
    2>&1 | tail -2 || true

  if [ -e "$VERITY_MAPPER_DIR/$mapper" ]; then
    VERITY_DEV="$VERITY_MAPPER_DIR/$mapper"
    ROOTDEV="$VERITY_DEV"
    vlog "verified and mounted via $ROOTDEV (tier $tier)"
    verity_record true "$tier" "$([ "$layout" = "luks2+verity-inside" ] && echo luks+verity || echo verity-only)"
    return 0
  fi

  vlog "veritysetup open failed"
  VERITY_DEV=""
  verity_record false "$tier" "veritysetup open failed"
  [ "$policy" = strict ] && return 2
  ROOTDEV="$base"
  return 1
}
