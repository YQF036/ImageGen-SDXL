# 图像生成器测试

测试脚本位于本目录，全部测试在 Windows PowerShell 5.1 下运行。

## 常规测试

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

常规测试不会启动 GPU 生成，覆盖：

- 所有 PowerShell 脚本语法。
- 主界面完整初始化。
- 换脸与手动修复子窗口的隐藏式初始化。
- 配置、生成状态、文件清理和生成历史。
- 尺寸对齐、方形面部裁剪与参考图补边。
- 两阶段工作流、换脸脸索引、GFPGAN 和后期细化节点。
- 模型与插件依赖预检查。
- 蒙版羽化图像处理。
- 历史与日志入口、动态控件启用。

## GPU 冒烟测试

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1 -Full
```

`-Full` 会在 ComfyUI 未启动时以后台隐藏窗口启动它，生成一张低步数
256×256 测试图，结果保存在 `tests\artifacts\gpu_smoke.png`。测试结束后只会
关闭由测试自己启动的 ComfyUI 进程。

无桌面 CI 环境可跳过窗口实例化：

```powershell
$env:IMAGEGEN_SKIP_UI = "1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```
