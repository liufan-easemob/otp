# `erlexec.c` 详解

源码位置：`erts/etc/common/erlexec.c`（Unix/通用）、`erts/etc/win32/win_erlexec.c`（Windows 特有部分）

`erlexec` 是 Erlang 的**启动器**——当你运行 `erl` 或 `cerl` 时，最终都会调用这个 C 程序。它负责参数处理、环境配置，然后 `execv()` 替换自身为 beam 虚拟机。

---

## 整体结构

```
1. 常量和开关表定义（内存分配器开关、调度器开关等）
2. 辅助函数（内存管理、环境变量、字符串操作）
3. add_extra_suffixes() — 构造 beam 文件名
4. main() — 核心逻辑
5. initial_argv_massage() — 合并环境变量和命令行参数
6. get_parameters() — 获取 ROOTDIR/BINDIR/PROGNAME/EMU
7. 平台特定代码（Windows Unicode 处理等）
```

---

## 1. 开关表定义（第 56-170 行）

定义了 beam 虚拟机接受的各种 `+` 参数的合法值：

```c
static const char plusM_au_allocs[] = { 'u','B','I','D','E','F','H','L','R','S','T','Z','\0' };
static char *plusM_au_alloc_switches[] = { "as","asbcst","atags",... };
static char *pluss_val_switches[] = { "bt","bwtdcpu","bwtdio",... };
static char *plush_val_switches[] = { "ms","mbs","pds","max",... };
static char *plusr_val_switches[] = { "g", NULL };
static char *plusz_val_switches[] = { "dbbl","dntgc","ebwt",... };
```

这些表用于验证用户传入的 `+M`、`+s`、`+h`、`+r`、`+z` 参数是否合法。

---

## 2. 核心变量

```c
static char **Eargsp;    // Emulator 参数数组（传给 beam 的 argv）
static char **argsp;     // Common 参数数组（-- 分隔符之后的参数）
static const char* emu_type;    // "debug", "valgrind", "asan", "lcnt" 等
static const char* emu_flavor;  // "smp"（默认）, "jit", "emu"
static char* bindir;     // 二进制目录路径
static char* rootdir;    // OTP 安装根目录
static char* emu;        // 最终的 emulator 可执行文件路径
static char* progname;   // 程序名（如 "erl" 或 "cerl -debug"）
```

---

## 3. `add_extra_suffixes()` — 构造 beam 文件名

```c
static char* add_extra_suffixes(char *prog) {
    // prog = "beam"
    if (emu_type && strcmp("opt", emu_type) != 0) {
        // 追加 ".debug" / ".valgrind" / ".asan" 等
        p = write_str(p, ".");
        p = write_str(p, emu_type);
    }
    // 追加 ".smp" / ".jit" / ".emu"
    p = write_str(p, ".");
    p = write_str(p, emu_flavor);
    return res;
}
```

拼接规则：`beam[.type].flavor`

| 输入 | 输出 |
|------|------|
| type=NULL, flavor="jit" | `beam.jit` |
| type="debug", flavor="jit" | `beam.debug.jit` |
| type="valgrind", flavor="emu" | `beam.valgrind.emu` |
| type="opt", flavor="smp" | `beam.smp`（opt 被忽略） |

---

## 4. `main()` 函数流程

### 4.1 初始化（第 475-490 行）

```c
initial_argv_massage(&argc, &argv);  // 合并环境变量中的参数
get_parameters(argc, argv);          // 获取 ROOTDIR, BINDIR, PROGNAME, EMU
```

### 4.2 预扫描：提取 emu_type 和 emu_flavor（第 500-540 行）

在正式处理参数之前，先扫描一遍找 `-emu_type` 和 `-emu_flavor`：

```c
while (i < argc) {
    if (strcmp(argv[i], "-emu_type") == 0) {
        emu_type = argv[i+1];  // 如 "debug"
    } else if (strcmp(argv[i], "-emu_flavor") == 0) {
        emu_flavor = argv[i+1];  // 如 "emu"
    }
    i++;
}
```

