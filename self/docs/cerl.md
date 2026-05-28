# `bin/cerl` 详解

`cerl` 是 Erlang/OTP 源码树中专门用于**开发调试**的启动脚本，相当于 `erl` 的增强版。它只在源码仓库中可用，不会随发行版安装。

---

## 整体结构

脚本大致分为 4 个部分：

```
1. 辅助函数定义（install_gdb_tools, build_gdb_tools）
2. 环境变量初始化（ERL_TOP, ROOTDIR, BINDIR, PATH）
3. 命令行参数解析（while 循环）
4. 根据模式执行（普通运行 / valgrind / rr / gdb / lldb / dump）
```

---

## 1. 辅助函数

```sh
install_gdb_tools()   # 下载并编译 GDB JIT reader（用于调试 BeamAsm/JIT 代码）
build_gdb_tools()     # 在 erts/etc/common 下编译 gdb 工具
```

BeamAsm 是 OTP 25+ 的 JIT 编译器，生成的机器码需要特殊的 GDB 插件才能正确显示符号。

---

## 2. 环境初始化

```sh
# 自动推断 ERL_TOP（源码根目录）
ERL_TOP="$(dirname "$(dirname "$CERL")")"

# ROOTDIR 默认为 /otp（容器内路径），但会通过 dyn_erl 检测实际路径
# 如果文件被移动过，用 dyn_erl --realpath 获取真实位置
ROOTDIR=/otp

# BINDIR 指向平台特定的二进制目录
BINDIR="$ROOTDIR/bin/aarch64-unknown-linux-gnu"

# TARGET 是 config.guess 的结果
TARGET=aarch64-unknown-linux-gnu
```

---

## 3. 参数解析

