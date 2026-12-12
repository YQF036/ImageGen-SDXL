# Architecture

## Overview

ImageGen-SDXL is a Windows PowerShell 5.1 and WinForms application. It does not embed an inference engine; it submits ComfyUI API workflows to a local ComfyUI server and monitors execution through HTTP and WebSocket.

## Main modules

| Module | Responsibility |
| --- | --- |
| `ImageGen.ps1` | Application bootstrap, main window, generation orchestration and ComfyUI process lifecycle |
| `AppConfig.ps1` | Output/input/temp retention configuration |
| `CleanupManager.ps1` | Expired input, zero-byte output and temporary file cleanup |
| `GenerationState.ps1` | Per-generation state object |
| `GenerationHistory.ps1` | JSON history, history UI and log access |
| `TemplateUI.ps1` | Prompt template management |
| `PromptEditorUI.ps1` | Prompt phrase editing and weighted phrase tools |
| `RepairUI.ps1` | Mask-based limb repair |
| `SwapUI.ps1` | ReActor face swap |
| `WorkflowOptimizer.ps1` | Workflow construction and preflight checks |

## Generation flow

```text
UI input
  -> prerequisite validation
  -> reference preparation
  -> workflow construction
  -> POST /prompt
  -> WebSocket progress
  -> GET /history/{prompt_id}
  -> download /view output
  -> optional post-processing stages
  -> history and preview
```

## Reference modes

The three optional inputs are:

- composition reference
- pose reference
- face reference

They produce eight combinations. Face identity is injected in the first sampling stage. For two-stage workflows, the second stage uses the base model with low denoise as a cleanup pass to avoid repeated IPAdapter noise.

## Files and lifecycle

- `output/`: downloaded generated images.
- `tmp/`: settings, generation history, prompt history, logs and temporary masks.
- ComfyUI input directory: short-lived reference files copied for workflows.
- History is capped at 200 entries.
- Cleanup retains the newest configured number of generated images.

## Security boundaries

- The application is intended to communicate with a loopback ComfyUI endpoint.
- Generated images and reference images remain local unless the user configures another ComfyUI URL.
- Shell execution is kept within PowerShell and launcher scripts.
- User-controlled file paths are passed through quoted `-LiteralPath` operations where practical.
- The project does not include authentication or multi-user isolation.