### 4.3 构造 emulator 路径（第 541-544 行）

```c
emu = add_extra_suffixes(emu);           // "beam" → "beam.debug.jit"
emu_name = strsave(emu);                 // 保存名字（用于 -emu_name_exit）
erts_snprintf(tmpStr, ..., "%s/%s", bindir, emu);  // 完整路径
emu = strsave(tmpStr);                   // "/otp/bin/aarch64-.../beam.debug.jit"
```

### 4.4 设置 PATH（第 550-620 行）

将 `bindir` 加到 `PATH` 最前面，并去重避免反复追加。

### 4.5 主参数处理循环（第 630-1130 行）

处理所有命令行参数，分为两类：

**`-` 开头的参数**（应用层参数）：

| 参数 | 处理方式 |
|------|----------|
| `-compile` | 转换为 `-noshell -noinput -s c lc_batch` |
| `-make` | 转换为 `-noshell -noinput -s make all_or_nothing` |
| `-man MODULE` | 直接 `execvp("man", ...)` |
| `-name`/`-sname` | 标记为分布式节点 |
| `-detached` | 设置后台运行标志 |
| `-env KEY VAL` | 调用 `set_env()` |
| `-epmd PROG` | 记录 epmd 程序路径 |
| `-emu_args` | 打印参数后退出 |
| `-emu_name_exit` | 打印 emulator 名字后退出 |
| `-extra` | 之后的参数原样传递 |
| 其他 | 加入 `argsp`（common args） |

**`+` 开头的参数**（VM 运行时参数）：

| 参数 | 含义 |
|------|------|
| `+A N` | async 线程数 |
| `+S N:N` | 调度器数量 |
| `+P N` | 最大进程数 |
| `+Q N` | 最大端口数 |
| `+M...` | 内存分配器配置 |
| `+h...` | 堆大小配置 |
| `+s...` | 调度器配置 |
| `+K true` | 启用 kernel poll |
| `+J...` | JIT 配置 |

所有 `+` 参数会被转换为 `-` 前缀加入 `Eargsp`（emulator args）。

### 4.6 组装最终参数（第 1150-1160 行）

```c
add_Eargs("-root");     add_Eargs(rootdir);
add_Eargs("-bindir");   add_Eargs(bindir);
add_Eargs("-progname"); add_Eargs(progname);
add_Eargs(sep);         // "--"
// 然后追加所有 common args
for (i = 0; i < argsCnt; i++)
    Eargsp[EargsCnt++] = argsp[i];
```

最终 `Eargsp` 的结构：

```
[beam路径, -root, /otp, -bindir, /otp/bin/..., -progname, cerl -debug, --, -home, /root, --, ...]
```

### 4.7 执行 beam（第 1195-1240 行）

```c
// Windows
return start_emulator(emu, start_emulator_program, Eargsp, start_detached);

// Unix - detached 模式
if (start_detached) {
    fork();  // 第一次 fork
    setsid();
    fork();  // 第二次 fork（经典 daemon 双 fork）
    // 重定向 stdin/stdout/stderr 到 /dev/null
    close(0); open("/dev/null", O_RDONLY);
    close(1); open("/dev/null", O_WRONLY);
    close(2); open("/dev/null", O_WRONLY);
}

// 最终执行
execv(emu, Eargsp);  // 不返回，进程变成 beam
```

---

## 5. `initial_argv_massage()` — 参数合并

这个函数将多个来源的参数按优先级合并：

```
1. ERL_OTP<VERSION>_FLAGS  （OTP 版本特定，内部使用）
2. ERL_AFLAGS              （最高优先级的用户环境变量）
3. 命令行参数              （用户直接传入的）
4. ERL_FLAGS               （通用环境变量）
5. ERL_ZFLAGS              （最低优先级的环境变量）
```

还处理 `-args_file FILENAME`（从文件读取参数）和 `-extra`（之后的参数原样传递）。