| 参数 | 作用 |
|------|------|
| `-debug` | 使用 debug 编译的 emulator（`beam.debug.smp`） |
| `-lcnt` | 使用 lock counting 版本，分析锁竞争 |
| `-gcov` | 使用 gcov 版本，收集代码覆盖率 |
| `-valgrind` | 在 valgrind 下运行，检测内存错误 |
| `-asan` | 使用 AddressSanitizer 版本 |
| `-icount` | 使用指令计数版本 |
| `-gdb` | 在 Emacs + GDB 中启动调试 |
| `-rgdb` | 在终端 GDB 中启动调试 |
| `-lldb` | 在 LLDB 中启动调试 |
| `-core FILE` | 用 GDB/Emacs 分析 core dump |
| `-rcore FILE` | 用终端 GDB 分析 core dump |
| `-dump` | 打印 core dump 中所有线程的 backtrace |
| `-rr` | 在 [rr](https://rr-project.org/) 下录制执行（可确定性回放） |
| `-rr replay` | 回放 rr 录制的会话 |
| `-rootdir DIR` | 指定已安装的 OTP 根目录 |
| `-nox` | 取消 DISPLAY，禁用 X Window |
| `-emu_type T` | 直接指定 emulator 类型 |
| `-emu_flavor F` | 直接指定 emulator flavor |

关键变量：

- `TYPE` — 决定加载哪个 beam 二进制（如 `beam.debug.smp`、`beam.valgrind.smp`）
- `skip_erlexec` — valgrind/rr 模式下跳过 `erlexec`，直接启动 beam

---

## 4. 执行逻辑

解析完参数后，根据 `$GDB` 和 `$run_*` 变量进入不同分支：

### 普通运行（无 GDB）

```sh
if [ $run_valgrind = yes ]; then
    # valgrind 模式：
    # - taskset 绑定单核（valgrind 本身是单线程的）
    # - 设置 suppression 文件过滤已知误报
    # - 如果是 BeamAsm，启用 perf 符号映射
    exec valgrind ... $BINDIR/$EMU_NAME ...

elif [ $run_rr = yes ]; then
    # rr 模式：
    # - record: 录制执行
    # - replay/eplay: 回放（eplay 在 Emacs 中）
    # - ps: 列出录制的进程
    exec rr record --nested=ignore $BINDIR/$EMU_NAME ...

else
    # 正常启动：通过 erlexec 启动
    exec $EXEC $xargs "$@"
fi
```

### GDB 模式（`-rgdb` / `-gdb`）

```sh
# 1. 生成临时 GDB 命令文件
echo "file $BINDIR/$EMU_NAME" > $cmdfile
echo "set args $beam_args" >> $cmdfile
echo "source $ROOTDIR/erts/etc/unix/etp-commands" >> $cmdfile  # 加载 ETP 调试宏

# 2. 启动 GDB（或 Emacs+GDB）
exec gdb -x $cmdfile
```

`etp-commands` 是 OTP 自带的 GDB 扩展，提供了 `etp`（Erlang Term Print）等命令，可以在 GDB 中直接打印 Erlang 数据结构。

### LLDB 模式（`-lldb`）

```sh
echo "command script import $ROOTDIR/erts/etc/unix/etp.py" >> $cmdfile
exec lldb -s $cmdfile $EMU_NAME ...
```

加载 Python 版的 ETP 调试工具。

### Dump 模式（`-dump`）

直接用 GDB batch 模式打印所有线程的 backtrace，macOS 上用 lldb。

---

## 典型使用场景

```bash
# 用 debug emulator 启动 Erlang shell
bin/cerl -debug

# 用 GDB 调试 debug emulator
bin/cerl -debug -rgdb

# 用 valgrind 检测内存泄漏
VALGRIND_LOG_DIR=/tmp bin/cerl -valgrind

# 用 rr 录制一次执行，之后可确定性回放
bin/cerl -debug -rr
bin/cerl -rr replay

# 分析 core dump
bin/cerl -dump /path/to/core

# 用 AddressSanitizer 运行
ASAN_LOG_DIR=/tmp bin/cerl -asan
```

---

## 总结

`cerl` 本质上是一个**调试模式路由器**：根据你传入的参数，选择正确的 beam 二进制（debug/valgrind/asan/lcnt...），配置好对应的工具链（GDB/LLDB/valgrind/rr），然后启动。它把 Erlang VM 开发中常用的调试工作流封装成了简单的命令行开关。


---

## 常见问题

### `bin/cerl -debug` 最终执行到哪一行？

**第 476 行**：`exec $EXEC $xargs ${1+"$@"}`

完整执行路径：

1. **第 206-208 行**：参数解析匹配 `-debug`，设置 `TYPE=debug`
2. 此时关键变量状态：`GDB=""`、`run_valgrind=no`、`run_rr=no`、`skip_erlexec=no`
3. **第 316-319 行**：因为 `TYPE=debug`，设置 `EMU_NAME_ARGS=" -emu_type debug"`，并将 `-emu_type debug` 加入 `$@`
4. **第 325 行**：通过 `$EXEC -emu_name_exit -emu_type debug` 获取 `EMU_NAME`（结果为 `beam.debug.smp`）
5. **第 331 行**：`skip_erlexec=no`，跳过 beam_args 处理
6. **第 344 行**：`run_asan=no`，跳过 asan 配置
7. **第 366 行**：`if [ "x$GDB" = "x" ]` — 为真（GDB 为空），进入此分支
8. **第 367 行**：`run_valgrind=no`，跳过 valgrind 分支
9. **第 438 行**：`run_rr=no`，跳过 rr 分支
10. **第 476 行**：落入 else，执行 `exec $EXEC $xargs ${1+"$@"}`

最终展开为：

```sh
exec /otp/bin/aarch64-unknown-linux-gnu/erlexec -emu_type debug
```

`erlexec` 根据 `-emu_type debug` 找到并启动 `beam.debug.smp`。


---

## `cargs` 与 `xargs` 的区别

脚本中有两个参数累积变量，用途不同：

### `cargs` — 程序名记录

记录 cerl 自身接收到的所有"模式"参数，最终拼接到 `PROGNAME` 后面：

```sh
# 第 318 行
PROGNAME="$PROGNAME$cargs"
# 结果如: /otp/bin/cerl -debug
```

作用：当 slave 节点启动时，`PROGNAME` 包含完整的调用方式，子节点会用同样的参数启动。

### `xargs` — 传递给 erlexec/beam 的参数

记录需要实际传递给 `erlexec` 或 `beam` 的运行时参数：

- 第 476 行：`exec $EXEC $xargs ${1+"$@"}` — 正常启动时传给 erlexec
- 第 485/506/527 行：GDB/LLDB 模式下通过 `$EXEC -emu_args_exit $xargs` 获取 beam 参数
- 第 332 行：valgrind/rr 模式下转换为 `emu_xargs`（把 `+` 替换成 `-`）直接传给 beam

### `cxargs_add` — 同时追加到两者

```sh
cxargs_add() {
    while [ $# -gt 0 ]; do
        cargs="$cargs $1"
        xargs="$xargs $1"
        shift
    done
}
```

只在处理 `+` 开头的系统参数（如 `+S 4`、`+P 1000000`）和 `-instr` 时被调用。这些参数既要记录在 PROGNAME 中（供子节点复用），也要实际传给 erlexec/beam 执行。

### 为什么 `-debug` 只加 `cargs` 不加 `xargs`？

`-debug`、`-valgrind` 这类参数只加到 `cargs`（影响 PROGNAME），不加到 `xargs`，因为它们通过 `TYPE`/`FLAVOR` 变量另行处理——最终以 `-emu_type debug` 的形式通过 `set --` 插入到 `$@` 中传给 erlexec。


---

## `PROGNAME` 的作用

`PROGNAME` 记录了启动脚本的完整调用方式，有两个用途：

### 1. 告诉 erlexec/beam 启动脚本的身份

`cerl` 通过 `export PROGNAME` 环境变量传给 `erlexec`。`erlexec` 读取它后作为 `-progname` 参数传给 beam。beam 内部用它来：

- 确定 slave 节点启动时应该调用哪个脚本
- 在错误信息和日志中标识启动方式

### 2. 让分布式 slave 节点继承调试模式

当你用 `cerl -debug` 启动主节点，然后主节点 spawn 一个 slave 节点时，slave 节点会用 `PROGNAME` 的值作为启动命令。

```sh
# 主节点以 debug 模式启动
PROGNAME="/otp/bin/cerl -debug"

# slave 节点也会用 "/otp/bin/cerl -debug" 启动
# 保持整个集群使用相同的 emulator 类型
```

### 在 cerl 中的构造过程

```sh
PROGNAME=$ROOTDIR/bin/cerl          # 初始值（第 148 行）
PROGNAME="$PROGNAME$cargs"          # 追加模式参数（第 318 行）
# 最终结果如: /otp/bin/cerl -debug
```

简单说：`PROGNAME` 是"我是谁、我怎么被启动的"这个信息的载体，确保子节点用相同方式启动。


### 什么是分布式 slave 节点？

Erlang 的分布式系统中，多个 VM 实例（节点）可以互相通信。节点分两种：

- **主节点（master）** — 手动启动的节点
- **Slave 节点** — 由主节点通过代码自动启动的节点（如 `slave:start/3` 或 `peer:start/1`）

主节点启动 slave 时，会通过 SSH 或本地 shell 执行 `PROGNAME` 的值来拉起新 VM：

```sh
# PROGNAME="/otp/bin/cerl -debug" 时，slave 启动命令为：
/otp/bin/cerl -debug -sname worker1
```

这样整个集群的所有节点都运行同一种 emulator（如 debug 版本），调试时行为一致。

### 节点名是否相同？

不会。每个节点名必须唯一，格式为 `Name@Host`：

```erlang
master@machine1     %% 主节点
worker1@machine1    %% slave 节点
worker2@machine2    %% 另一个 slave
```

`PROGNAME` 只决定用什么脚本/emulator 启动，不影响节点名。节点名通过 `-name` 或 `-sname` 参数单独指定，主节点启动 slave 时会自动分配不同的名字。
