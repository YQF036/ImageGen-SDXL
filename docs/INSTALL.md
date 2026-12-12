# Installation

## Requirements

- Windows 10/11 x64
- Windows PowerShell 5.1
- NVIDIA GPU, 8 GB VRAM recommended
- 16 GB RAM
- ComfyUI portable or compatible Python installation
- Internet access for initial dependency installation

## Required ComfyUI custom nodes

- ComfyUI Impact Pack
- ComfyUI Impact Subpack
- comfyui_controlnet_aux
- ComfyUI_IPAdapter_plus
- ComfyUI-ReActor

## Required models

Default paths below are relative to the ComfyUI root.

```text
ComfyUI/models/checkpoints/Juggernaut-XL-v9.safetensors
ComfyUI/models/controlnet/openpose-sdxl.safetensors
ComfyUI/models/ipadapter/ip-adapter-plus-face_sdxl_vit-h.safetensors
ComfyUI/models/clip_vision/CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors
ComfyUI/models/ultralytics/bbox/face_yolov8m.pt
ComfyUI/models/ultralytics/bbox/hand_yolov8s.pt
ComfyUI/models/ultralytics/bbox/foot_yolov8x_v2.pt
ComfyUI/models/insightface/inswapper_128.onnx
```

DWPose models are stored under the ControlNet Aux custom node and can be downloaded automatically by that node.

## Existing ComfyUI

Set the ComfyUI root before launching:

```powershell
$env:IMAGEGEN_COMFYUI_ROOT = "D:\ComfyUI_windows_portable"
.\图像生成器.cmd
```

The root must contain:

```text
ComfyUI\main.py
python_embeded\python.exe
```

## First run

The application starts ComfyUI in a hidden process with `--lowvram`, waits for port `8188`, and then submits the selected workflow.

If ComfyUI is already running, that process is detected and reused. Closing the generator will stop the ComfyUI process associated with port `8188`.

## Troubleshooting

Run:

```powershell
.\packaging\Diagnostics.ps1
```

Inspect:

- `tmp/comfyui-server.out.log`
- `tmp/comfyui-server.err.log`
- `bootstrap.log`
- generation history errors
