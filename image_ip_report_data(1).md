# 图像显示 IP 设计报告数据整理

本文档按答辩报告目录整理当前工程中已经获得的数据，并标出仍需人工补充的截图、框图或说明材料。数据来源集中保存在 `docs/image_ip_evidence/`。

## 简介

### 已有数据

- 图像显示 IP 主模块：`video_fb_axi`
- RTL 路径：`rtl/ip/video/video_fb_axi.v`
- SoC 集成位置：`soc_top` 中例化为 `u_video_fb_axi`
- 功能定位：通过 AXI 从接口接收 CPU 写入的 RGB332 图像帧，内部使用双 framebuffer，在视频帧边界切换显示 bank，并输出 DVI/VGA 兼容的 640x480 视频时序。
- 输出信号：`video_clk`、`video_red[2:0]`、`video_green[2:0]`、`video_blue[1:0]`、`video_hsync`、`video_vsync`、`video_de`
- 当前演示支持视频播放、人数检测结果叠加、串口性能面板输出。
- 证据文件：`video_preview.jpg`、`uart_log.txt`、`uart_metrics.md`

### 仍需补充

- 上板 DVI Output Preview 的最终截图：建议保存为 `docs/image_ip_evidence/dvi_preview.png`。

## 1 IP 规格

## 1.1 原理与功能描述

### 已有数据

- IP 通过 AXI slave 接收软件写入的帧数据。
- framebuffer 采用 RGB332 格式，每个像素 8 bit。
- AXI 写数据位宽为 32 bit，一次写入 4 个 RGB332 像素。
- IP 内部包含两个 framebuffer：`fb0_words` 和 `fb1_words`。
- 支持双缓冲显示：CPU 写入非显示 buffer，写完后设置 `REG_CTRL[1]` 请求换帧，IP 在视频帧边界切换 active bank，避免显示撕裂。
- 输出端按照 640x480 时序扫描显示。
- OOC 综合参数：`FB_WIDTH=320`、`FB_HEIGHT=240`、`FB_WORDS=19200`。
- 单帧 framebuffer 容量：`320 x 240 x 1 B = 76,800 B`。
- 双缓冲容量：`153,600 B`。

### 可写入报告的描述

图像显示 IP 采用“AXI 写入 + 双缓冲 framebuffer + 固定时序扫描输出”的结构。软件侧将预处理后的 RGB332 图像按 32 bit word 写入非活动 framebuffer，硬件侧持续按照 640x480 VGA/DVI 时序读取当前活动 framebuffer 并输出 RGB、hsync、vsync、de 信号。当软件完成一帧写入后，通过控制寄存器发起换帧请求，硬件在帧结束处切换 active bank，从而降低画面撕裂风险。

### 仍需补充

- 实际显示稳定性描述：是否闪烁、是否撕裂、是否花屏。建议根据上板现象在报告中补一句实测结论。

## 1.2 接口定义

### AXI Slave 接口

| 类型 | 信号 |
|---|---|
| 写地址通道 | `s_awid`, `s_awaddr`, `s_awlen`, `s_awsize`, `s_awburst`, `s_awlock`, `s_awcache`, `s_awprot`, `s_awvalid`, `s_awready` |
| 写数据通道 | `s_wdata`, `s_wstrb`, `s_wlast`, `s_wvalid`, `s_wready` |
| 写响应通道 | `s_bid`, `s_bresp`, `s_bvalid`, `s_bready` |
| 读地址通道 | `s_arid`, `s_araddr`, `s_arlen`, `s_arsize`, `s_arburst`, `s_arlock`, `s_arcache`, `s_arprot`, `s_arvalid`, `s_arready` |
| 读数据通道 | `s_rid`, `s_rresp`, `s_rdata`, `s_rlast`, `s_rvalid`, `s_rready` |

### 视频输出接口

