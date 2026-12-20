#!/usr/bin/env bash
# shellcheck disable=SC2034  # "out" is read inside the eval strings
# Tests for rustos-fortnite and rustos-secureboot on a fake /sys and /proc (no root, no firmware needed).
#   bash tests/fortnite/run-tests.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$HERE/../../overlay/airootfs/usr/local/bin
FN=$BIN/rustos-fortnite
SB=$BIN/rustos-secureboot
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
P=0; F=0
chk() { if eval "$2"; then P=$((P + 1)); else F=$((F + 1)); echo "  FAIL: $1"; fi; }
echo "rustos-fortnite / rustos-secureboot tests"

GUID=8be4df61-93ca-11d2-aa0d-e98c0c3b0c8c
mkpc() { # mkpc <dir> <secureboot 0|1> <tpm major> <iommu 0|1> [nvidia]
  local d=$1
  rm -rf "$d"; mkdir -p "$d/sys/firmware/efi/efivars" "$d/sys/class/iommu" "$d/proc/sys/kernel" "$d/etc/rustos" \
    "$d/sys/kernel/security" "$d/sys/module/module/parameters" "$d/sys/bus/pci/devices/0000:01:00.0"
  { printf '\x06\x00\x00\x00'; [ "$2" = 1 ] && printf '\x01' || printf '\x00'; } > "$d/sys/firmware/efi/efivars/SecureBoot-$GUID"
  printf '\x06\x00\x00\x00\x00' > "$d/sys/firmware/efi/efivars/SetupMode-$GUID"
  if [ "$3" != 0 ]; then mkdir -p "$d/sys/class/tpm/tpm0"; echo "$3" > "$d/sys/class/tpm/tpm0/tpm_version_major"; fi
  [ "$4" = 1 ] && mkdir -p "$d/sys/class/iommu/dmar0"
  printf 'vendor_id\t: GenuineIntel\n' > "$d/proc/cpuinfo"
  echo "BOOT_IMAGE=/vmlinuz-linux root=UUID=x rw quiet" > "$d/proc/cmdline"
  if [ "${5:-}" = nvidia ]; then echo 0x10de > "$d/sys/bus/pci/devices/0000:01:00.0/vendor"; echo 0x030000 > "$d/sys/bus/pci/devices/0000:01:00.0/class"
  else echo 0x8086 > "$d/sys/bus/pci/devices/0000:01:00.0/vendor"; echo 0x030000 > "$d/sys/bus/pci/devices/0000:01:00.0/class"; fi
}
fn() { RUSTOS_FN_SYS=$PC/sys RUSTOS_FN_PROC=$PC/proc RUSTOS_FN_ETC=$PC/etc RUSTOS_FN_ARCH=${A:-x86_64} RUSTOS_FN_KREL=${K:-7.3.9-arch1-1} NO_COLOR=1 bash "$FN" "$@"; }
sb() { RUSTOS_SB_SYS=$PC/sys RUSTOS_SB_ETC=$PC/etc NO_COLOR=1 bash "$SB" "$@"; }

PC=$T/ready; mkpc "$PC" 1 2 1
out=$(fn check --machine)
chk "ready PC: Secure Boot ok" "grep -qx 'secureboot=ok' <<<\"\$out\""
chk "ready PC: TPM 2.0 ok" "grep -qx 'tpm=ok' <<<\"\$out\""
chk "ready PC: IOMMU ok" "grep -qx 'iommu=ok' <<<\"\$out\""
chk "normal RustOS: says not in Fortnite mode" "grep -qx 'mode=info' <<<\"\$out\""
chk "normal RustOS: lockdown not checked" "! grep -q '^lockdown=' <<<\"\$out\""

PC=$T/old; mkpc "$PC" 0 1 0 nvidia
out=$(fn check --machine)
chk "Secure Boot off is reported" "grep -qx 'secureboot=bad' <<<\"\$out\""
chk "TPM 1.2 is not enough" "grep -qx 'tpm=bad' <<<\"\$out\""
chk "IOMMU off is reported" "grep -qx 'iommu=bad' <<<\"\$out\""
chk "NVIDIA card gets the Maxwell note" "grep -qx 'nvidia=warn' <<<\"\$out\""
echo "BOOT_IMAGE=/vmlinuz-linux iommu=pt" > "$PC/proc/cmdline"
out=$(fn check --machine); chk "iommu=pt is reported" "grep -qx 'passthrough=bad' <<<\"\$out\""

