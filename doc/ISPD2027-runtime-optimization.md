# 独立 OpenSTA 端到端运行时间优化

在 ISPD-2027 的布线后 Nyuzi 和 CoralNPU 上，同为 16 线程，本版从读库到完成三个工艺角时序评估的耗时分别为 **38.44 s** 和 **147.13 s**，较原版分别加速 **2.26×** 和 **2.42×**。原版为 `97072f9b`，上一版为 `862299c3`。本版为 `f80bf5d2` 的 Release 构建，可执行文件 SHA-256 为 `2bee7f35c79052b12af7130d0a32a6f97e27153eafb6c9fded8d5ba2cb43ed33`。

## 完整设计耗时

| 设计 | 线程 | 原版全流程 | 上一版全流程 | 本版全流程 | 相对原版 | 相对上一版 |
| --- | --- | --- | --- | --- | --- | --- |
| Nyuzi | 16 | 86.73 s | 77.89 s | 38.44 s | 2.26× | 2.03× |
| CoralNPU | 16 | 356.21 s | 319.24 s | 147.13 s | 2.42× | 2.17× |
| Nyuzi | 1 | 170.11 s | 156.69 s | 118.63 s | 1.43× | 1.32× |
| CoralNPU | 1 | 799.82 s | 744.53 s | 563.63 s | 1.42× | 1.32× |

如果原作业使用原版单线程，改用本版 16 线程后，Nyuzi 的完整流程加速 4.43×，CoralNPU 加速 5.44×。

两个设计均使用竞赛导出的 `evaluated.v`、三个角各自的 SDC 和详细 SPEF，传播真实时钟。Nyuzi 含 337,874 个逻辑叶实例，CoralNPU 含 1,300,007 个。所有版本执行相同 Tcl 脚本，首次检查为 `report_checks -path_delay min_max`。全流程从首次读 Liberty 前计时，到输出每个角的详细 setup、hold 路径和 WNS、TNS 为止。计时结束后再做逐点核对。[输入、约束与上一版实测](ISPD2027-performance.md) · [分析脚本](benchmarks/ispd2027/sta.tcl)

在同一台双插槽 Xeon Gold 6146 上使用 GCC 13.3.0 Release。每次启动新进程，使用预热的文件缓存。16 线程的本版与原版同时各占一个 NUMA 节点中的 16 个逻辑 CPU，交换插槽再跑一轮，表中取两轮中位数的比值。单线程的本版与上一版各测一次。上一版 16 线程和原版单线程采用同机同输入的上一轮数据。小设计的独立复测在同一 NUMA 节点的 CPU 5–20 上运行，按线程数绑定相应数量的 CPU。未运行或修改本机 OpenROAD。[本轮逐次耗时与校验值](benchmarks/ispd2027/runtime-optimization.csv) · [此前逐次耗时](benchmarks/ispd2027/pairs.csv)

## 16 线程分阶段耗时

| 设计 | 16 线程阶段 | 原版 | 上一版 | 本版 | 本版相对原版 |
| --- | --- | --- | --- | --- | --- |
| Nyuzi | 读 Liberty | 12.03 s | 10.54 s | 8.99 s | 1.34× |
| Nyuzi | 读网表和链接 | 2.25 s | 2.10 s | 2.05 s | 1.10× |
| Nyuzi | 三个工艺角的 SDC、SPEF 及场景 | 49.70 s | 48.93 s | 12.89 s | 3.86× |
| Nyuzi | 首次 report_checks | 19.27 s | 12.90 s | 11.08 s | 1.74× |
| Nyuzi | 逐角报告及 WNS、TNS | 3.47 s | 3.42 s | 3.43 s | 1.01× |
| CoralNPU | 读 Liberty | 12.10 s | 10.48 s | 9.33 s | 1.30× |
| CoralNPU | 读网表和链接 | 9.17 s | 9.01 s | 8.79 s | 1.04× |
| CoralNPU | 三个工艺角的 SDC、SPEF 及场景 | 223.17 s | 216.93 s | 54.33 s | 4.11× |
| CoralNPU | 首次 report_checks | 87.29 s | 59.76 s | 51.74 s | 1.69× |
| CoralNPU | 逐角报告及 WNS、TNS | 24.49 s | 23.07 s | 22.95 s | 1.07× |

第二轮两个版本都仅执行常规分析。该轮 Nyuzi 进程峰值内存从 6.04 GiB 降至 5.80 GiB，CoralNPU 从 26.05 GiB 降至 24.89 GiB。第一轮本版在计时结束后额外执行了端点核对。

采样时，上一版读取 Nyuzi 一个角的 SPEF 用时 15.8 s，约 42% 的 CPU 样本包含寄生节点查找，约 26% 包含词法扫描。此前热点包含对同一网络和实例的反复路径查找，以及对每个电阻、电容数值的堆分配。表中“三个工艺角的 SDC、SPEF 及场景”还包含施加约束和绑定场景的耗时。