| 信号 | 位宽 | IO 管脚 | IO 标准 | 说明 |
|---|---:|---|---|---|
| `video_clk` | 1 | H22 | LVCMOS33 | 像素时钟输出 |
| `video_red[2]` | 1 | E26 | LVCMOS33 | 红色分量 bit2 |
| `video_red[1]` | 1 | F24 | LVCMOS33 | 红色分量 bit1 |
| `video_red[0]` | 1 | K23 | LVCMOS33 | 红色分量 bit0 |
| `video_green[2]` | 1 | F23 | LVCMOS33 | 绿色分量 bit2 |
| `video_green[1]` | 1 | E23 | LVCMOS33 | 绿色分量 bit1 |
| `video_green[0]` | 1 | K22 | LVCMOS33 | 绿色分量 bit0 |
| `video_blue[1]` | 1 | D25 | LVCMOS33 | 蓝色分量 bit1 |
| `video_blue[0]` | 1 | E25 | LVCMOS33 | 蓝色分量 bit0 |
| `video_hsync` | 1 | J24 | LVCMOS33 | 行同步，低有效 |
| `video_vsync` | 1 | H24 | LVCMOS33 | 场同步，低有效 |
| `video_de` | 1 | G24 | LVCMOS33 | 有效显示区域指示 |

### 寄存器映射

| 偏移 | 名称 | 说明 |
|---:|---|---|
| `0x000` | `REG_VERSION` | 版本号，返回 `0x44564931`，即 `DVI1` |
| `0x004` | `REG_CTRL` | 控制寄存器，`bit0` 使能显示，`bit1` 请求换帧 |
| `0x008` | `REG_WIDTH` | framebuffer 宽度 |
| `0x00c` | `REG_HEIGHT` | framebuffer 高度 |
| `0x010` | `REG_STATUS` | 状态寄存器，包含 active bank 和 pending 状态 |
| `0x014` | `REG_FRAMES` | 视频输出帧计数 |
| `0x018` | `REG_CAPS` | 能力寄存器，当前返回 `0x00000003` |

### 接口说明

当前 RTL 主要按单次 AXI 写握手更新寄存器或 framebuffer word，建议报告中描述为“AXI 兼容寄存器/帧缓存写接口”，不要描述为完整高性能 burst DMA 接口。

## 1.3 性能参数

### 固定规格

| 参数 | 当前值 |
|---|---:|
| `aclk` 约束 | 20.000 ns，50 MHz |
| `video_clk` | 由 `aclk` 二分频，约 25 MHz |
| DVI 输出分辨率 | 640x480 |
| framebuffer 分辨率 | 320x240 |
| framebuffer 格式 | RGB332 |
| 单像素位宽 | 8 bit |
| 单帧 framebuffer 大小 | 76,800 B |
| 双缓冲大小 | 153,600 B |
| 单帧 word 数 | 19,200 个 32 bit word |
| 水平总周期 | 800 |
| 垂直总周期 | 525 |
| 理论输出刷新率 | 约 59.52 Hz |

### 视频预处理参数

数据来源：`sdk/software/examples/person_count_video/dvi_video_rgb332.json`。

| 参数 | 当前值 |
|---|---:|
| 原视频路径 | `D:\image\people_video.mp4` |
| 原视频分辨率 | 852x480 |
| 原视频帧率 | 24.153 FPS |
| 原视频总帧数 | 190 |
| 原视频时长 | 7.867 s |
| 抽样帧率 | 4.000 FPS |
| 抽样帧数 | 32 |
| DVI 源图像尺寸 | 160x90 |
| 视频格式 | RGB332 ordered dither |
| 视频 gamma | 1.14 |
| 视频 contrast | 1.18 |
| 视频 saturation | 1.18 |
| 视频 sharpen | 0.75 |
| 图片格式 | RGB332 Floyd-Steinberg |
| 图片 gamma | 1.12 |
| 图片 contrast | 1.28 |
| 图片 saturation | 1.22 |
| 图片 sharpen | 1.0 |

