# Bobcat G280 Armbian eMMC Installer & Rescue

[English](README.md) | [简体中文](README.zh-CN.md)

Tools for the **Bobcat G280** (Rockchip PX30):

- `armbian_sd_to_emmc.sh` — installs the running Armbian system from micro SD to eMMC.
- `rescue/` — maskrom rescue files that restore a bricked eMMC to a state where the board can boot from micro SD again.


> [!WARNING]
> The install script completely erases the eMMC (`/dev/mmcblk2`).
> Back up anything important before running it.


## 1. Install script (`armbian_sd_to_emmc.sh`)

### 1.1 Supported image

BobcatArmbian280.img.xz（<https://github.com/sicXnull/Bobcat-Armbian/>）

### 1.2 Why not `armbian-install`?

Installing directly to eMMC with `armbian-install` can leave the device unbootable.
The serial console then stops right after the BL31 output:

```text
DDR Version 1.10 20181114
DDR3
333MHz
BW=32 Col=10 Bk=8 CS0 Row=15 CS=1 Die BW=16 Size=1024MB
OUT
NOTICE:  BL31: v1.3(debug):1b8f3f9
NOTICE:  BL31: Built : 15:17:34, Jul  6 2018
NOTICE:  BL31:Rockchip release version: v1.0
INFO:    ARM GICv2 driver initialized
INFO:    Using opteed sec cpu_context!
INFO:    boot cpu mask: 1
INFO:    plat_rockchip_pmu_init: pd status d00e
INFO:    BL31: Initializing runtime services
WARNING: No OPTEE provided by BL2 boot loader, Booting device without OPTEE initialization. SMCs destined for OPTEE will return SMC_UNK
ERROR:   Error initializing runtime service opteed_fast
INFO:    BL31: Preparing for EL3 exit to normal world
INFO:    Entry point address = 0x200000
INFO:    SPSR = 0x3c9
```

That is why this script exists: it keeps the Rockchip boot chain in the raw area at
the start of the eMMC intact instead of letting `armbian-install` overwrite it.

### 1.3 What the script does

1. Re-runs itself with `sudo` if it is not started as root.
2. Verifies that the system was booted from micro SD (`/dev/mmcblk0p1` → `/boot`,
   `/dev/mmcblk0p2` → `/`) and that no other partition is mounted at `/` or `/boot`.
3. Installs `gdisk` and `rsync` with `apt` if they are missing (network required).
4. Rebuilds the eMMC partition table with `sgdisk`, copies the raw bootloader area,
   clones `/boot`, creates the ext4 root filesystem and copies the root filesystem
   with `rsync`.
5. Rewrites the root `UUID` / `PARTUUID` references in `/boot` and `/etc`, syncs and
   unmounts.

The eMMC layout created by the script:

| Partition | Start sector | Size      | Type code | Name |
| --------- | ------------ | --------- | --------- | ---- |
| 1         | 32768        | 512 MiB   | 8300      | boot |
| 2         | after p1     | remaining | 8300      | root |

### 1.4 Usage

Boot the Armbian image from micro SD, then run:

```bash
wget https://github.com/SJEllipses/bobcat-g280-armbian-install-rescue/raw/main/armbian_sd_to_emmc.sh
chmod +x ./armbian_sd_to_emmc.sh
sudo ./armbian_sd_to_emmc.sh
```

### 1.5 Success

When the script prints:

```text
Installation completed successfully. You can power off now.
```

the installation is complete. Power off, remove the micro SD card and boot from eMMC.

## 2. Rescue files (`rescue/`)

> [!IMPORTANT]
> The files in `rescue/` are **not** a complete factory eMMC image.
> They only restore the eMMC to a state where the board can boot the system on the
> micro SD card again.

| File                              | Description                                                  |
| --------------------------------- | ------------------------------------------------------------ |
| `rescue/MiniLoaderAll.bin`        | Rockchip loader used in maskrom mode                          |
| `rescue/emmc_first_115MB_backup.img` | First 115 MB of the original eMMC (boot chain + partition table) |

### 2.1 When to use

If the board no longer boots and the serial console (1500000 baud) stops at the
BL31 output shown above, use the rescue procedure below.

### 2.2 Rescue procedure

1. Disassemble the miner.
2. Connect the micro USB **debug port** next to the LED to your computer.
3. Short the **maskrom pins** on the back of the board, then plug in the power supply.

   ![Maskrom pins on the back of the board](README/maskrom.png)

4. Check that the device is in maskrom mode:

   ```bash
   sudo rkdeveloptool ld
   ```

   Output containing `DevNo=1 Vid=0x2207,Pid=0x330d,LocationID=302 Maskrom` means
   maskrom mode was entered successfully.

5. Download the loader:

   ```bash
   sudo rkdeveloptool db rescue/MiniLoaderAll.bin
   ```

   `Downloading bootloader succeeded.` means success.

6. Restore the first 115 MB of the eMMC:

   ```bash
   sudo rkdeveloptool wl 0 rescue/emmc_first_115MB_backup.img
   ```

   `Write LBA from file (100%)` means success.

7. Unplug the power supply and the micro USB cable, insert the micro SD card, then
   plug in the power supply again.
8. If the recovery worked, the board boots the system on the micro SD card.

### 2.3 Notes

- The `.img` files in this repository are stored with Git LFS. Run `git lfs install`
  before cloning, or download the files directly from GitHub.

## 3. AI
- This repository is built with the help of AI.

## 4. Notes
- Related issue: [G280: Board does not boot after armbian-install to eMMC](https://github.com/sicXnull/Bobcat-Armbian/issues/18)