# Publish to GitHub

This folder is already initialized as a local Git repository after the first commit. Remote publishing requires the repository owner and visibility to be chosen explicitly.

## Create the remote repository

Create an empty GitHub repository, for example:

```text
ImageGen-SDXL
```

Do not initialize it with a README, license, or `.gitignore`; those files already exist locally.

## Add the remote

```powershell
git remote add origin https://github.com/<ACCOUNT>/ImageGen-SDXL.git
git push -u origin main
```

## Recommended GitHub settings

- Add a clear repository description.
- Add topics: `sdxl`, `comfyui`, `windows`, `powershell`, `winforms`, `image-generation`.
- Enable Issues.
- Enable Actions.
- Enable private vulnerability reporting under Security settings.
- Protect `main` and require the Windows CI check.
- Add a code signing certificate before publishing release executables.

## Release files

Build local release artifacts with:

```powershell
.\packaging\Build-Release.ps1 -Version 1.0.1
```

Upload the Setup EXE, portable ZIP and SHA256 checksums to a GitHub Release. Do not commit large model files or generated images.