### 串口实测性能

数据来源：`docs/image_ip_evidence/uart_metrics.md`。当前统计样本数为 1。

| 指标 | 样本数 | 最小值 | 最大值 | 平均值 | 单位 |
|---|---:|---:|---:|---:|---|
| FPS | 1 | 3.9 | 3.9 | 3.9 | frame/s |
| DVI 上传周期 | 1 | 999,765 | 999,765 | 999,765 | cycles |
| DVI 上传时间 | 1 | 30.296 | 30.296 | 30.296 | ms |
| DVI 上传带宽 | 1 | 2.535 | 2.535 | 2.535 | MB/s |
| 人数统计核心周期 | 1 | 2 | 2 | 2 | cycles |
| CPU 空闲周期 | 1 | 7,249,968 | 7,249,968 | 7,249,968 | cycles |

### OOC 时序性能

数据来源：`docs/image_ip_evidence/ooc_video_fb_axi/video_fb_axi_ooc_timing_summary.rpt`。

| 指标 | 当前值 |
|---|---:|
| OOC 时钟约束 | 20.000 ns |
| Worst setup slack | 16.583 ns |
| Worst hold slack | 0.241 ns |
| Worst pulse width slack | 9.500 ns |
| Setup failing endpoints | 0 |
| Hold failing endpoints | 0 |
| 关键路径数据延迟 | 2.956 ns |
| 估算最小时钟周期 | 3.417 ns |
| 估算 Fmax | 约 292.65 MHz |

估算方法：`20.000 ns - 16.583 ns = 3.417 ns`，`1000 / 3.417 ≈ 292.65 MHz`。

## 1.4 功能框图

```text
CPU / AXI 主机
        |
        v
AXI Slave 写接口
        |
        v
控制/状态寄存器组
        |
        +------------------+
        |                  |
        v                  v
Framebuffer Bank0     Framebuffer Bank1
        |                  |
        +--------+---------+
                 |
                 v
        Active Bank 选择
                 |
                 v
        像素地址生成模块
                 |
                 v
        RGB332 像素拆分
                 |
                 v
        VGA/DVI 时序控制
                 |
                 v
video_clk / RGB / hsync / vsync / de
```

### 仍需补充

- 正式框图图片：建议用 draw.io、Visio 或 PPT 绘制，结构可直接参考上图。

## 1.5 信号时序图

### 视频时序参数

| 水平区段 | 周期数 |
|---|---:|
| 可见区 | 640 |
| 前肩 | 16 |
| 同步脉冲 | 96 |
| 后肩 | 48 |
| 总周期 | 800 |

| 垂直区段 | 行数 |
|---|---:|
| 可见区 | 480 |
| 前肩 | 10 |
| 同步脉冲 | 2 |
| 后肩 | 33 |
| 总周期 | 525 |

### 仿真证据

- 仿真 testbench：`sim/video_fb_axi_tb.v`
- 波形数据库：`docs/image_ip_evidence/sim_video_fb_axi/video_fb_axi_wave.wdb`
- 建议截图信号：`s_awvalid`、`s_awready`、`s_wvalid`、`s_wready`、`s_bvalid`、`s_arvalid`、`s_arready`、`s_rvalid`、`s_rready`、`rdata`、`video_clk`、`video_hsync`、`video_vsync`、`video_de`、`video_red`、`video_green`、`video_blue`。
![alt text](image-2.png)
### 仍需补充

- 正式波形截图。注意仿真激励主要发生在开始后的前 1 us，截图时应定位到 `0 ns` 到 `1000 ns`。

## 2 总体设计思路

### 已有数据