PC=$T/eac; mkpc "$PC" 1 2 1
echo 'none [integrity] confidentiality' > "$PC/sys/kernel/security/lockdown"
echo 1 > "$PC/proc/sys/kernel/kexec_load_disabled"
echo 'capability,landlock,lockdown,yama,integrity,bpf' > "$PC/sys/kernel/security/lsm"
echo Y > "$PC/sys/module/module/parameters/sig_enforce"
out=$(K=7.3.9-1-cachyos-eac fn check --machine)
chk "Fortnite mode detected from the kernel name" "grep -qx 'mode=ok' <<<\"\$out\""
chk "Fortnite mode: all EAC checks pass" "[ \"\$(grep -cE '^(lockdown|kexec|bpf|sigs)=ok' <<<\"\$out\")\" = 4 ]"
echo 'capability,landlock,lockdown,yama,integrity' > "$PC/sys/kernel/security/lsm"; echo 0 > "$PC/proc/sys/kernel/kexec_load_disabled"
out=$(K=7.3.9-1-cachyos-eac fn check --machine)
chk "Fortnite mode: missing BPF LSM is reported" "grep -qx 'bpf=bad' <<<\"\$out\""
chk "Fortnite mode: kexec on is reported" "grep -qx 'kexec=bad' <<<\"\$out\""

out=$(A=aarch64 fn check --machine); chk "iPad / ARM edition: refused politely" "grep -qx 'arch=bad' <<<\"\$out\""

c=$(fn cmdline 1234-abcd GenuineIntel quiet)
for o in root=UUID=1234-abcd lockdown=integrity module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1 iommu.passthrough=0 intel_iommu=on quiet; do
  chk "kernel options have $o" "grep -qw -- '$o' <<<\"\$c\""
done
chk "kernel options turn on the BPF LSM" "grep -q 'lsm=.*bpf' <<<\"\$c\""
c=$(fn cmdline 1234-abcd AuthenticAMD); chk "AMD: no intel_iommu" "! grep -q intel_iommu <<<\"\$c\""

printf 'nvidia-open\nnvidia-utils\n' > "$T/pk1"; printf 'nvidia-580xx-dkms\n' > "$T/pk2"; printf 'mesa\n' > "$T/pk3"
chk "nvidia-open -> signed open modules" "[ \"\$(fn nvidia-pkg $T/pk1)\" = linux-cachyos-eac-nvidia-open ]"
chk "580xx driver -> signed 580xx modules" "[ \"\$(fn nvidia-pkg $T/pk2)\" = linux-cachyos-eac-nvidia-580xx ]"
chk "no NVIDIA driver yet -> ask" "[ \"\$(fn nvidia-pkg $T/pk3)\" = ask ]"
out=$(fn bogus 2>&1); chk "fortnite: bad option is refused" "grep -q 'Use:' <<<\"\$out\""

# rustos-secureboot
PC=$T/ready
out=$(sb status); chk "secureboot status: on" "grep -q 'Secure Boot is ON' <<<\"\$out\""
printf '\x06\x00\x00\x00\x01' > "$PC/sys/firmware/efi/efivars/SetupMode-$GUID"
out=$(sb status); chk "secureboot status: setup mode shown" "grep -q 'Setup Mode: yes' <<<\"\$out\""
mkdir -p "$T/grub"; for m in normal linux part_gpt fat ext2 png gfxterm tpm; do : > "$T/grub/$m.mod"; done
m=$(RUSTOS_SB_GRUBDIR=$T/grub sb modules)
chk "GRUB Secure Boot modules: only ones that exist" "! grep -qw btrfs <<<\"\$m\" && grep -qw linux <<<\"\$m\" && grep -qw png <<<\"\$m\""
rm -rf "$PC/sys/firmware/efi"; out=$(sb status); chk "BIOS mode: Secure Boot not possible" "grep -q 'BIOS' <<<\"\$out\""
out=$(sb bogus 2>&1); chk "secureboot: bad option is refused" "grep -q 'Use:' <<<\"\$out\""
echo "$P passed, $F failed"
[ "$F" = 0 ]
