# Bobcat G280 Armbian eMMC 安装与救援

[English](README.md) | [简体中文](README.zh-CN.md)

本仓库提供 **Bobcat G280**（Rockchip PX30）的两类工具：

- `armbian_sd_to_emmc.sh` —— 把当前运行的 Armbian 系统从 micro SD 安装到 eMMC。
- `rescue/` —— maskrom 救援文件，用于把变砖的 eMMC 恢复到可以从 micro SD 引导的状态。


> [!WARNING]
> 安装脚本会**完全清空 eMMC（`/dev/mmcblk2`）**。
> 运行前请备份好需要保留的数据。

## 1. 安装脚本（`armbian_sd_to_emmc.sh`）

### 1.1 适用镜像

BobcatArmbian280.img.xz（<https://github.com/sicXnull/Bobcat-Armbian/>）

### 1.2 为什么不直接用 `armbian-install`？

直接使用 `armbian-install` 把系统安装到 eMMC，可能导致设备无法启动。
此时开机串口输出会停在 BL31 之后：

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

因此制作了此安装脚本：它保留 eMMC 开头裸区中的 Rockchip 启动链，而不是让 `armbian-install` 把它覆盖掉。

### 1.3 脚本做了什么

1. 如果不是 root 运行，自动用 `sudo` 重新执行。
2. 校验系统确实是从 micro SD 启动的（`/dev/mmcblk0p1` → `/boot`，
   `/dev/mmcblk0p2` → `/`），并且没有其他分区挂载在 `/` 或 `/boot`。
3. 如果缺少 `gdisk` 和 `rsync`，用 `apt` 自动安装（需要联网）。
4. 用 `sgdisk` 重建 eMMC 分区表，复制 bootloader 裸区，克隆 `/boot`，
   创建 ext4 根文件系统，并用 `rsync` 复制根文件系统。
5. 替换 `/boot` 和 `/etc` 中的 root `UUID` / `PARTUUID` 引用，然后同步并卸载。

脚本在 eMMC 上创建的分区布局：

| 分区 | 起始扇区 | 大小      | 类型码 | 名称 |
| ---- | -------- | --------- | ------ | ---- |
| 1    | 32768    | 512 MiB   | 8300   | boot |
| 2    | p1 之后  | 剩余空间  | 8300   | root |

### 1.4 使用方法

从 micro SD 启动 Armbian 镜像，然后执行：

```bash
wget https://github.com/SJEllipses/bobcat-g280-armbian-install-rescue/raw/main/armbian_sd_to_emmc.sh
chmod +x ./armbian_sd_to_emmc.sh
sudo ./armbian_sd_to_emmc.sh
```

### 1.5 安装成功

当脚本输出：

```text
Installation completed successfully. You can power off now.
```

即表示安装成功。此时可以关机，拔掉 micro SD 卡，从 eMMC 启动。

## 2. 救援文件（`rescue/`）

> [!IMPORTANT]
> `rescue/` 目录下的内容**不是完整的原厂 eMMC 镜像**，
> 只能把 eMMC 恢复到可以引导进入 micro SD 卡中系统的状态。

| 文件                                 | 说明                                       |
| ------------------------------------ | ------------------------------------------ |
| `rescue/MiniLoaderAll.bin`           | maskrom 模式下使用的 Rockchip loader        |
| `rescue/emmc_first_115MB_backup.img` | 原厂 eMMC 的前 115 MB（启动链 + 分区表）    |

### 2.1 什么时候需要救援

如果设备已经无法启动，并且串口（1500000 波特率）停在上面所示的 BL31 输出处，
就使用下面的救援流程。

### 2.2 救援步骤

1. 拆卸机器。
2. 用 micro USB 线把 LED 旁边的 **debug port** 连接到电脑。
3. 短接主板背面的 **maskrom 引脚**，同时插入电源。

   ![主板背面的 maskrom 引脚](README/maskrom.png)

4. 确认设备进入 maskrom 模式：

   ```bash
   sudo rkdeveloptool ld
   ```

   输出中出现 `DevNo=1 Vid=0x2207,Pid=0x330d,LocationID=302 Maskrom`
   即表示进入 maskrom 成功。

5. 下载 loader：

   ```bash
   sudo rkdeveloptool db rescue/MiniLoaderAll.bin
   ```

   出现 `Downloading bootloader succeeded.` 即为成功。

6. 还原 eMMC 的前 115 MB：

   ```bash
   sudo rkdeveloptool wl 0 rescue/emmc_first_115MB_backup.img
   ```

   出现 `Write LBA from file (100%)` 即为成功。

7. 拔掉电源和 debug port 的 micro USB 线，插入 micro SD 卡，再连接电源。
8. 如果恢复成功，将可以正常引导进入 micro SD 卡中的系统。

### 2.3 备注

- 本仓库中的 `.img` 文件使用 Git LFS 存储。克隆前请先执行 `git lfs install`，
  或者直接从 GitHub 下载对应文件。

## 3. AI
- 本仓库在 AI 的协助下完成。

## 4. Notes
- 相关 issue: [G280: Board does not boot after armbian-install to eMMC](https://github.com/sicXnull/Bobcat-Armbian/issues/18)