- 软件侧负责视频/图片预处理、人数检测结果叠加、状态栏绘制、性能信息绘制和帧数据上传。
- 图像显示 IP 负责接收 AXI 写入、存储双缓冲帧、在帧边界无撕裂切换、按固定 640x480 时序输出图像。
- 当前视频处理流程：原始视频 `D:\image\people_video.mp4`，原始分辨率 852x480，原始帧率约 24.153 FPS，原始时长约 7.867 s，工程抽样 4 FPS，生成帧数 32。
- 当前设计取舍：视频优先播放稳定和上传速度，图片优先静态清晰度，DVI 输出统一为 640x480。

### 仍需补充

- 系统整体架构图：建议包含 CPU、AXI Crossbar、DVI IP、Person Count IP、UART、外设/DVI 输出。

## 3 各功能模块数据通路和控制逻辑设计

## 3.1 数据通路

### AXI 写入路径

```text
s_awaddr + s_wdata + s_wstrb
        |
        v
地址译码，判断写入 FB0 / FB1 / 控制寄存器
        |
        v
按 wstrb 合并字节写使能
        |
        v
fb0_words / fb1_words
```

### 显示读取路径

```text
h_cnt / v_cnt
        |
        v
src_x = h_cnt / 2
src_y = v_cnt / 2
        |
        v
src_index = src_y * 320 + src_x
        |
        v
读取 32 bit word
        |
        v
根据 pix_lane 选择 8 bit RGB332 像素
        |
        v
video_red / video_green / video_blue
```

## 3.1.1 VGA 时序控制模块的数据通路

- `h_cnt` 从 0 计数到 799。
- `v_cnt` 从 0 计数到 524。
- `video_de = visible_d & display_enable`
- `video_hsync = hsync_d`
- `video_vsync = vsync_d`
- hsync/vsync 均为低有效。
- 可用证据：`docs/image_ip_evidence/sim_video_fb_axi/video_fb_axi_wave.wdb`

## 3.1.2 图像数据生成模块的数据通路

- 当前真实图像数据由软件写入 framebuffer。
- `video_pattern.v` 可生成测试图案和检测框边界色块。
- 人数识别演示中，软件将视频/图片预处理为 RGB332，并在写入 DVI framebuffer 前叠加检测框、人数统计、性能状态栏和曲线图。
- 当前视频检测结果序列来自 `dvi_video_rgb332.json`：

```text
1,1,1,1,1,1,1,1,1,1,1,1,4,4,4,4,4,4,4,4,4,4,0,4,4,4,4,4,4,4,4,4
```

## 3.1.3 时钟生成模块的数据通路

- 输入系统时钟约束：50 MHz，对应 20.000 ns。
- `video_clk` 在 `video_fb_axi` 内部由 `aclk` 翻转生成，即二分频约 25 MHz。
- DVI 像素输出逻辑运行在 `video_clk` 域。
- AXI 写入逻辑运行在 `aclk` 域。
- 换帧请求通过同步寄存器跨到视频时钟域。
- SoC 时序报告提示存在由 `u_video_fb_axi/video_clk_reg/Q` 驱动的派生时钟负载，需要在报告中说明其来源为内部二分频视频时钟。

## 3.1.4 颜色格式转换模块的数据通路

- framebuffer 存储格式：RGB332。
- 输出格式：`video_red = pixel8[7:5]`，`video_green = pixel8[4:2]`，`video_blue = pixel8[1:0]`。
- 非显示区或显示关闭时输出黑色。
- 视频预处理采用 ordered dither，保证播放稳定。
- 图片预处理采用 Floyd-Steinberg dither，优先静态清晰度。
- 量化预览图：`docs/image_ip_evidence/video_preview.jpg`

## 3.2 控制逻辑设计

- `display_enable` 控制图像输出是否有效。
- `swap_toggle_axi` 表示 AXI 侧换帧请求。
- `swap_toggle_sync_video` 将换帧请求同步到视频时钟域。
- `active_bank_video` 指示当前显示 bank。
- `applied_toggle_video` 表示已经应用的换帧请求。
- 当 `h_cnt == H_TOTAL-1` 且 `v_cnt == V_TOTAL-1`，即一帧结束处，执行 bank 切换。
- `frame_count_video` 记录视频输出帧数。

