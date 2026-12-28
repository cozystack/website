---
title: "vGPU guest licensing"
description: "Prepare platform-licensed Linux and Windows guests, connect them to NVIDIA licensing, and plan rotation."
weight: 45
---

This guide describes the unreleased GPU class license delivery and the reference guest assets. It does not establish that a particular guest image, GPU, driver or license server works together; validate the versions you deploy.

## Choose the licensing mode

A hoster-licensed vGPU class has a `license`: the name of the hoster's source Secret and a `featureType` of `1` (default) or `4`. The GPU controller copies its token into entitled tenant namespaces. The VMI webhook attaches the class's copy as a CD-ROM labelled `GPULICENSE`. It contains `client_configuration_token.tok` and `gridd.conf`; it is not a boot device.

A BYOL class has no `license`. Its tenant configures licensing inside the guest and still needs vGPU entitlement. **Do not install the reference unit or startup task in a BYOL image.** Without the platform CD-ROM, Linux selects an empty managed token directory and Windows clears the default token folder. These references do not support switching one image between platform licensing and BYOL.

Before distributing an image containing an NVIDIA driver, check the applicable distribution terms. The downloads below contain no NVIDIA driver, proprietary binary or token.

## Platform preparation

1. Enable root entitlement with platform `gpu.vgpu: true`; it defaults to `false`. Grant `gpu.vgpu` on each child Tenant through its parent's administrator. Every ancestor must be entitled. Entitlement is separate from GPU quota.
2. Define the hoster's `GPUClass` catalog and its source license Secrets in `cozy-system`, each with the key `client_configuration_token.tok`. Use class entries in VMInstance to select a licensed offer. A KubernetesNodes pool takes a vGPU class only on a Kairos `WorkerClass` that lists `vgpu`, whose [worker disk]({{% ref "/docs/next/operations/configuration/kairos-gpu-worker-disk#vgpu" %}}) already contains the Linux script below. Raw `name` entries remain the compatibility path; they do not opt into class-based licensing.
3. Confirm that the controller created `gpuclass-<class>-license` in the entitled namespace. Inspect names, keys and conditions, not Secret payloads. The class reports `LicenseSecretMissing` if its source Secret is missing or lacks the token key.

A class-based vGPU start without entitlement is refused. When a required license copy does not exist yet, the launcher waits in `ContainerCreating` with a `FailedMount` event naming the missing Secret; it does not boot without the copy. Neither a pending launcher nor the presence of the CD-ROM proves that the guest has obtained an NVIDIA license.

