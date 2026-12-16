//! TPM 2.0 PCR sealing and hardware unwrap via `/dev/tpmrm0` and `tpm2-tools`.
//! Fails closed when no hardware TPM 2.0 resource manager is present.

use std::fs;
use std::path::Path;
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

pub struct Tpm2Vault;

impl Tpm2Vault {
    pub const TPM_RM_DEV: &'static str = "/dev/tpmrm0";
    pub const PCR_FIRMWARE: u32 = 0;
    pub const PCR_BOOT_LOADER: u32 = 4;
    pub const PCR_SYSTEM_INTEGRITY: u32 = 7;

    fn require_tpm2() -> Result<(), &'static str> {
        if !Path::new(Self::TPM_RM_DEV).exists() {
            return Err("Hardware TPM 2.0 device /dev/tpmrm0 unavailable");
        }
        Ok(())
    }

    /// Reads the live SHA-256 digest of a TPM 2.0 PCR from `/dev/tpmrm0`.
    pub fn read_pcr(pcr_index: u32) -> Result<Vec<u8>, &'static str> {
        Self::require_tpm2()?;
        let out = Command::new("tpm2_pcrread")
            .arg(format!("sha256:{}", pcr_index))
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output()
            .map_err(|_| "Failed to invoke tpm2_pcrread")?;
        if !out.status.success() {
            return Err("tpm2_pcrread failed on /dev/tpmrm0");
        }
        Ok(out.stdout)
    }

    /// Seals a secret to a TPM 2.0 PCR policy using `tpm2_createpolicy` + `tpm2_create`.
    pub fn seal_key_to_pcr(
        primary_ctx: &Path,
        secret: &[u8],
        pcr_index: u32,
        out_pub: &Path,
        out_priv: &Path,
    ) -> Result<(), &'static str> {
        Self::require_tpm2()?;
        if secret.is_empty() {
            return Err("Cannot seal empty secret");
        }

        let work = std::env::temp_dir().join(format!(
            "lrd-seal-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
        ));
        fs::create_dir_all(&work).map_err(|_| "Failed to create seal staging dir")?;
        let policy_path = work.join("pcr.policy");
        let secret_path = work.join("secret.bin");
        if fs::write(&secret_path, secret).is_err() {
            let _ = fs::remove_dir_all(&work);
            return Err("Failed writing secret input");
        }

        let pcr_spec = format!("sha256:{}", pcr_index);
        let pol = Command::new("tpm2_createpolicy")
            .args(["--policy-pcr", "-l", &pcr_spec, "-L"])
            .arg(&policy_path)
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();
        if !matches!(pol, Ok(ref o) if o.status.success()) {
            let _ = fs::remove_dir_all(&work);
            return Err("tpm2_createpolicy failed");
        }

        let crt = Command::new("tpm2_create")
            .arg("-C")
            .arg(primary_ctx)
            .arg("-L")
            .arg(&policy_path)
            .arg("-i")
            .arg(&secret_path)
            .arg("-u")
            .arg(out_pub)
            .arg("-r")
            .arg(out_priv)
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();
        let _ = fs::remove_dir_all(&work);
        match crt {
            Ok(o) if o.status.success() => Ok(()),
            _ => Err("tpm2_create sealed object failed"),
        }
    }

    /// Unseals a TPM 2.0 PCR-bound sealed object via `tpm2_load` + `tpm2_unseal`.
    pub fn unseal_key(
        primary_ctx: &Path,
        obj_pub: &Path,
        obj_priv: &Path,
        pcr_index: u32,
    ) -> Result<Vec<u8>, &'static str> {
        Self::require_tpm2()?;
        let work = std::env::temp_dir().join(format!(
            "lrd-unseal-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
        ));
        fs::create_dir_all(&work).map_err(|_| "Failed to create unseal staging dir")?;
        let obj_ctx = work.join("obj.ctx");
        let pcr_spec = format!("sha256:{}", pcr_index);

        let load = Command::new("tpm2_load")
            .arg("-C")
            .arg(primary_ctx)
            .arg("-u")
            .arg(obj_pub)
            .arg("-r")
            .arg(obj_priv)
            .arg("-c")
            .arg(&obj_ctx)
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();
        if !matches!(load, Ok(ref o) if o.status.success()) {
            let _ = fs::remove_dir_all(&work);
            return Err("tpm2_load failed");
        }

        let unseal = Command::new("tpm2_unseal")
            .arg("-c")
            .arg(&obj_ctx)
            .arg("-p")
            .arg(format!("pcr:{}", pcr_spec))
            .env("TPM2TOOLS_TCTI", format!("device:{}", Self::TPM_RM_DEV))
            .output();
        let _ = fs::remove_dir_all(&work);
        match unseal {
            Ok(o) if o.status.success() => Ok(o.stdout),
            _ => Err("tpm2_unseal rejected: PCR state mismatch or tampered sealed envelope"),
        }
    }
}