建议状态机图：

```text
IDLE / DISPLAY
    |
    | CPU writes REG_CTRL[1]
    v
SWAP_PENDING
    |
    | frame end: h_cnt == 799 && v_cnt == 524
    v
APPLY_SWAP
    |
    v
DISPLAY_NEXT_BANK
```

## 4 验证方案

### 已有数据

testbench：`sim/video_fb_axi_tb.v`

验证内容：

1. 复位后读取 `REG_CAPS`，期望值为 `0x00000003`。
2. 向 `FB1_BASE=0x30000` 写入 `0x44332211`。
3. 检查 `dut.fb1_words[0]` 是否写入成功。
4. 写 `REG_CTRL=0x3`，打开显示并请求换帧。
5. 人为推进到帧末尾。
6. 读取 `REG_STATUS`，检查 active bank 是否切换。
7. 成功时输出 `VIDEO_FB_PASS`。

### 已生成验证材料

- 波形数据库：`docs/image_ip_evidence/sim_video_fb_axi/video_fb_axi_wave.wdb`
- 仿真说明：`docs/image_ip_evidence/sim_video_fb_axi/readme.txt`

### 仍需补充

- 当前目录未发现 `video_fb_axi_xsim.log`，若报告需要日志截图，可重新执行 `source tools/image_ip_sim.tcl` 后确认 log 是否复制成功，或在 Vivado Tcl Console 中截图 `VIDEO_FB_PASS` 输出。

## 5 测试结果

### 上板串口测试结果

数据来源：`docs/image_ip_evidence/uart_log.txt`。

```text
PERF_PANEL_BEGIN
DISPLAY_MODE=VIDEO
FPS=3.9
DVI_UPLOAD_CYCLES=999765
PERSON_CORE_CYCLES=2
CPU_IDLE_CYCLES=7249968
PERF_PANEL_END
```

### 统计结果

| 测试项 | 结果 |
|---|---:|
| 显示模式 | VIDEO |
| 实测 FPS | 3.9 |
| DVI 上传周期 | 999,765 cycles |
| DVI 上传时间 | 30.296 ms |
| DVI 上传带宽 | 2.535 MB/s |
| 人数统计核心周期 | 2 cycles |
| CPU 空闲周期 | 7,249,968 cycles |

### 可写入报告的结论

在当前 33 MHz CPU 频率假设下，单帧 framebuffer 上传耗时约 30.296 ms，视频内容帧率约 3.9 FPS，接近设计目标 4 FPS。人数统计核心周期仅为 2 cycles，相比 DVI 上传和帧间等待开销很小，说明图像显示与人数统计计算在当前演示负载下没有形成明显互相阻塞。

### 仍需补充

- 建议增加更多串口样本，至少保留 10 个 `PERF_PANEL_BEGIN` 区块，使平均值更有说服力。
- 上板 DVI 截图建议保存到 `docs/image_ip_evidence/dvi_preview.png`。

## 6 资源占用报告和时序报告

## 6.1 资源占用报告

### 完整 SoC routed 后资源

数据来源：`docs/image_ip_evidence/soc_reports/soc_utilization.rpt`。

| 资源 | 使用量 | 总量 | 占比 |
|---|---:|---:|---:|
| Slice LUTs | 13,406 | 133,800 | 10.02% |
| Slice Registers | 13,198 | 267,600 | 4.93% |
| Block RAM Tile | 74 | 365 | 20.27% |
| RAMB36E1 | 64 | - | - |
| DSPs | 0 | 740 | 0.00% |

### 图像 IP 在 SoC 中的层级资源

数据来源：`docs/image_ip_evidence/soc_reports/soc_hier_utilization.rpt`，实例名 `u_video_fb_axi`。