---

## 6. `get_parameters()` — 获取基本参数

### Unix 版本（第 1699-1745 行）

从环境变量读取，由 `erl`/`cerl` 脚本预先设置：

```c
progname = get_env("PROGNAME");  // 如 "cerl -debug"
emu      = get_env("EMU");       // 如 "beam"
bindir   = get_env("BINDIR");    // 如 "/otp/bin/aarch64-unknown-linux-gnu"
rootdir  = get_env("ROOTDIR");   // 如 "/otp"
```

如果环境变量缺失，从 `argv[0]` 的路径推断。

### Windows 版本（第 1596-1670 行）

从 `erl.ini` 文件或注册表读取，或从可执行文件路径推断。

---

## 7. 特殊退出模式

`erlexec` 有几个不启动 beam 就退出的模式，供 `cerl` 等脚本使用：

| 参数 | 行为 |
|------|------|
| `-emu_name_exit` | 打印 emulator 文件名（如 `beam.debug.jit`）后退出 |
| `-emu_args_exit` | 打印最终传给 beam 的所有参数后退出 |
| `-emu_qouted_cmd_exit` | 打印带引号的完整命令后退出 |
| `-emu_args` | 打印参数信息后正常启动（verbose 模式） |

---

## 8. 两类参数数组

erlexec 维护两个参数数组，最终合并传给 beam：

### `Eargsp`（Emulator args）

beam 的内部参数，出现在 `--` 分隔符之前：

```
-root /otp -bindir /otp/bin/... -progname erl -A 10 -S 4:4 ...
```

来源：`+` 开头的参数（转为 `-`）、`-root`、`-bindir`、`-progname` 等。

### `argsp`（Common args）

应用层参数，出现在 `--` 分隔符之后：

```
-home /root -name mynode@host -s myapp start ...
```

来源：`-name`、`-sname`、`-boot`、`-config`、用户自定义参数等。

最终传给 beam 的 argv：

```
[Eargsp...] "--" [argsp...]
```

---

## 9. epmd 启动

如果节点是分布式的（使用了 `-name` 或 `-sname`），erlexec 会在启动 beam 之前先启动 epmd daemon：

```c
if (isdistributed && start_epmd)
    start_epmd_daemon(epmd_prog);
```

epmd（Erlang Port Mapper Daemon）负责节点名到端口的映射，是分布式 Erlang 的基础设施。

---

## 10. 完整启动链路

```
用户执行 erl 或 cerl
    ↓
shell 脚本设置环境变量（ROOTDIR, BINDIR, PROGNAME, EMU）
    ↓
exec erlexec
    ↓
initial_argv_massage()  — 合并 ERL_AFLAGS/ERL_FLAGS/ERL_ZFLAGS/命令行/-args_file
    ↓
get_parameters()        — 读取 ROOTDIR/BINDIR/PROGNAME/EMU
    ↓
预扫描提取 -emu_type/-emu_flavor
    ↓
add_extra_suffixes()    — "beam" → "beam.debug.jit"
    ↓
主循环处理所有参数      — 分类到 Eargsp 和 argsp
    ↓
启动 epmd（如果是分布式节点）
    ↓
组装最终 argv: [Eargsp] "--" [argsp]
    ↓
execv("/otp/bin/.../beam.debug.jit", argv)  — 进程替换为 beam VM
```

---

## 总结

`erlexec` 是一个精心设计的**参数路由器和环境准备器**：

1. 从多个来源（命令行、环境变量、文件）收集参数
2. 验证 `+` 参数的合法性
3. 将参数分类为 emulator 内部参数和应用层参数
4. 根据 type/flavor 选择正确的 beam 二进制
5. 处理特殊模式（detached、-make、-man 等）
6. 启动 epmd（如需要）
7. `execv()` 替换自身为 beam

整个过程对用户透明——你只需要运行 `erl -name foo +S 4`，erlexec 会把一切安排好。
