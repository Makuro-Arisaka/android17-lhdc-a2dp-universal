## 更新内容

- **修复多 profile 采样率被清空**：将单条 `samplingRates` 归一化拆分为独立函数 `normrate_one`，避免同一 A2DP `devicePort` 下存在多个 `<profile>` 时共享 `seen` 数组导致后续 profile 的采样率被清空。
- **支持相对路径 `xi:include`**：补丁器现可结合原始策略文件所在目录（`BASEDIR` / `INDIR`）及常见音频配置目录定位非 `/` 开头的相对路径 `xi:include` 蓝牙模块配置并正确合并。
- **支持展开自闭合空段落**：合并或修补 `bluetooth` module 时，遇到 `<mixPorts/>`、`<devicePorts/>`、`<routes/>` 等自闭合标签可原地展开，避免追加生成重复同名节点。
- **修复原厂半残 LHDC 策略误判**：新增 `lc_is_our_patched` 区分已完成补丁与原厂残缺的 LHDC 策略，防止 `lc_is_stock` / `lc_raw_read` 将仍需修补的原厂文件误判为已补丁而跳过备份；同时扩充 `lc_learn_active` 的 `logcat` 匹配以兼容顶层 `/vendor/etc/` 策略路径。
- **新增回归测试**：补充多 profile、相对路径 `xi:include`、自闭合段落与半残策略的测试夹具及断言。

---

{{DESC}}

---

### 安装

下载本页附件 **`{{ID}}.zip`**，在 KernelSU / Magisk 管理器里选「从本地安装」，**重启后生效**
（KernelSU 会先放进 `modules_update/`，重启才转正）。

```bash
adb push {{ID}}.zip /data/local/tmp/
adb shell su -c 'ksud module install /data/local/tmp/{{ID}}.zip'
```

> 如果设备上还留着旧 ID 的同款模块，装新的之后要一并卸掉 —— 换 ID 等于换了一个模块，
> 两份同时存在会各挂一层 overlay。

### 校验

| 项 | 值 |
|---|---|
| 模块 ID | `{{ID}}` |
| 版本 | `{{TAG}}` |
| 大小 | {{SIZE}} 字节 |
| sha256 | `{{SHA256}}` |

```bash
sha256sum {{ID}}.zip   # 应与上表一致
```

### 这个包是怎么来的

由 GitHub Actions 在 `{{SHA}}` 上跑 `./build.sh --reproducible` 构建。
时间戳取自 commit 时间，所以**任何人都能在本地构建出字节一致的同一个包** ——
可据此核对这个附件确实来自上面那个提交的源码，而不是事后塞进去的二进制。

适用前提、诊断方法与排障：[README](https://github.com/{{REPO}}/blob/{{TAG}}/README.md)
