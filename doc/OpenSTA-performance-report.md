# 独立 OpenSTA 的 JPEG 全设计性能与增量时序修复

2026-12-10 · 原版取自本仓库（OpenROAD 的 OpenSTA 分支）提交 `97072f9b`，新版取自基于该提交的优化工作区。两版均以独立 `sta` 可执行文件运行。

**同样使用 16 线程，JPEG 从读库到输出时序报告由 2.003 s 降至 1.175 s，加速 1.70 倍。其中首次 `report_checks` 由 761.7 ms 降至 183.3 ms，加速 4.16 倍。** 两版在五档线程数下给出的时序报告逐字节一致。新版还修复了三个会使增量结果偏离从头计算的缺陷。

## JPEG 全设计实测

设计为 Sky130 HD 综合后的 `jpeg_encoder`，时钟周期 5.5 ns，使用 FF、−40 °C、1.95 V 的 Liberty 库和设计自带的 SDC。时序图有 146,024 个顶点和 480,286 条时序弧。此 JPEG 用例没有 SPEF，以下耗时对应综合网表时序分析。输入文件见 [Liberty](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/test/sky130hd/sky130_fd_sc_hd__ff_n40C_1v95.lib)、[Verilog](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/test/sky130hd/designs/jpeg.v) 和 [SDC](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/test/sky130hd/designs/jpeg.sdc)。

“全流程”从读 Liberty 前开始计时，包含读网表、链接、读约束、首次 `report_checks`、`report_tns` 和 `report_wns`。“首次检查”仅计第一次 `report_checks`，包含这次调用触发的建图、分层、延迟计算和路径传播。表中加速比均为同一线程数下原版耗时中位数除以新版耗时中位数。

| 线程 | 原版全流程（s） | 新版全流程（s） | 全流程加速 | 原版首次检查（ms） | 新版首次检查（ms） | 首次检查加速 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 2.253 | 1.622 | 1.39× | 1049.9 | 662.5 | 1.58× |
| 2 | 2.213 | 1.408 | 1.57× | 971.4 | 420.6 | 2.31× |
| 4 | 1.976 | 1.274 | 1.55× | 727.5 | 281.9 | 2.58× |
| 8 | 1.952 | 1.195 | 1.63× | 703.1 | 203.6 | 3.45× |
| 16 | 2.003 | 1.175 | 1.70× | 761.7 | 183.3 | 4.16× |

- 从**原版单线程升级至新版 16 线程**，全流程由 2.253 s 降至 1.175 s，加速 1.92 倍，首次检查由 1049.9 ms 降至 183.3 ms，加速 5.73 倍。
- **新版从 1 线程增至 16 线程**，首次检查加速 3.62 倍，全流程加速 1.38 倍。新版 16 线程下，读 Liberty 的中位耗时为 663.2 ms，读网表和链接分别为 175.9 和 110.6 ms。这三步合占全流程约 80.8%，限制了增加线程对整次作业的收益。
- 按**命令行作业**计时，计入 `sta` 的进程启动和退出，同为 16 线程时，原版为 2.063 s，新版为 1.232 s，加速 1.67 倍。

实现上，新版按实例及单驱动网络分批建图，并行统计各顶点的入度，复用拓扑遍历得到的层次。延迟计算在一次驱动端求值期间复用网络电容，传播时分批将待访问顶点加入队列。这些改动直接作用于首次检查。实现见 [建图](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/graph/Graph.cc)、[分层](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/search/Levelize.cc)、[延迟计算](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/dcalc/GraphDelayCalc.cc) 和 [传播队列](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/search/Bfs.cc)。

## 三项增量时序修复

以下用例将同一设计编辑后的增量结果与从头计算结果进行对照。**这些修复会改变受影响 ECO 的时序结果**，包括 slew、弧延迟、到达时间、要求时间或 slack。