The delivery contract is [gpudevice §6](https://github.com/cozystack/community/blob/a3bd355ecbab5cfa1c1a5c9e6d50d6bca8124300/design-proposals/gpudevice/README.md#6-vgpu-entitlement-and-license-delivery), with [decision 0018](https://github.com/cozystack/community/blob/a3bd355ecbab5cfa1c1a5c9e6d50d6bca8124300/design-proposals/gpudevice/decisions/0018-a-vgpu-license-reaches-each-vm-as-a-secret-volume.md). Guest responsibilities follow the accepted [vGPU VM licensing design](https://github.com/cozystack/community/blob/a3bd355ecbab5cfa1c1a5c9e6d50d6bca8124300/design-proposals/vgpu-vms/README.md).

## Download one reference revision

| Asset | Download |
| --- | --- |
| Linux script | [cozystack-vgpu-license.sh](/examples/vgpu-guest/v1/linux/cozystack-vgpu-license.sh) |
| Linux oneshot | [cozystack-vgpu-license.service](/examples/vgpu-guest/v1/linux/cozystack-vgpu-license.service) |
| NVIDIA client drop-in | [cozystack-vgpu-license.conf](/examples/vgpu-guest/v1/linux/nvidia-gridd.service.d/cozystack-vgpu-license.conf) |
| Windows script | [Set-CozystackVgpuLicense.ps1](/examples/vgpu-guest/v1/windows/Set-CozystackVgpuLicense.ps1) |
| Checksums | [SHA256SUMS](/examples/vgpu-guest/v1/SHA256SUMS) |

`v1` names the reference contract, not a file revision. Fetch every file and the checksum manifest from one reviewed **full website commit SHA**, and do not pipe downloads into a shell.

On the Linux image-build machine, in a new empty directory:

```bash
REV='<FULL_REVIEWED_WEBSITE_COMMIT_SHA>'
BASE="https://raw.githubusercontent.com/cozystack/website/${REV}/static/examples/vgpu-guest/v1"
for FILE in linux/cozystack-vgpu-license.sh linux/cozystack-vgpu-license.service linux/nvidia-gridd.service.d/cozystack-vgpu-license.conf windows/Set-CozystackVgpuLicense.ps1 SHA256SUMS; do
    mkdir --parents "$(dirname "$FILE")"
    curl --fail --show-error --location --output "$FILE" "${BASE}/${FILE}"
done
sha256sum --check SHA256SUMS
```

For a Windows build, download the same revision's script and manifest and verify the script without executing it:

```powershell
$Revision = '<FULL_REVIEWED_WEBSITE_COMMIT_SHA>'
$Base = "https://raw.githubusercontent.com/cozystack/website/$Revision/static/examples/vgpu-guest/v1"
Invoke-WebRequest -Uri "$Base/windows/Set-CozystackVgpuLicense.ps1" -OutFile './Set-CozystackVgpuLicense.ps1'
Invoke-WebRequest -Uri "$Base/SHA256SUMS" -OutFile './SHA256SUMS'
$Entry = @(Get-Content -LiteralPath './SHA256SUMS' | Where-Object { $_ -match '^[a-f0-9]{64}  windows/Set-CozystackVgpuLicense.ps1$' })
if ($Entry.Count -ne 1) { throw 'Missing or ambiguous checksum' }
$Expected = $Entry[0].Substring(0, 64)
if ((Get-FileHash -LiteralPath './Set-CozystackVgpuLicense.ps1' -Algorithm SHA256).Hash -ne $Expected) { throw 'Checksum mismatch' }
```

## Linux image installation

Use a systemd-based image with the NVIDIA guest driver and its `nvidia-gridd.service`. The script needs POSIX `/bin/sh` tools, util-linux `lsblk`, `blkid`, `findmnt`, `mount` and `umount`, and `udevadm`; check them in the actual image. `/run/cozystack-vgpu-license` must be on `tmpfs` or `ramfs`, and the directory of `/etc/nvidia/gridd.conf` must be writable when the client starts. The script does not install packages or create the memory mount.

Install the driver first, as described in [Keep the driver working after kernel updates](#keep-the-driver-working-after-kernel-updates). Then run these commands as root in the image build, from the verified download directory:

```bash
systemctl stop nvidia-gridd.service
install --mode=0755 linux/cozystack-vgpu-license.sh /usr/local/sbin/cozystack-vgpu-license
install --mode=0644 linux/cozystack-vgpu-license.service /etc/systemd/system/cozystack-vgpu-license.service
install --directory --mode=0755 /etc/systemd/system/nvidia-gridd.service.d
install --mode=0644 linux/nvidia-gridd.service.d/cozystack-vgpu-license.conf /etc/systemd/system/nvidia-gridd.service.d/cozystack-vgpu-license.conf
systemctl daemon-reload
systemctl enable nvidia-gridd.service
```

The drop-in runs the oneshot before every start of the licensing client. It removes the old managed token, mounts the single `GPULICENSE` CD-ROM read-only, copies the token into the memory-backed directory with mode `0744`, and sets `FeatureType` in `gridd.conf`. Without the CD-ROM it leaves the directory empty; with malformed or ambiguous media it fails. A failed preparation blocks the licensing client, not VM boot. Validate a fresh boot of the resulting image.

The token stays off the root disk, but memory-backed storage can still reach persistent storage: [tmpfs can swap](https://docs.kernel.org/filesystems/tmpfs.html), and hibernation, core dumps and memory snapshots can capture it. The script does not disable them; set the image's swap and snapshot policy accordingly.

### Keep the driver working after kernel updates

A built NVIDIA kernel module fits one kernel. Install the guest driver with [DKMS](https://github.com/dkms-project/dkms), so that a tenant can update the kernel, for example for an urgent security fix, without waiting for a new image. DKMS then rebuilds the module when the new kernel is installed.

These steps are for Ubuntu 24.04 and newer. Older releases and other distributions need the same parts, but package names, the boot menu settings and what happens after a failed build differ.

The installer builds the module for the running kernel, so first bring the image build to its newest kernel, as root:

```bash
apt-get update
apt-get --yes full-upgrade
reboot
```

Then install the driver:

```bash
apt-get install --yes dkms gcc make linux-headers-generic
sh ./<GUEST_DRIVER>.run --dkms
dkms status
```

`dkms status` must list the `nvidia` module as `installed` for that kernel. NVIDIA describes the other installer options in its [user guide](https://docs.nvidia.com/vgpu/latest/grid-vgpu-user-guide/installing-grid-vgpu-display-drivers.html#installing-vgpu-drivers-linux-from-run-file).

Leave `dkms`, the compiler, `make` and the kernel headers metapackage in the finished image. The metapackage brings in the headers of every new kernel, while a package such as `linux-headers-<version>` stays at one version. It has to match the kernel of the image. Prefer the default kernel of an LTS release to the HWE one, which moves to new major versions that the driver may not support.

Ubuntu cloud images hide the boot menu. Show it, so that a tenant can go back to the previous kernel:

```bash
printf 'GRUB_TIMEOUT_STYLE=menu\nGRUB_TIMEOUT=5\nGRUB_RECORDFAIL_TIMEOUT=5\n' > /etc/default/grub.d/99-boot-menu.cfg
update-grub
```

DKMS signs the modules it builds and creates a key pair for that if there is none. Delete the pair as the last step of the image build, otherwise every VM made from the image has the same private key:

```bash
rm --force /var/lib/shim-signed/mok/MOK.priv /var/lib/shim-signed/mok/MOK.der
```

Tell tenants to run `dkms status` before every reboot, because automatic updates can install a new kernel too. The module has to be `installed` for the newest kernel. If it is not, do not reboot yet:

- If the kernel headers are missing, the update succeeds and DKMS only prints a message. Install the headers of the new kernel, which starts the build, and check again.
- If the build fails, `apt` ends with an error and the new kernel is left half set up, possibly without an initramfs or a boot entry. Fix the cause and run `dpkg --configure --pending`, or remove the packages of the new kernel.

A new kernel without the module boots, but the vGPU does not work. The same happens after any kernel update in an image without DKMS. To get the vGPU back, open the graphical console with `virtctl vnc`, reboot from inside the guest and choose the previous kernel under "Advanced options" in the boot menu. Then remove the packages of the new kernel, otherwise the next reboot starts it again. Removing them can also remove the kernel metapackages, and the VM then gets no kernel updates until they are installed again.

DKMS does not add support for a new kernel to an old driver. NVIDIA [says](https://download.nvidia.com/XFree86/Linux-x86_64/580.95.05/README/installdriver.html#RegisteringTheNda02d) that it helps with minor kernel updates, such as security updates of a distribution, and that a major one may need a newer driver. Until there is a guest driver that supports both the new kernel and the vGPU Manager on the host, the VM stays on the previous kernel.

These steps do not cover VMs with Secure Boot. There the guest loads the module only if it is signed with a key that the VM trusts, so each VM needs its own key, enrolled as the [DKMS documentation](https://github.com/dkms-project/dkms#secure-boot) describes. On Ubuntu the public key is `/var/lib/shim-signed/mok/MOK.der`, not the path shown there.

## Windows image installation

The reference uses the NVIDIA default token directory and does not write `FeatureType` into the registry. Install the verified script as an administrator so that only SYSTEM and Administrators can modify it, with your image's normal signing and execution policy, and register the startup task:

```powershell
$Script = 'C:\ProgramData\Cozystack\Set-CozystackVgpuLicense.ps1'
$PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$Action = New-ScheduledTaskAction -Execute $PowerShell -Argument "-NoProfile -NonInteractive -File `"$Script`""
$Trigger = New-ScheduledTaskTrigger -AtStartup
$Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName 'Cozystack-vGPU-License' -Action $Action -Trigger $Trigger -Principal $Principal -Force
```

On every start the task clears `%SystemDrive%\Program Files\NVIDIA Corporation\vGPU Licensing\ClientConfigToken`, copies the token from the `GPULICENSE` CD-ROM if there is one, and restarts the licensing client service, `NVDisplay.ContainerLocalSystem` or `NvDisplayContainer`; it fails if neither exists.

Two limits have no Linux equivalent. **An AtStartup task is not guaranteed to run before the licensing client service**, so the service may already have read an old token. And the token sits on the system disk, so it can end up in snapshots, clones and exports.

## Rotation and entitlement changes

A new platform token reaches a guest only through a new VMI: an OS reboot inside the same VMI does not refresh its CD-ROM. To rotate, generate the new token on a new allocation or license server instance, replace it in the source Secret, restart each VMI of the class, and then disable leasing on the old allocation. For the workers of a KubernetesNodes pool, [replace the workers]({{% ref "/docs/next/operations/configuration/kairos-gpu-worker-disk#replace-the-workers" %}}) instead of restarting their VMIs. Clearing a tenant's entitlement refuses its next class-based vGPU starts and removes the namespace copies; running guests keep running. A worker pool on a `WorkerClass` that lists `vgpu` keeps its workers too, but no change to the pool takes effect until the tenant is entitled again.

Do not put platform tokens in images, cloud-init, chart values or diagnostic bundles. An entitled guest administrator can read the token by design.

## License server connectivity

The hoster chooses CLS or DLS and where DLS runs. From the guest, check DNS, routing, TLS trust and access to the endpoints named in the token; an in-cluster DLS may need network-policy exceptions. If a license is not obtained, check the guest client logs and `nvidia-smi -q`. A connectivity fix may need a client restart; a platform token change needs a new VMI.
