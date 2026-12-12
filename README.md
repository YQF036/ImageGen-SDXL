# ImageGen SDXL

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

一个面向 Windows 的本地 SDXL 图像生成桌面工具，使用 Windows PowerShell 与 WinForms 构建，通过 HTTP 和 WebSocket 调用本地 ComfyUI。

> 本项目不是 ComfyUI、模型作者或任何品牌的官方项目。模型、插件和生成内容分别受各自许可证及使用条款约束。

## 功能

- 文生图、构图参考、姿势参考和面部参考。
- 构图、姿势、面部共 8 种组合模式。
- 复杂组合两阶段生成与人脸后期细化。
- 最高 2048×2048 基础分辨率，超高分自动分块 VAE 解码。
- 提示词模板、分类、短语匹配和历史记录。
- 自动肢体修复、蒙版羽化、橡皮擦和结果对比。
- ReActor 换脸窗口，支持脸索引和 GFPGAN 选项。
- 本地生成历史、日志、文件自动清理和保留策略。
- 可重复的语法、配置、工作流和可选 GPU 测试。
- 安装器、便携包、依赖引导和卸载工具。

## 系统要求

- Windows 10/11 64 位
- Windows PowerShell 5.1
- NVIDIA 显卡，建议 8 GB 显存以上
- 16 GB 内存以上
- ComfyUI 与模型首次安装约需 20 GB 下载空间
- 完整安装后建议保留 30 GB 以上磁盘空间

项目源码不包含 ComfyUI、模型、生成图片或用户配置。

## 快速开始

1. 安装或准备兼容的 ComfyUI。
2. 安装所需自定义节点和模型，详见 [安装文档](docs/INSTALL.md)。
3. 双击 `图像生成器.cmd`，或在 PowerShell 中运行：

```powershell
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\ImageGen.ps1
```

ComfyUI 默认查找位置：

```text
ComfyUI_windows_portable\
```

可通过环境变量指定其他位置：

```powershell
$env:IMAGEGEN_COMFYUI_ROOT = "D:\ComfyUI_windows_portable"
$env:IMAGEGEN_CHECKPOINT = "Juggernaut-XL-v9.safetensors"
$env:IMAGEGEN_COMFYUI_URL = "http://127.0.0.1:8188"
```

## 项目结构

```text
ImageGen.ps1             主程序和主界面
TemplateUI.ps1           模板管理窗口
PromptEditorUI.ps1       提示词编辑器
RepairUI.ps1             手动肢体修复
SwapUI.ps1               换脸窗口
WorkflowOptimizer.ps1    工作流构建、尺寸和依赖检查
AppConfig.ps1            配置与保留策略
CleanupManager.ps1       文件自动清理
GenerationState.ps1      统一生成任务状态
GenerationHistory.ps1    历史记录
workflows/               ComfyUI 工作流
tests/                   自动化测试
packaging/               安装器和便携包构建工具
docs/                    架构、安装、开发和发布文档
```

## 开发与测试

常规测试：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

无桌面 CI 环境：

```powershell
$env:IMAGEGEN_SKIP_UI = "1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

可选 GPU 冒烟测试：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1 -Full
```

开发要求、文件编码和提交规范见 [开发文档](docs/DEVELOPMENT.md)。

## 构建发行包

在 Windows 上运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\packaging\Build-Release.ps1 -Version 1.0.1
```

构建结果位于 `release/ImageGen-Distribution-1.0.1/`。

## 隐私与安全

- 程序默认只连接本机 ComfyUI。
- 不包含遥测、账户系统或远程上传逻辑。
- 日志和提示词可能包含敏感信息，默认不会被 Git 跟踪。
- 安全漏洞请通过 GitHub Security Advisory 私下报告，详见 [安全策略](SECURITY.md)。
- 使用换脸、人物肖像和生成内容前，必须取得必要授权并遵守法律及平台规则。

详细说明见 [内容与使用政策](docs/CONTENT_AND_USAGE_POLICY.md)。

## 贡献

请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。提交代码前至少运行无 UI 测试，涉及工作流的改动还应运行 GPU 冒烟测试。

## 许可证

项目源代码使用 [MIT License](LICENSE)。第三方组件和模型不包含在本仓库中，其许可证见 [NOTICE.md](NOTICE.md)。
