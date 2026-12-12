using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Windows.Forms;
using Microsoft.Win32;

namespace ImageGenSetup
{
    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            bool silent = args.Any(a => a.Equals("/S", StringComparison.OrdinalIgnoreCase));
            bool noShortcuts = args.Any(a => a.Equals("/NoShortcuts", StringComparison.OrdinalIgnoreCase));
            bool noLaunch = args.Any(a => a.Equals("/NoLaunch", StringComparison.OrdinalIgnoreCase));
            bool noRegister = args.Any(a => a.Equals("/NoRegister", StringComparison.OrdinalIgnoreCase));
            string target = ParseTarget(args);

            if (silent)
            {
                string error;
                bool ok = InstallerEngine.Install(target, !noShortcuts, !noRegister, out error);
                Environment.ExitCode = ok ? 0 : 1;
                return;
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new InstallerForm(target, noLaunch));
        }

        private static string ParseTarget(string[] args)
        {
            string item = args.FirstOrDefault(a => a.StartsWith("/D=", StringComparison.OrdinalIgnoreCase));
            if (item == null) return InstallerEngine.DefaultTarget;
            return item.Substring(3).Trim('"');
        }
    }

    internal static class InstallerEngine
    {
        public const string Version = "1.0.1";
        public static readonly string DefaultTarget = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Programs",
            "ImageGen");

        public static bool Install(string target, bool createShortcuts, bool registerUninstall, out string error)
        {
            error = "";
            string tempRoot = Path.Combine(Path.GetTempPath(), "ImageGen-Setup-" + Guid.NewGuid().ToString("N"));
            try
            {
                target = Path.GetFullPath(target);
                if (target.Length < 10 || target == Path.GetPathRoot(target)) throw new Exception("安装路径无效。");
                Directory.CreateDirectory(tempRoot);
                ExtractPayload(tempRoot);
                CopyDirectory(tempRoot, target);
                Directory.CreateDirectory(Path.Combine(target, "output"));
                Directory.CreateDirectory(Path.Combine(target, "tmp"));

                string installJson = string.Format(
                    "{{\r\n  \"Product\": \"ImageGen\",\r\n  \"Version\": \"{0}\",\r\n  \"InstallRoot\": \"{1}\",\r\n  \"InstalledAt\": \"{2}\"\r\n}}\r\n",
                    Version,
                    JsonEscape(target),
                    DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
                File.WriteAllText(Path.Combine(target, "install.json"), installJson, new UTF8Encoding(true));

                Directory.CreateDirectory(Path.Combine(target, "tmp"));
                File.AppendAllText(
                    Path.Combine(target, "install.log"),
                    DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " Installed " + Version + " to " + target + Environment.NewLine,
                    Encoding.UTF8);

                if (createShortcuts) CreateShortcuts(target);
                if (registerUninstall) RegisterUninstall(target);
                return true;
            }
            catch (Exception ex)
            {
                error = ex.Message;
                try
                {
                    File.WriteAllText(
                        Path.Combine(Path.GetTempPath(), "ImageGen-setup-error.log"),
                        DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + ex.ToString(),
                        Encoding.UTF8);
                }
                catch { }
                return false;
            }
            finally
            {
                try { Directory.Delete(tempRoot, true); } catch { }
            }
        }

        private static void ExtractPayload(string destination)
        {
            Assembly assembly = Assembly.GetExecutingAssembly();
            using (Stream stream = assembly.GetManifestResourceStream("ImageGen.Payload.zip"))
            {
                if (stream == null) throw new Exception("安装包内部资源损坏。");
                using (ZipArchive archive = new ZipArchive(stream, ZipArchiveMode.Read))
                {
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        string relative = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                        string path = Path.GetFullPath(Path.Combine(destination, relative));
                        if (!path.StartsWith(destination, StringComparison.OrdinalIgnoreCase))
                            throw new Exception("安装包包含非法路径。");
                        if (string.IsNullOrEmpty(entry.Name))
                        {
                            Directory.CreateDirectory(path);
                        }
                        else
                        {
                            Directory.CreateDirectory(Path.GetDirectoryName(path));
                            entry.ExtractToFile(path, true);
                        }
                    }
                }
            }
        }

        private static void CopyDirectory(string source, string destination)
        {
            Directory.CreateDirectory(destination);
            foreach (string directory in Directory.GetDirectories(source, "*", SearchOption.AllDirectories))
            {
                string relative = directory.Substring(source.Length).TrimStart(Path.DirectorySeparatorChar);
                Directory.CreateDirectory(Path.Combine(destination, relative));
            }
            foreach (string file in Directory.GetFiles(source, "*", SearchOption.AllDirectories))
            {
                string relative = file.Substring(source.Length).TrimStart(Path.DirectorySeparatorChar);
                string target = Path.Combine(destination, relative);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                if (File.Exists(target)) File.SetAttributes(target, FileAttributes.Normal);
                File.Copy(file, target, true);
            }
        }

        private static void CreateShortcuts(string target)
        {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            string startMenu = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
            string programGroup = Path.Combine(startMenu, "图像生成器");
            Directory.CreateDirectory(programGroup);
            string icon = Path.Combine(target, "imagegen.ico");
            string wscript = Path.Combine(Environment.SystemDirectory, "wscript.exe");
            string launcher = Path.Combine(target, "启动.vbs");
            string uninstaller = Path.Combine(target, "Uninstall.ps1");
            string powershell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");

            CreateShortcut(Path.Combine(desktop, "图像生成器.lnk"), wscript, Quote(launcher), target, icon);
            CreateShortcut(Path.Combine(programGroup, "图像生成器.lnk"), wscript, Quote(launcher), target, icon);
            CreateShortcut(
                Path.Combine(programGroup, "卸载图像生成器.lnk"),
                powershell,
                "-NoProfile -ExecutionPolicy Bypass -File " + Quote(uninstaller),
                target,
                icon);
        }

        private static void CreateShortcut(string path, string target, string arguments, string workingDir, string icon)
        {
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            dynamic shell = Activator.CreateInstance(shellType);
            dynamic shortcut = shell.CreateShortcut(path);
            shortcut.TargetPath = target;
            shortcut.Arguments = arguments;
            shortcut.WorkingDirectory = workingDir;
            shortcut.IconLocation = icon + ",0";
            shortcut.Description = "本地图像生成器（SDXL）";
            shortcut.Save();
        }

        private static void RegisterUninstall(string target)
        {
            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(
                @"Software\Microsoft\Windows\CurrentVersion\Uninstall\ImageGen"))
            {
                string powershell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
                string uninstaller = Path.Combine(target, "Uninstall.ps1");
                key.SetValue("DisplayName", "本地图像生成器（SDXL）");
                key.SetValue("DisplayVersion", Version);
                key.SetValue("Publisher", "Local ImageGen");
                key.SetValue("InstallLocation", target);
                key.SetValue("DisplayIcon", Path.Combine(target, "imagegen.ico"));
                key.SetValue("UninstallString", Quote(powershell) + " -NoProfile -ExecutionPolicy Bypass -File " + Quote(uninstaller));
                key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            }
        }

        private static string Quote(string value)
        {
            return "\"" + value + "\"";
        }

        private static string JsonEscape(string value)
        {
            return value.Replace("\\", "\\\\").Replace("\"", "\\\"");
        }

        public static void Launch(string target)
        {
            string launcher = Path.Combine(target, "启动.vbs");
            Process.Start(new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.SystemDirectory, "wscript.exe"),
                Arguments = Quote(launcher),
                WorkingDirectory = target
            });
        }
    }

    internal sealed class InstallerForm : Form
    {
        private readonly TextBox pathBox;
        private readonly CheckBox shortcutBox;
        private readonly CheckBox launchBox;
        private readonly Button installButton;
        private readonly ProgressBar progress;
        private readonly Label status;
        private readonly bool suppressLaunch;

        public InstallerForm(string target, bool suppressLaunch)
        {
            this.suppressLaunch = suppressLaunch;
            Text = "图像生成器安装程序 1.0.1";
            ClientSize = new Size(640, 392);
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            Font = new Font("Microsoft YaHei UI", 9F);
            BackColor = Color.FromArgb(244, 246, 249);

            Label title = new Label();
            title.Text = "本地图像生成器（SDXL）";
            title.Font = new Font("Microsoft YaHei UI", 17F, FontStyle.Bold);
            title.ForeColor = Color.FromArgb(30, 50, 70);
            title.AutoSize = true;
            title.Location = new Point(28, 24);
            Controls.Add(title);

            Label subtitle = new Label();
            subtitle.Text = "轻量安装包 · 首次启动下载 ComfyUI 与模型";
            subtitle.ForeColor = Color.FromArgb(85, 95, 110);
            subtitle.AutoSize = true;
            subtitle.Location = new Point(31, 66);
            Controls.Add(subtitle);

            Label pathLabel = new Label();
            pathLabel.Text = "安装目录";
            pathLabel.AutoSize = true;
            pathLabel.Location = new Point(31, 110);
            Controls.Add(pathLabel);

            pathBox = new TextBox();
            pathBox.Text = target;
            pathBox.Location = new Point(31, 134);
            pathBox.Size = new Size(500, 28);
            Controls.Add(pathBox);

            Button browse = new Button();
            browse.Text = "浏览...";
            browse.Location = new Point(539, 132);
            browse.Size = new Size(72, 30);
            browse.Click += Browse_Click;
            Controls.Add(browse);

            shortcutBox = new CheckBox();
            shortcutBox.Text = "创建桌面和开始菜单快捷方式";
            shortcutBox.Checked = true;
            shortcutBox.AutoSize = true;
            shortcutBox.Location = new Point(31, 182);
            Controls.Add(shortcutBox);

            launchBox = new CheckBox();
            launchBox.Text = "安装完成后启动";
            launchBox.Checked = true;
            launchBox.AutoSize = true;
            launchBox.Location = new Point(31, 214);
            Controls.Add(launchBox);

            progress = new ProgressBar();
            progress.Location = new Point(31, 258);
            progress.Size = new Size(580, 14);
            progress.Style = ProgressBarStyle.Marquee;
            progress.MarqueeAnimationSpeed = 0;
            Controls.Add(progress);

            status = new Label();
            status.Text = "准备安装";
            status.ForeColor = Color.FromArgb(80, 90, 105);
            status.Location = new Point(31, 281);
            status.Size = new Size(580, 24);
            Controls.Add(status);

            installButton = new Button();
            installButton.Text = "安装";
            installButton.Font = new Font("Microsoft YaHei UI", 10F, FontStyle.Bold);
            installButton.BackColor = Color.FromArgb(36, 112, 190);
            installButton.ForeColor = Color.White;
            installButton.FlatStyle = FlatStyle.Flat;
            installButton.FlatAppearance.BorderSize = 0;
            installButton.Location = new Point(391, 326);
            installButton.Size = new Size(104, 38);
            installButton.Click += Install_Click;
            Controls.Add(installButton);

            Button cancel = new Button();
            cancel.Text = "取消";
            cancel.Location = new Point(507, 326);
            cancel.Size = new Size(104, 38);
            cancel.Click += delegate { Close(); };
            Controls.Add(cancel);
        }

        private void Browse_Click(object sender, EventArgs e)
        {
            using (FolderBrowserDialog dialog = new FolderBrowserDialog())
            {
                dialog.Description = "选择安装目录";
                dialog.ShowNewFolderButton = true;
                dialog.SelectedPath = pathBox.Text;
                if (dialog.ShowDialog(this) == DialogResult.OK) pathBox.Text = dialog.SelectedPath;
            }
        }

        private void Install_Click(object sender, EventArgs e)
        {
            string target = pathBox.Text.Trim();
            if (target.Length == 0)
            {
                MessageBox.Show(this, "请选择安装目录。", "安装目录", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            installButton.Enabled = false;
            progress.MarqueeAnimationSpeed = 30;
            status.Text = "正在释放程序文件...";

            BackgroundWorker worker = new BackgroundWorker();
            worker.DoWork += delegate(object sender2, DoWorkEventArgs args)
            {
                string error;
                bool ok = InstallerEngine.Install(target, shortcutBox.Checked, true, out error);
                args.Result = new object[] { ok, error };
            };
            worker.RunWorkerCompleted += delegate(object sender3, RunWorkerCompletedEventArgs args)
            {
                object[] result = (object[])args.Result;
                bool ok = (bool)result[0];
                string error = (string)result[1];
                progress.MarqueeAnimationSpeed = 0;
                installButton.Enabled = true;
                if (ok)
                {
                    status.Text = "安装完成";
                    MessageBox.Show(this, "图像生成器已安装完成。", "安装成功", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    if (!suppressLaunch && launchBox.Checked) InstallerEngine.Launch(target);
                    Close();
                }
                else
                {
                    status.Text = "安装失败";
                    MessageBox.Show(this, error, "安装失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
            };
            worker.RunWorkerAsync();
        }
    }
}
