# Contributing

感谢参与 ImageGen-SDXL。

## 提交前检查

1. 不要在仓库中提交模型、ComfyUI 安装目录、生成图片、日志、历史记录、备份或用户配置。
2. 不要提交密钥、令牌、个人信息或未经授权的肖像。
3. 运行无 UI 测试：

```powershell
$env:IMAGEGEN_SKIP_UI = "1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

4. 涉及 ComfyUI 节点或工作流时，运行 `-Full` GPU 冒烟测试。
5. 提交前执行 `git diff --check`。

## 编码规则

- `.ps1`：UTF-8 with BOM，CRLF，兼容 Windows PowerShell 5.1。
- `.cmd`、`.vbs`：纯 ASCII，不带 BOM。
- `.md`、`.json`、`.yml`：UTF-8，LF。

## Pull Request

- 保持改动范围清晰。
- 说明问题、方案和验证方式。
- UI 改动建议附脱敏截图。
- 不得提交他人的肖像、受版权保护的测试图片或带 NSFW 内容的素材。

## 许可证

提交贡献即表示你同意以 MIT License 授权该贡献，并确认有权提交相关内容。