- 大文件按完整网络分块，工作线程使用现有 SPEF 语法解析。主线程依照输入顺序解析设计对象、应用更新和发送诊断。遇到无法独立解析的块时，在同一输入流上接回已预读的数据并继续解析，支持 gzip、重复网络和增量读入。[并行 SPEF 读取](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/parasitics/SpefReaderParallel.cc)
- SPEF 读取器在一次读入期间复用近期网络、实例名称查找结果，按值传递寄生参数。详细寄生网络直接在有序容器中持有节点，保留原有遍历次序。RC 降阶每次为一个驱动端建立邻接关系，复用临时存储空间，按既有电阻和电容次序计算。[名称查找](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/parasitics/SpefReader.cc) · [寄生网络](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/parasitics/ConcreteParasitics.cc) · [RC 降阶](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/parasitics/ReduceParasitics.cc)
- Liberty 数值表直接写入目标浮点数组，省去为每个数值临时创建字符串。读流使用较大的缓冲区。[Liberty 读取](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/liberty/LibertyReader.cc) · [读流缓冲](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/util/gzstream.hh)

## 时序与回归核对

两份设计共 12 组工艺角与 setup、hold 组合。在本轮所有 1、16 线程运行中，移除耗时行后，各次运行的关键路径、WNS、TNS、诊断、时钟及寄生标注输出与原版逐字节一致。

- Nyuzi 本版 16 线程的 257,649 条端点代表路径记录与原版单线程逐字节一致。SHA-256 为 `be6fac52eddff67ead34c70805097620a65aa17d67449c16eb1acb3238c4da85`。
- CoralNPU 本版 16 线程在 147,590 个端点引脚上的 2,790,740 个状态，将场景、时钟、升降沿和 CRPR 标签，以及到达时间、要求时间和 slack 的浮点位逐项比较，与原版单线程逐字节一致。SHA-256 为 `69972a53bbf81e171eef2f1bce38d60b92348a8049f8eb5130a0ea7a93876bbd`。每端点仅请求一条路径时，原版已有的近似并列正 slack 候选仍应按标签区分。竞赛 OpenROAD 存档中两处历史 setup TNS 差异沿用此前核对结论。[历史端点与竞赛存档核对](ISPD2027-performance.md)
- GCD 带 SPEF 改变输出负载后，1、2、4、8、16 线程的增量更新和重新计算均与原版从头计算逐位一致。JPEG 在这五种线程数下核对了 146,024 个时序顶点、480,286 条弧及 548,968 条路径状态，均匹配原版。[全点校验明细](benchmarks/ispd2027/runtime-small-validation.csv)
- CTest 的 6,243 项测试全部通过。128 个公开 Tcl 测试的日志和退出状态均与上一版一致。与仓库黄金文件仍有 7 项上一版已有的差异。新增回归检查普通 SPEF、CRLF gzip、跨块注释、简化模型和语法错误的报告及诊断。既有黄金文件均保留。[新增回归](https://github.com/yuyudechao/OpenSTA_opt/blob/f80bf5d2e94289888fea67907025f8dad628fe59/test/spef_parallel_read.tcl)

## GCD 与 JPEG 常规检查

以下为五次测量的中位数，按轮次交替运行上一版和本版。GCD 读入详细 SPEF 并传播时钟，JPEG 使用 Sky130 网表和 SDC。这里的流程包含读入、链接、首次检查、修改输出负载及一次增量检查。小设计的毫秒级耗时对调度较敏感。[逐次耗时](benchmarks/ispd2027/runtime-small-times.csv)

| 设计 | 线程 | 上一版首次检查 | 本版首次检查 | 上一版流程 | 本版流程 |
| --- | --- | --- | --- | --- | --- |
| GCD | 1 | 10.9 ms | 11.2 ms | 282.8 ms | 242.7 ms |
| GCD | 2 | 15.2 ms | 10.2 ms | 297.3 ms | 255.2 ms |
| GCD | 4 | 16.3 ms | 15.1 ms | 302.8 ms | 270.6 ms |
| GCD | 8 | 15.3 ms | 14.5 ms | 307.0 ms | 277.2 ms |
| GCD | 16 | 14.7 ms | 15.1 ms | 300.3 ms | 270.3 ms |
| JPEG | 1 | 672.7 ms | 671.6 ms | 1634.5 ms | 1599.6 ms |
| JPEG | 2 | 431.8 ms | 423.4 ms | 1434.2 ms | 1383.6 ms |
| JPEG | 4 | 291.1 ms | 286.7 ms | 1286.6 ms | 1243.1 ms |
| JPEG | 8 | 217.0 ms | 218.4 ms | 1235.6 ms | 1193.7 ms |
| JPEG | 16 | 194.1 ms | 192.7 ms | 1202.7 ms | 1193.2 ms |

GCD 的首次检查在 1、16 线程下分别多用约 0.3 和 0.4 ms，其五种线程数的完整流程均缩短。JPEG 未加载 SPEF，16 线程首次检查从 194.1 ms 降到 192.7 ms，8 线程从 217.0 ms 增到 218.4 ms。这份网表上的首次检查收益有限。