| 实例 | 模块 | Total LUTs | FFs | RAMB36 | RAMB18 | DSP48 |
|---|---|---:|---:|---:|---:|---:|
| `u_video_fb_axi` | `video_fb_axi` | 160 | 197 | 64 | 0 | 0 |

### 图像 IP OOC 综合资源

数据来源：`docs/image_ip_evidence/ooc_video_fb_axi/video_fb_axi_ooc_utilization.rpt`。

| 资源 | 使用量 | 总量 | 占比 |
|---|---:|---:|---:|
| Slice LUTs | 184 | 134,600 | 0.14% |
| Slice Registers | 208 | 269,200 | 0.08% |
| Block RAM Tile | 64 | 365 | 17.53% |
| RAMB36E1 only | 64 | - | - |
| DSPs | 0 | 740 | 0.00% |

### 功耗

数据来源：`docs/image_ip_evidence/soc_reports/soc_power.rpt`。

| 项目 | 估算功耗 |
|---|---:|
| Total On-Chip Power | 0.350 W |
| `u_video_fb_axi` | 0.030 W |

### DRC

数据来源：`docs/image_ip_evidence/ooc_video_fb_axi/video_fb_axi_ooc_drc.rpt`。

| DRC 项 | 等级 | 数量 | 说明 |
|---|---|---:|---|
| CFGBVS-1 | Warning | 1 | OOC 工程缺少板级配置电压属性 |
| CHECK-3 | Warning | 1 | 报告达到规则数量限制 |
| REQP-1839 | Warning | 20 | RAMB36 异步控制检查 |

说明：OOC DRC 中的 CFGBVS-1 与独立综合工程缺少板级属性有关；REQP-1839 来自异步复位寄存器驱动 BRAM 控制/地址相关网络。若作为正式 IP 优化方向，可将相关寄存器改为同步复位，以减少该类 warning。

## 6.2 时序报告

### 完整 SoC routed 时序

数据来源：`docs/image_ip_evidence/soc_reports/soc_timing_summary.rpt`。

| 项目 | 当前结果 |
|---|---:|
| `sys_clk` 约束 | 20.000 ns |
| `cpu_clk` 约束 | 30.323 ns |
| sys_clk worst setup slack | 0.014 ns |
| sys_clk worst hold slack | 0.072 ns |
| cpu_clk worst setup slack | 0.400 ns |
| cpu_clk worst hold slack | 0.049 ns |
| setup failing endpoints | 0 |
| hold failing endpoints | 0 |

### 图像 IP 相关时序

数据来源：`soc_timing_summary.rpt` 中 `u_video_fb_axi` 相关 min-period 检查。

| 项目 | 当前结果 |
|---|---:|
| `u_video_fb_axi/fb0_words` RAMB36 min period required | 2.576 ns |
| 实际周期 | 20.000 ns |
| min period slack | 17.424 ns |

### 图像 IP OOC 时序

数据来源：`docs/image_ip_evidence/ooc_video_fb_axi/video_fb_axi_ooc_timing_summary.rpt`。

| 项目 | 当前结果 |
|---|---:|
| 时钟约束 | 20.000 ns |
| Worst setup slack | 16.583 ns |
| Worst hold slack | 0.241 ns |
| Worst pulse width slack | 9.500 ns |
| setup failing endpoints | 0 |
| hold failing endpoints | 0 |
| 关键路径数据延迟 | 2.956 ns |
| 估算 Fmax | 约 292.65 MHz |

### 可写入报告的结论

完整 SoC 实现后 setup/hold 均无失败端点，满足当前工程时序约束。图像显示 IP 单独 OOC 综合后资源主要消耗集中在双 framebuffer 的 BRAM 上，逻辑资源和 DSP 占用很低；OOC worst setup slack 为 16.583 ns，说明图像显示 IP 本身时序裕量较大，系统关键路径主要不在该 IP 的显示数据通路上。
