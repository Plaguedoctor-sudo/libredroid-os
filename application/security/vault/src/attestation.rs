//! Hardware remote attestation (TPM 2.0 quote generation and verification).
//! Uses `/dev/tpmrm0` via `tpm2_quote` / `tpm2_checkquote` with caller-supplied nonce
//! freshness and replay tracking. Fails closed when hardware TPM2 is unavailable.

use std::collections::HashSet;
use std::fs;
use std::path::Path;
use std::process::Command;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Tpm2Quote {
    pub pcr_selection: String,
    pub ak_public_pem_or_tpmt: Vec<u8>,
    pub attest_message: Vec<u8>,
    pub signature: Vec<u8>,
    pub nonce: Vec<u8>,
    pub generated_unix_ms: u64,
}

static SEEN_NONCES: Mutex<Option<HashSet<Vec<u8>>>> = Mutex::new(None);

pub struct HardwareAttestation;

impl HardwareAttestation {
    pub const TPM_RM_DEV: &'static str = "/dev/tpmrm0";
    pub const DEFAULT_PCR_SELECTION: &'static str = "sha256:0,4,7,9";

    fn hex_encode(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{:02x}", b)).collect()
    }

    fn require_tpm2_device() -> Result<(), &'static str> {
        if !Path::new(Self::TPM_RM_DEV).exists() {
            return Err("TPM 2.0 resource manager /dev/tpmrm0 is not present");
        }
        Ok(())
    }

    /// Generates a real TPM 2.0 quote via `tpm2_quote` bound to `/dev/tpmrm0`.
    pub fn generate_quote(ak_ctx: &Path, pcr_selection: &str, nonce: &[u8]) -> Result<Tpm2Quote, &'static str> {
        Self::require_tpm2_device()?;
        if nonce.len() < 16 {
            return Err("Nonce must be at least 16 bytes for replay protection");
        }

        let work = std::env::temp_dir().join(format!(
            "lrd-quote-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
        ));
        fs::create_dir_all(&work).map_err(|_| "Failed to create temporary quote directory")?;

        let msg_path = work.join("quote.msg");
        let sig_path = work.join("quote.sig");
        let ak_pub_path = work.join("ak.pub");
        let nonce_hex = Self::hex_encode(nonce);

        let read_pub = Command::new("tpm2_readpublic")
            .arg("-c")
            .arg(ak_ctx)
            .arg("-o")
            .arg(&ak_pub_path)
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();

        let pub_ok = matches!(read_pub, Ok(ref out) if out.status.success());
        if !pub_ok {
            let _ = fs::remove_dir_all(&work);
            return Err("tpm2_readpublic failed against /dev/tpmrm0");
        }

        let quote_out = Command::new("tpm2_quote")
            .arg("-c")
            .arg(ak_ctx)
            .arg("-l")
            .arg(pcr_selection)
            .arg("-q")
            .arg(&nonce_hex)
            .arg("-m")
            .arg(&msg_path)
            .arg("-s")
            .arg(&sig_path)
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();

        let res = match quote_out {
            Ok(out) if out.status.success() => {
                let attest_message = fs::read(&msg_path).map_err(|_| "Failed reading TPMS_ATTEST message")?;
                let signature = fs::read(&sig_path).map_err(|_| "Failed reading TPMT_SIGNATURE")?;
                let ak_pub = fs::read(&ak_pub_path).map_err(|_| "Failed reading AK public key")?;
                let generated_unix_ms = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_millis() as u64)
                    .unwrap_or(0);
                Ok(Tpm2Quote {
                    pcr_selection: pcr_selection.to_string(),
                    ak_public_pem_or_tpmt: ak_pub,
                    attest_message,
                    signature,
                    nonce: nonce.to_vec(),
                    generated_unix_ms,
                })
            }
            _ => Err("tpm2_quote execution failed on /dev/tpmrm0"),
        };

        let _ = fs::remove_dir_all(&work);
        res
    }

    /// Verifies a TPM 2.0 quote against a pinned AK public key and expected fresh nonce.
    /// Rejects stale or replayed nonces even when signature and PCRs match.
    pub fn verify_quote(
        quote: &Tpm2Quote,
        pinned_ak_pub: &[u8],
        expected_nonce: &[u8],
    ) -> Result<bool, &'static str> {
        if expected_nonce.len() < 16 || quote.nonce != expected_nonce {
            return Err("Nonce mismatch or insufficient entropy");
        }
        if quote.ak_public_pem_or_tpmt != pinned_ak_pub {
            return Err("Untrusted Attestation Key: does not match pinned AK");
        }

        // Enforce nonce single-use replay rejection
        {
            let mut guard = SEEN_NONCES.lock().map_err(|_| "Nonce cache lock poisoned")?;
            let set = guard.get_or_insert_with(HashSet::new);
            if set.contains(expected_nonce) {
                return Err("Nonce replay detected: stale nonce already consumed");
            }
            set.insert(expected_nonce.to_vec());
        }

        let work = std::env::temp_dir().join(format!(
            "lrd-verify-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
        ));
        fs::create_dir_all(&work).map_err(|_| "Failed to create temporary verification directory")?;

        let pub_path = work.join("pinned_ak.pub");
        let msg_path = work.join("quote.msg");
        let sig_path = work.join("quote.sig");

        if fs::write(&pub_path, pinned_ak_pub).is_err()
            || fs::write(&msg_path, &quote.attest_message).is_err()
            || fs::write(&sig_path, &quote.signature).is_err()
        {
            let _ = fs::remove_dir_all(&work);
            return Err("Failed staging quote verification artifacts");
        }

        let nonce_hex = Self::hex_encode(expected_nonce);
        let check = Command::new("tpm2_checkquote")
            .arg("-u")
            .arg(&pub_path)
            .arg("-m")
            .arg(&msg_path)
            .arg("-s")
            .arg(&sig_path)
            .arg("-q")
            .arg(&nonce_hex)
            .output();

        let _ = fs::remove_dir_all(&work);
        match check {
            Ok(out) if out.status.success() => Ok(true),
            _ => Err("tpm2_checkquote cryptographic signature or nonce verification failed"),
        }
    }
}