| 触发条件 | 原版的可观察误差 | 新版的处理与验证 |
| --- | --- | --- |
| 断开负载引脚、移接到另一条网，或删除负载实例 | 原驱动端的负载已经减小，剩余扇出仍可能使用旧延迟。Nangate45 缓冲器用例断开一个负载后，增量 WNS 为 −23.853743 ps，从头计算为 −16.524453 ps。 | 将原驱动端加入重新计算范围。断开、移接、删除三种编辑均核对剩余扇出的时序。[回归用例](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/graph/test/graph_disconnect_load.tcl) |
| 保留详细 SPEF，首次分析后修改输出端口负载 | 由旧负载推导的 π 型寄生模型继续生效。GCD 的 `resp_msg[15]` 建立时间 slack 为 −0.493739277 ns，从头计算为 −0.592915058 ns，原版高估约 99.176 ps。 | 使受影响且可从详细网络重建的模型失效，按新负载重新求值。回归同时覆盖 `-pin_load`、`-wire_load`、手工指定模型和读入时已约化的模型。[回归用例](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/parasitics/test/parasitics_port_load.tcl) |
| 增量传播遇到低于原浮点比较容差的变化 | 修复上述寄生缓存后，GCD + SPEF 仍有 2 个弧延迟、30 个到达时间、27 个要求时间和 48 个 slack 与从头计算不同。最大残差为 3.552714 fs，位于 `_328_/A1`。 | 对负载 slew、到达时间和要求时间，按已存浮点分量的位值判断是否继续传播。在相同编辑下，上述差异全部消除。[更新判断](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/dcalc/DelayChange.hh) · [回归用例](https://github.com/yuyudechao/OpenSTA_opt/blob/862299c30671443cf04792dff3a7f7efac3883d0/search/test/search_incremental_propagation.tcl) |

为区分后两项修复，在 GCD + SPEF 上用独立进程从头计算作为参照。原版有 2,809 个路径状态的 slack 存在差异，最大绝对误差为 179.492 ps。只把寄生缓存修复移植到原版，差异降到 48 个，最大为 3.553 fs。使用同时修复传播判断的新版，全图差异为零。独立进程这一点很重要，原版在同一进程内仅清除时序延迟再重算时，两次计算会共用同一份过期寄生模型。

## 正确性核对

- **JPEG 首次分析**在两版上各用 1、2、4、8、16 线程运行。100 次正式计时的完整路径报告、TNS、WNS 逐字节一致。`clk` 组 slack 为 +0.286406 ns，`asynchronous` 组为 +4.479512 ns，max TNS 和 WNS 均为 0.000000 ns。
- **JPEG 全图核对**另行导出两版在五档线程数下的顶点层级、升降沿的 min/max slew、弧延迟，以及 548,968 个路径状态的到达时间、要求时间和 slack。将浮点数按位导出，十份结果逐字节一致。
- **编辑后核对**覆盖 GCD（带详细 SPEF）和 JPEG。将全部输出负载改为 0.05（各用例的电容单位）后，新版在五档线程数下的全图状态均与独立进程从头计算逐位一致，TNS、WNS 也一致。
- **仓库回归**采用该新版已完成的整套测试记录。CTest 共 6,242 项，全部通过。127 个公开测试日志与原版逐一一致，其中 7 个在两版上都与仓库现有黄金文件有差异。三项修复各有专用回归用例。

## 复测方法

两版使用 GCC 13.3.0、相同的 CMake Release 编译参数（`-O3 -DNDEBUG`、LTO）及 CUDD。原版从 `git archive 97072f9b` 导出的源码单独编译。测量在 Xeon Gold 6146 上串行执行，两版轮换先后顺序，每种配置固定到同一 NUMA 节点上的相同 CPU。每个“版本 × 线程数”先预热一次，再测 10 次，每次启动新进程，保留操作系统文件缓存。16 线程首次检查的第 25～75 百分位区间为原版 739.9–767.3 ms、新版 178.7–185.4 ms。

本次测量的新版 `build/sta` 的 SHA-256 为 `1b32f582fe559d93b461b6c92b5b226cb55eeb17b2514e1dc7e9468898e0b937`。

在仓库根目录，将以下内容保存为 `jpeg-bench.tcl`。例如，16 线程使用 `taskset -c 4-19 ./build/sta -threads 16 -no_init -no_splash -exit jpeg-bench.tcl`。切换二进制即可对照两个版本。测 1、2、4、8 线程时分别绑定从 CPU 4 开始的 1、2、4、8 个核。

```tcl
set start [clock microseconds]
read_liberty test/sky130hd/sky130_fd_sc_hd__ff_n40C_1v95.lib
read_verilog test/sky130hd/designs/jpeg.v
link_design jpeg_encoder
read_sdc test/sky130hd/designs/jpeg.sdc

set before_checks [clock microseconds]
report_checks -digits 6
set checks_us [expr {[clock microseconds] - $before_checks}]
report_tns -digits 6
report_wns -digits 6
set flow_us [expr {[clock microseconds] - $start}]
puts stderr "first_checks_us $checks_us  full_flow_us $flow_us"
```
