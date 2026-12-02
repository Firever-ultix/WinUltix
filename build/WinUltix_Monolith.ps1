# WINULTIX v3.33 - ZERO-WMI MONOLITH (https://github.com/Firever-ultix/WinUltix)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
if (-not [string]::IsNullOrWhiteSpace($PSCommandPath) -and (Test-Path -LiteralPath $PSCommandPath)) {
Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
} else {
Write-Warning "WinUltix requires Administrator privileges. Please launch PowerShell / Terminal as Administrator."
}
return
}
$Global:AppVersion = "v3.33"
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($script:MyInvocation.MyCommand.Path) { Split-Path $script:MyInvocation.MyCommand.Path } else { [System.AppDomain]::CurrentDomain.BaseDirectory.TrimEnd("\") }
$baselineFunctions = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($fn in (Get-ChildItem -Path Function:\)) {
[void]$baselineFunctions.Add($fn.Name)
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.ServiceProcess
if (-not ([System.Management.Automation.PSTypeName]'WinUltix.NativeMethods').Type) {
Add-Type -ReferencedAssemblies @("System.Windows.Forms", "System.Drawing") -TypeDefinition @"
    using System;
    using System.Collections;
    using System.Collections.Concurrent;
    using System.Collections.Generic;
    using System.Drawing;
    using System.Globalization;
    using System.Runtime.CompilerServices;
    using System.Runtime.InteropServices;
    using System.Text;
    using System.Threading;
    using System.Windows.Forms;

    namespace WinUltix {
        // DWM Dark Title Bar, High-DPI GDI Scaling, Icon Extractor & Fast Kernel32 Queries
        public static class NativeMethods {
            private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
            private struct MEMORYSTATUSEX {
                public uint dwLength;
                public uint dwMemoryLoad;
                public ulong ullTotalPhys;
                public ulong ullAvailPhys;
                public ulong ullTotalPageFile;
                public ulong ullAvailPageFile;
                public ulong ullTotalVirtual;
                public ulong ullAvailVirtual;
                public ulong ullAvailExtendedVirtual;
            }

            [DllImport("dwmapi.dll", PreserveSig = true)]
            private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

            [DllImport("user32.dll", SetLastError = true)]
            private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

            [DllImport("shell32.dll", SetLastError = true)]
            private static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string AppID);

            [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
            private static extern uint PrivateExtractIconsW(
                string szFileName, int nIconIndex, int cxIcon, int cyIcon,
                IntPtr[] phicon, uint[] piconid, uint nIcons, uint flags);

            [DllImport("user32.dll", SetLastError = true)]
            public static extern bool DestroyIcon(IntPtr hIcon);

            [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
            [return: MarshalAs(UnmanagedType.Bool)]
            private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, int dwProcessId);

            [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName, ref uint lpdwSize);

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool CloseHandle(IntPtr hObject);

            [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
            private static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);

            private const uint SPI_SETMOUSE = 0x0004;
            private const uint SPIF_UPDATEINIFILE = 0x01;
            private const uint SPIF_SENDCHANGE = 0x02;

            public static bool ApplyLiveMouseParams(int threshold1, int threshold2, int speed) {
                int[] mouseParams = new int[3] { threshold1, threshold2, speed };
                return SystemParametersInfoW(SPI_SETMOUSE, 0, mouseParams, SPIF_UPDATEINIFILE | SPIF_SENDCHANGE);
            }

            [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
            private static extern int SetWindowTheme(IntPtr hWnd, string pszSubAppName, string pszSubIdList);

            [DllImport("uxtheme.dll", EntryPoint = "#135", SetLastError = true, CharSet = CharSet.Unicode)]
            private static extern int SetPreferredAppMode(int preferredAppMode);

            [DllImport("uxtheme.dll", EntryPoint = "#136", SetLastError = true, CharSet = CharSet.Unicode)]
            private static extern void FlushMenuThemes();

            private static volatile bool _darkAppModeInit = false;

            public static void EnsureDarkAppMode() {
                if (_darkAppModeInit) return;
                _darkAppModeInit = true;
                try {
                    SetPreferredAppMode(2); // ForceDark (Windows 10 1903+ / Windows 11)
                    FlushMenuThemes();
                } catch { }
            }

            public static void EnableDarkScrollbars(IntPtr handle) {
                if (handle == IntPtr.Zero) return;
                EnsureDarkAppMode();
                try {
                    SetWindowTheme(handle, "DarkMode_Explorer", null);
                } catch { }
            }

            public static void EnableDarkTitleBar(IntPtr handle) {
                if (handle == IntPtr.Zero) return;
                EnsureDarkAppMode();
                int useDark = 1;
                if (DwmSetWindowAttribute(handle, 20, ref useDark, sizeof(int)) != 0) {
                    DwmSetWindowAttribute(handle, 19, ref useDark, sizeof(int));
                }
            }

            public static void EnableGdiDpiScaling() {
                try { SetCurrentProcessExplicitAppUserModelID("Firever.WinUltix"); } catch { }
                try { SetProcessDpiAwarenessContext(new IntPtr(-5)); } catch { }
            }

            public static Bitmap ExtractHighResExeIcon(string exePath, int size) {
                IntPtr[] hIcons = new IntPtr[1];
                uint[] ids = new uint[1];
                uint count = PrivateExtractIconsW(exePath, 0, size, size, hIcons, ids, 1, 0);
                if (count > 0 && hIcons[0] != IntPtr.Zero) {
                    try {
                        using (Icon ico = Icon.FromHandle(hIcons[0])) {
                            return ico.ToBitmap();
                        }
                    } catch {
                        try { return Bitmap.FromHicon(hIcons[0]); } catch { }
                    } finally {
                        DestroyIcon(hIcons[0]);
                    }
                }
                return null;
            }

            public static int GetTotalPhysicalMemoryKB() {
                MEMORYSTATUSEX mem = new MEMORYSTATUSEX();
                mem.dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
                if (GlobalMemoryStatusEx(ref mem) && mem.ullTotalPhys > 0) {
                    ulong kb = mem.ullTotalPhys / 1024UL;
                    return (kb > (ulong)int.MaxValue) ? int.MaxValue : (int)kb;
                }
                return 16777216;
            }

            public static string GetProcessExecutablePath(int pid) {
                if (pid <= 4) return "";
                IntPtr hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
                if (hProc == IntPtr.Zero) return "";
                try {
                    uint capacity = 1024;
                    StringBuilder sb = new StringBuilder((int)capacity);
                    if (QueryFullProcessImageNameW(hProc, 0, sb, ref capacity)) {
                        return sb.ToString();
                    }
                } finally {
                    CloseHandle(hProc);
                }
                return "";
            }

            [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern IntPtr CreateFileW(
                string lpFileName, uint dwDesiredAccess, uint dwShareMode,
                IntPtr lpSecurityAttributes, uint dwCreationDisposition,
                uint dwFlagsAndAttributes, IntPtr hTemplateFile);

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool DeviceIoControl(
                IntPtr hDevice, uint dwIoControlCode,
                IntPtr lpInBuffer, uint nInBufferSize,
                out uint lpOutBuffer, uint nOutBufferSize,
                out uint lpBytesReturned, IntPtr lpOverlapped);

            private const uint FSCTL_IS_VOLUME_DIRTY = 0x00090078;

            public static int IsVolumeDirty(string driveName) {
                if (string.IsNullOrWhiteSpace(driveName)) return -1;
                string cleanDrive = driveName.Trim().TrimEnd('\\');
                if (!cleanDrive.EndsWith(":", StringComparison.Ordinal)) cleanDrive += ":";
                IntPtr hVol = CreateFileW(@"\\.\" + cleanDrive, 0x80000000U, 3U, IntPtr.Zero, 3U, 0U, IntPtr.Zero);
                if (hVol == IntPtr.Zero || hVol == new IntPtr(-1)) return -1;
                try {
                    uint flags = 0, ret = 0;
                    if (DeviceIoControl(hVol, FSCTL_IS_VOLUME_DIRTY, IntPtr.Zero, 0U, out flags, 4U, out ret, IntPtr.Zero)) {
                        return ((flags & 1U) != 0U) ? 1 : 0;
                    }
                } finally {
                    CloseHandle(hVol);
                }
                return -1;
            }
        }

        // Non-Invasive Shell & Taskbar Broadcast Interop
        public static class ShellInterop {
            private static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);
            private const uint WM_SETTINGCHANGE = 0x001A;
            private const uint SMTO_ABORTIFHUNG = 0x0002;
            private const int SHCNE_ASSOCCHANGED = 0x08000000;
            private const uint SHCNF_IDLIST = 0x0000;
            private const uint SHCNF_FLUSHNOWAIT = 0x2000;

            [DllImport("shell32.dll")]
            public static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);

            [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
            public static extern IntPtr SendMessageTimeout(
                IntPtr hWnd, uint Msg, IntPtr wParam, string lParam,
                uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

            public static void BroadcastShellRefresh() {
                IntPtr result;
                SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST | SHCNF_FLUSHNOWAIT, IntPtr.Zero, IntPtr.Zero);
                SendMessageTimeout(HWND_BROADCAST, WM_SETTINGCHANGE, IntPtr.Zero, "TraySettings", SMTO_ABORTIFHUNG, 100, out result);
                SendMessageTimeout(HWND_BROADCAST, WM_SETTINGCHANGE, IntPtr.Zero, "ShellState", SMTO_ABORTIFHUNG, 100, out result);
                SendMessageTimeout(HWND_BROADCAST, WM_SETTINGCHANGE, IntPtr.Zero, "Policy", SMTO_ABORTIFHUNG, 100, out result);
                SendMessageTimeout(HWND_BROADCAST, WM_SETTINGCHANGE, IntPtr.Zero, "Environment", SMTO_ABORTIFHUNG, 100, out result);
            }
        }

        // Token Privilege Escalation & Live SCM Service Configurator
        public static class PrivilegeEnabler {
            private const uint SC_MANAGER_CONNECT = 0x0001;
            private const uint SERVICE_CHANGE_CONFIG = 0x0002;
            private const uint SERVICE_START = 0x0010;
            private const uint SERVICE_STOP = 0x0020;
            private const uint DELETE = 0x00010000;
            private const uint SERVICE_CONTROL_STOP = 0x00000001;
            private const uint SERVICE_NO_CHANGE = 0xFFFFFFFF;

            [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
            private static extern bool AdjustTokenPrivileges(IntPtr htok, bool disall, ref TokPriv1Luid newst, int len, IntPtr prev, IntPtr relen);

            [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
            private static extern bool OpenProcessToken(IntPtr h, uint acc, ref IntPtr phtok);

            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool LookupPrivilegeValue(string host, string name, ref long pluid);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern IntPtr OpenSCManagerW(string machineName, string databaseName, uint dwAccess);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern IntPtr OpenServiceW(IntPtr hSCManager, string lpServiceName, uint dwDesiredAccess);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern bool ChangeServiceConfigW(
                IntPtr hService, uint dwServiceType, uint dwStartType, uint dwErrorControl,
                string lpBinaryPathName, string lpLoadOrderGroup, IntPtr lpdwTagId,
                string lpDependencies, string lpServiceStartName, string lpPassword, string lpDisplayName);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern bool StartServiceW(IntPtr hService, uint dwNumServiceArgs, IntPtr lpServiceArgVectors);

            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool ControlService(IntPtr hService, uint dwControl, out SERVICE_STATUS lpServiceStatus);

            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool DeleteService(IntPtr hService);
            
            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool QueryServiceObjectSecurity(
                IntPtr hService, uint dwSecurityInformation, byte[] lpSecurityDescriptor,
                uint cbBufSize, out uint pcbBytesNeeded);

            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool SetServiceObjectSecurity(
                IntPtr hService, uint dwSecurityInformation, byte[] lpSecurityDescriptor);

            [DllImport("advapi32.dll", SetLastError = true)]
            private static extern bool CloseServiceHandle(IntPtr hSCObject);

            [DllImport("kernel32.dll", ExactSpelling = true)]
            private static extern IntPtr GetCurrentProcess();

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool CloseHandle(IntPtr hObject);

            private const uint READ_CONTROL = 0x00020000;
            private const uint WRITE_DAC = 0x00040000;
            private const uint WRITE_OWNER = 0x00080000;
            private const int SERVICE_ALL_ACCESS = 0x000F01FF;
            private const uint OWNER_SECURITY_INFORMATION = 0x00000001;
            private const uint DACL_SECURITY_INFORMATION = 0x00000004;

            [StructLayout(LayoutKind.Sequential, Pack = 1)]
            private struct TokPriv1Luid {
                public int Count;
                public long Luid;
                public int Attr;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct SERVICE_STATUS {
                public uint dwServiceType;
                public uint dwCurrentState;
                public uint dwControlsAccepted;
                public uint dwWin32ExitCode;
                public uint dwServiceSpecificExitCode;
                public uint dwCheckPoint;
                public uint dwWaitHint;
            }

            public static void EnablePrivilege(string privilege) {
                IntPtr htok = IntPtr.Zero;
                if (!OpenProcessToken(GetCurrentProcess(), 0x00000028U, ref htok)) return;
                try {
                    TokPriv1Luid tp = new TokPriv1Luid { Count = 1, Luid = 0, Attr = 0x00000002 };
                    if (LookupPrivilegeValue(null, privilege, ref tp.Luid)) {
                        AdjustTokenPrivileges(htok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
                    }
                } finally {
                    if (htok != IntPtr.Zero) CloseHandle(htok);
                }
            }

            private static bool GrantAdminServiceAccess(IntPtr hScm, string serviceName) {
                var adminSid = new System.Security.Principal.SecurityIdentifier(
                    System.Security.Principal.WellKnownSidType.BuiltinAdministratorsSid, null);

                IntPtr hSvcDac = OpenServiceW(hScm, serviceName, READ_CONTROL | WRITE_DAC);
                if (hSvcDac == IntPtr.Zero) {
                    EnablePrivilege("SeTakeOwnershipPrivilege");
                    IntPtr hSvcOwn = OpenServiceW(hScm, serviceName, WRITE_OWNER);
                    if (hSvcOwn != IntPtr.Zero) {
                        try {
                            var ownerSd = new System.Security.AccessControl.RawSecurityDescriptor(
                                System.Security.AccessControl.ControlFlags.None, adminSid, null, null, null);
                            byte[] ownerBytes = new byte[ownerSd.BinaryLength];
                            ownerSd.GetBinaryForm(ownerBytes, 0);
                            SetServiceObjectSecurity(hSvcOwn, OWNER_SECURITY_INFORMATION, ownerBytes);
                        } finally {
                            CloseServiceHandle(hSvcOwn);
                        }
                        hSvcDac = OpenServiceW(hScm, serviceName, READ_CONTROL | WRITE_DAC);
                    }
                }

                if (hSvcDac == IntPtr.Zero) return false;
                try {
                    uint needed = 0;
                    QueryServiceObjectSecurity(hSvcDac, DACL_SECURITY_INFORMATION, null, 0, out needed);
                    if (needed == 0) return false;

                    byte[] sdBuf = new byte[needed];
                    if (!QueryServiceObjectSecurity(hSvcDac, DACL_SECURITY_INFORMATION, sdBuf, needed, out needed)) {
                        return false;
                    }

                    var rsd = new System.Security.AccessControl.RawSecurityDescriptor(sdBuf, 0);
                    if (rsd.DiscretionaryAcl == null) {
                        rsd.DiscretionaryAcl = new System.Security.AccessControl.RawAcl(2, 1);
                    }
                    rsd.DiscretionaryAcl.InsertAce(0, new System.Security.AccessControl.CommonAce(
                        System.Security.AccessControl.AceFlags.None,
                        System.Security.AccessControl.AceQualifier.AccessAllowed,
                        SERVICE_ALL_ACCESS,
                        adminSid,
                        false,
                        null));

                    byte[] newSd = new byte[rsd.BinaryLength];
                    rsd.GetBinaryForm(newSd, 0);
                    return SetServiceObjectSecurity(hSvcDac, DACL_SECURITY_INFORMATION, newSd);
                } catch {
                    return false;
                } finally {
                    CloseServiceHandle(hSvcDac);
                }
            }

            public static bool SetServiceConfigLive(string serviceName, int startType, bool startNow) {
                if (string.IsNullOrWhiteSpace(serviceName)) return false;
                bool changeConfig = (startType >= 0 && startType <= 4);
                uint access = (changeConfig ? SERVICE_CHANGE_CONFIG : 0U) | (startNow ? SERVICE_START : 0U);
                if (access == 0U) return false;

                IntPtr hScm = IntPtr.Zero;
                IntPtr hSvc = IntPtr.Zero;

                try {
                    hScm = OpenSCManagerW(null, null, SC_MANAGER_CONNECT);
                    if (hScm == IntPtr.Zero) return false;
                    hSvc = OpenServiceW(hScm, serviceName, access);
                    if (hSvc == IntPtr.Zero && GrantAdminServiceAccess(hScm, serviceName)) {
                        hSvc = OpenServiceW(hScm, serviceName, access);
                    }
                    if (hSvc == IntPtr.Zero) return false;

                    bool ok = true;
                    if (changeConfig) {
                        ok = ChangeServiceConfigW(
                            hSvc, SERVICE_NO_CHANGE, (uint)startType, SERVICE_NO_CHANGE,
                            null, null, IntPtr.Zero, null, null, null, null);
                    }

                    if (startNow && startType != 4) {
                        if (!StartServiceW(hSvc, 0, IntPtr.Zero)) {
                            int win32Err = Marshal.GetLastWin32Error();
                            // ERROR_SERVICE_ALREADY_RUNNING (1056) is an idempotent success
                            if (win32Err != 1056) {
                                ok = false;
                            }
                        }
                    }
                    return ok;
                } finally {
                    if (hSvc != IntPtr.Zero) CloseServiceHandle(hSvc);
                    if (hScm != IntPtr.Zero) CloseServiceHandle(hScm);
                }
            }

            public static bool StopServiceLive(string serviceName) {
                if (string.IsNullOrWhiteSpace(serviceName)) return false;
                IntPtr hScm = IntPtr.Zero;
                IntPtr hSvc = IntPtr.Zero;

                try {
                    hScm = OpenSCManagerW(null, null, SC_MANAGER_CONNECT);
                    if (hScm == IntPtr.Zero) return false;
                    hSvc = OpenServiceW(hScm, serviceName, SERVICE_STOP);
                    if (hSvc == IntPtr.Zero && GrantAdminServiceAccess(hScm, serviceName)) {
                        hSvc = OpenServiceW(hScm, serviceName, SERVICE_STOP);
                    }
                    if (hSvc == IntPtr.Zero) return false;

                    SERVICE_STATUS status;
                    return ControlService(hSvc, SERVICE_CONTROL_STOP, out status);
                } finally {
                    if (hSvc != IntPtr.Zero) CloseServiceHandle(hSvc);
                    if (hScm != IntPtr.Zero) CloseServiceHandle(hScm);
                }
            }

            public static int DeleteServiceLive(string serviceName) {
                if (string.IsNullOrWhiteSpace(serviceName)) return 87;
                IntPtr hScm = IntPtr.Zero;
                IntPtr hSvc = IntPtr.Zero;

                try {
                    hScm = OpenSCManagerW(null, null, SC_MANAGER_CONNECT);
                    if (hScm == IntPtr.Zero) return Marshal.GetLastWin32Error();

                    hSvc = OpenServiceW(hScm, serviceName, DELETE);
                    if (hSvc == IntPtr.Zero && GrantAdminServiceAccess(hScm, serviceName)) {
                        hSvc = OpenServiceW(hScm, serviceName, DELETE);
                    }
                    if (hSvc == IntPtr.Zero) return Marshal.GetLastWin32Error();

                    if (DeleteService(hSvc)) return 0;
                    return Marshal.GetLastWin32Error();
                } finally {
                    if (hSvc != IntPtr.Zero) CloseServiceHandle(hSvc);
                    if (hScm != IntPtr.Zero) CloseServiceHandle(hScm);
                }
            }
        }

        // COM IApplicationActivationManager for Native Start Menu Compilation
        [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        public interface IApplicationActivationManager {
            IntPtr ActivateApplication([In] String appUserModelId, [In] String arguments, [In] UInt32 options, [Out] out UInt32 processId);
        }

        [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
        public class AppActivator : IApplicationActivationManager {
            [MethodImpl(MethodImplOptions.InternalCall, MethodCodeType = MethodCodeType.Runtime)]
            public extern IntPtr ActivateApplication([In] String appUserModelId, [In] String arguments, [In] UInt32 options, [Out] out UInt32 processId);
        }

        // Fast Numeric-Aware, Tie-Safe & Multi-Mode Column Sorter for WinForms ListViews
        public class ListViewColumnSorter : IComparer {
            public int ColumnToSort = 0;
            public SortOrder OrderOfSort = SortOrder.None;
            private CaseInsensitiveComparer ObjectCompare = new CaseInsensitiveComparer();

            private static bool TryParseSortableNumber(string s, out double val) {
                val = 0;
                if (string.IsNullOrWhiteSpace(s)) return false;
                string clean = s.Trim();

                // Natural numeric sort for DriverStore oemXX.inf packages
                if (clean.Length > 7 && clean.StartsWith("oem", StringComparison.OrdinalIgnoreCase) && clean.EndsWith(".inf", StringComparison.OrdinalIgnoreCase)) {
                    string numPart = clean.Substring(3, clean.Length - 7);
                    if (double.TryParse(numPart, NumberStyles.Integer, CultureInfo.InvariantCulture, out val)) return true;
                }

                // Strip leading "Max: " prefix if sorting by Peak column
                if (clean.StartsWith("Max:", StringComparison.OrdinalIgnoreCase)) {
                    clean = clean.Substring(4).Trim();
                }

                // Strip live driver overhead suffix: "142.5 us/s", "85.0 us (1s: ...)" -> leading float
                int usIdx = clean.IndexOf(" \u00B5s", StringComparison.OrdinalIgnoreCase);
                if (usIdx < 0) usIdx = clean.IndexOf(" us", StringComparison.OrdinalIgnoreCase);
                if (usIdx > 0) {
                    clean = clean.Substring(0, usIdx).Trim();
                }

                // Strip trailing unit or core annotation: " MB", " KB", " GB", "%", or " (Core X)"
                int parenIdx = clean.IndexOf(" (Core ", StringComparison.OrdinalIgnoreCase);
                if (parenIdx > 0) {
                    clean = clean.Substring(0, parenIdx).Trim();
                } else if (clean.EndsWith(" MB", StringComparison.OrdinalIgnoreCase) ||
                           clean.EndsWith(" KB", StringComparison.OrdinalIgnoreCase) ||
                           clean.EndsWith(" GB", StringComparison.OrdinalIgnoreCase)) {
                    clean = clean.Substring(0, clean.Length - 3).Trim();
                } else if (clean.EndsWith("%", StringComparison.Ordinal)) {
                    clean = clean.Substring(0, clean.Length - 1).Trim();
                }

                clean = clean.Replace("\u00A0", "").Replace(" ", "").Replace(',', '.');
                return double.TryParse(clean, NumberStyles.Float, CultureInfo.InvariantCulture, out val);
            }

            public int Compare(object x, object y) {
                if (OrderOfSort == SortOrder.None) return 0;
                ListViewItem listviewX = (ListViewItem)x;
                ListViewItem listviewY = (ListViewItem)y;

                // ColumnToSort == -1: Special sort by SubItems[4] 1s instantaneous load "(1s: XX.X)"
                string textX, textY;
                if (ColumnToSort == -1) {
                    textX = (listviewX.SubItems.Count > 4) ? listviewX.SubItems[4].Text : "";
                    textY = (listviewY.SubItems.Count > 4) ? listviewY.SubItems[4].Text : "";
                    int idxX = textX.IndexOf("1s:", StringComparison.OrdinalIgnoreCase);
                    int idxY = textY.IndexOf("1s:", StringComparison.OrdinalIgnoreCase);
                    if (idxX >= 0) textX = textX.Substring(idxX + 3).TrimEnd(')', ' ');
                    if (idxY >= 0) textY = textY.Substring(idxY + 3).TrimEnd(')', ' ');
                } else {
                    textX = (ColumnToSort >= 0 && ColumnToSort < listviewX.SubItems.Count) ? listviewX.SubItems[ColumnToSort].Text : "";
                    textY = (ColumnToSort >= 0 && ColumnToSort < listviewY.SubItems.Count) ? listviewY.SubItems[ColumnToSort].Text : "";
                }

                int compareResult;
                double numX, numY;
                if (TryParseSortableNumber(textX, out numX) && TryParseSortableNumber(textY, out numY)) {
                    compareResult = numX.CompareTo(numY);
                } else {
                    compareResult = ObjectCompare.Compare(textX, textY);
                }

                if (OrderOfSort == SortOrder.Descending) compareResult = -compareResult;

                // Deterministic tie-breaker by SubItem[1] (Device Name) to prevent unstable QuickSort row jitter on 0.0 ties
                if (compareResult == 0 && listviewX.SubItems.Count > 1 && listviewY.SubItems.Count > 1) {
                    compareResult = ObjectCompare.Compare(listviewX.SubItems[1].Text, listviewY.SubItems[1].Text);
                }
                return compareResult;
            }
        }

        // Native CPU Core & L3 Cache Topology Inspector (3D V-Cache & Hybrid P/E Detection)
        public class CoreRecord {
            public byte Flags;
            public byte EfficiencyClass;
            public long Mask;
        }

        public class L3CacheRecord {
            public uint SizeBytes;
            public long Mask;
        }

        // Native Zero-WMI SMBIOS Type 17 (Memory Device) Parser via kernel32!GetSystemFirmwareTable (<0.1ms)
        public static class SmbiosRamInfo {
            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern uint GetSystemFirmwareTable(uint FirmwareTableProviderSignature, uint FirmwareTableID, IntPtr pFirmwareTableBuffer, uint BufferSize);

            private const uint RSMB = 0x52534D42; // 'RSMB' in ASCII

            private static string GetSmbiosString(byte[] data, int structEnd, int strEnd, byte index) {
                if (index == 0) return "";
                int curIdx = 1;
                int pos = structEnd;
                while (pos < strEnd && data[pos] != 0) {
                    int start = pos;
                    while (pos < strEnd && data[pos] != 0) pos++;
                    if (curIdx == index) {
                        return Encoding.ASCII.GetString(data, start, pos - start).Trim();
                    }
                    curIdx++;
                    pos++;
                }
                return "";
            }

            public static string GetRamSummary(ulong fallbackTotalKB) {
                double fallbackGB = Math.Round(fallbackTotalKB / 1048576.0, 1);
                uint size = GetSystemFirmwareTable(RSMB, 0, IntPtr.Zero, 0);
                if (size <= 8 || size > 65536) return string.Format(CultureInfo.InvariantCulture, "{0} GB", fallbackGB);

                IntPtr buf = Marshal.AllocHGlobal((int)size);
                try {
                    if (GetSystemFirmwareTable(RSMB, 0, buf, size) != size) {
                        return string.Format(CultureInfo.InvariantCulture, "{0} GB", fallbackGB);
                    }
                    byte[] raw = new byte[size];
                    Marshal.Copy(buf, raw, 0, (int)size);

                    int totalSlots = 0;
                    int usedSlots  = 0;
                    ulong totalMB  = 0;
                    var stickSizesMB = new List<ulong>();
                    uint bestSpeed = 0;
                    byte memType   = 0;
                    string partNum = "";
                    string vendor  = "";

                    int pos = 8; // Skip 8-byte RawSMBIOSData header
                    while (pos + 4 <= raw.Length) {
                        byte type = raw[pos];
                        byte len  = raw[pos + 1];
                        if (len < 4 || pos + len > raw.Length) break;

                        int strEnd = pos + len;
                        while (strEnd + 1 < raw.Length && !(raw[strEnd] == 0 && raw[strEnd + 1] == 0)) {
                            strEnd++;
                        }
                        int nextPos = Math.Min(raw.Length, strEnd + 2);

                        // SMBIOS Type 17: Memory Device
                        if (type == 17 && len >= 0x15) {
                            ushort rawSize = BitConverter.ToUInt16(raw, pos + 0x0C);
                            if (rawSize != 0xFFFF) {
                                totalSlots++;
                                ulong moduleMB = 0;
                                if (rawSize == 0x7FFF && len >= 0x20) {
                                    uint extSize = BitConverter.ToUInt32(raw, pos + 0x1C);
                                    moduleMB = (ulong)(extSize & 0x7FFFFFFFU);
                                } else if (rawSize > 0) {
                                    moduleMB = ((rawSize & 0x8000) != 0) ? ((ulong)(rawSize & 0x7FFF) / 1024UL) : (ulong)rawSize;
                                }

                                if (moduleMB > 0) {
                                    usedSlots++;
                                    totalMB += moduleMB;
                                    stickSizesMB.Add(moduleMB);

                                    if (len > 0x12 && raw[pos + 0x12] > 0 && memType == 0) {
                                        memType = raw[pos + 0x12];
                                    }

                                    uint spd = BitConverter.ToUInt16(raw, pos + 0x15);
                                    if (len >= 0x22) {
                                        ushort cfgSpd = BitConverter.ToUInt16(raw, pos + 0x20);
                                        if (cfgSpd > 0 && cfgSpd != 0xFFFF) spd = cfgSpd;
                                        else if (cfgSpd == 0xFFFF && len >= 0x60) {
                                            uint extSpd = BitConverter.ToUInt32(raw, pos + 0x5C);
                                            if (extSpd > 0) spd = extSpd;
                                        }
                                    }
                                    if (spd > bestSpeed && spd <= 16000) bestSpeed = spd;

                                    if (string.IsNullOrEmpty(vendor) && len > 0x17) {
                                        string v = GetSmbiosString(raw, pos + len, strEnd, raw[pos + 0x17]);
                                        if (!string.IsNullOrWhiteSpace(v) && !v.StartsWith("Unknown", StringComparison.OrdinalIgnoreCase) && !v.StartsWith("0000", StringComparison.Ordinal)) {
                                            vendor = v;
                                        }
                                    }
                                    if (string.IsNullOrEmpty(partNum) && len > 0x1A) {
                                        string p = GetSmbiosString(raw, pos + len, strEnd, raw[pos + 0x1A]);
                                        if (!string.IsNullOrWhiteSpace(p) && !p.StartsWith("Unknown", StringComparison.OrdinalIgnoreCase) && !p.StartsWith("None", StringComparison.OrdinalIgnoreCase)) {
                                            partNum = p;
                                        }
                                    }
                                }
                            }
                        }

                        if (type == 127) break;
                        pos = nextPos;
                    }

                    if (usedSlots == 0 || totalMB == 0) {
                        return string.Format(CultureInfo.InvariantCulture, "{0} GB", fallbackGB);
                    }

                    string ddrStr = "RAM";
                    switch (memType) {
                        case 0x18: ddrStr = "DDR3"; break;
                        case 0x1A: ddrStr = "DDR4"; break;
                        case 0x1E: ddrStr = "LPDDR4"; break;
                        case 0x22: ddrStr = "DDR5"; break;
                        case 0x23: ddrStr = "LPDDR5"; break;
                    }

                    ulong totalGB = totalMB / 1024UL;
                    string speedPart = (bestSpeed > 0) ? string.Format(" @ {0} MT/s", bestSpeed) : "";

                    ulong firstStickGB = stickSizesMB[0] / 1024UL;
                    bool uniformSticks = (firstStickGB > 0);
                    for (int i = 1; i < stickSizesMB.Count; i++) {
                        if ((stickSizesMB[i] / 1024UL) != firstStickGB) { uniformSticks = false; break; }
                    }

                    string layoutPart = uniformSticks
                        ? string.Format("{0}x {1} GB", usedSlots, firstStickGB)
                        : string.Format("{0} Modules", usedSlots);

                    string slotsPart = (totalSlots >= usedSlots && totalSlots <= 16)
                        ? string.Format(" | {0}/{1} Slots", usedSlots, totalSlots)
                        : "";

                    string modelPart = "";
                    if (!string.IsNullOrEmpty(partNum)) {
                        modelPart = " | " + partNum;
                    } else if (!string.IsNullOrEmpty(vendor)) {
                        modelPart = " | " + vendor;
                    }

                    return string.Format(CultureInfo.InvariantCulture, "{0} GB {1}{2} ({3}{4}{5})",
                        totalGB, ddrStr, speedPart, layoutPart, slotsPart, modelPart);
                } catch {
                    return string.Format(CultureInfo.InvariantCulture, "{0} GB", fallbackGB);
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
            }
        }

        public static class CpuTopology {
            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool GetLogicalProcessorInformationEx(
                int RelationshipType,
                IntPtr Buffer,
                ref uint ReturnedLength);

            private const int RelationProcessorCore = 0;
            private const int RelationCache = 2;

            public static List<CoreRecord> GetProcessorCores() {
                var list = new List<CoreRecord>();
                uint len = 0;
                GetLogicalProcessorInformationEx(RelationProcessorCore, IntPtr.Zero, ref len);
                if (len == 0) return list;

                IntPtr buf = Marshal.AllocHGlobal((int)len);
                try {
                    if (GetLogicalProcessorInformationEx(RelationProcessorCore, buf, ref len)) {
                        int offset = 0;
                        while (offset < (int)len) {
                            IntPtr cur = IntPtr.Add(buf, offset);
                            int rel = Marshal.ReadInt32(cur, 0);
                            int size = Marshal.ReadInt32(cur, 4);
                            if (rel == RelationProcessorCore && size >= 40) {
                                byte flags = Marshal.ReadByte(cur, 8);
                                byte eff   = Marshal.ReadByte(cur, 9);
                                long mask  = Marshal.ReadIntPtr(cur, 32).ToInt64();
                                list.Add(new CoreRecord { Flags = flags, EfficiencyClass = eff, Mask = mask });
                            }
                            if (size <= 0) break;
                            offset += size;
                        }
                    }
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
                return list;
            }

            public static List<L3CacheRecord> GetL3Caches() {
                var list = new List<L3CacheRecord>();
                uint len = 0;
                GetLogicalProcessorInformationEx(RelationCache, IntPtr.Zero, ref len);
                if (len == 0) return list;

                IntPtr buf = Marshal.AllocHGlobal((int)len);
                try {
                    if (GetLogicalProcessorInformationEx(RelationCache, buf, ref len)) {
                        int offset = 0;
                        while (offset < (int)len) {
                            IntPtr cur = IntPtr.Add(buf, offset);
                            int rel = Marshal.ReadInt32(cur, 0);
                            int size = Marshal.ReadInt32(cur, 4);
                            if (rel == RelationCache && size >= 48) {
                                byte level = Marshal.ReadByte(cur, 8);
                                if (level == 3) {
                                    uint cacheSize = (uint)Marshal.ReadInt32(cur, 12);
                                    long mask      = Marshal.ReadIntPtr(cur, 40).ToInt64();
                                    list.Add(new L3CacheRecord { SizeBytes = cacheSize, Mask = mask });
                                }
                            }
                            if (size <= 0) break;
                            offset += size;
                        }
                    }
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
                return list;
            }

            public static long GetTailThreadsMask(long domainMask, int threadCount) {
                var bitIndices = new List<int>();
                for (int b = 0; b < 64; b++) {
                    if ((domainMask & (1L << b)) != 0) bitIndices.Add(b);
                }
                if (bitIndices.Count <= threadCount) return domainMask;
                long result = 0;
                for (int i = bitIndices.Count - threadCount; i < bitIndices.Count; i++) {
                    result |= (1L << bitIndices[i]);
                }
                return result;
            }
        }

        // Native Kernel Timer Resolution & Per-CPU Interrupt/DPC Telemetry
        public static class NtDll {
            [DllImport("ntdll.dll")]
            private static extern int NtQueryTimerResolution(out uint MaximumTime, out uint MinimumTime, out uint CurrentTime);

            [DllImport("ntdll.dll", SetLastError = true)]
            private static extern int NtSetTimerResolution(uint DesiredResolution, bool SetResolution, out uint CurrentResolution);

            [DllImport("ntdll.dll")]
            private static extern int NtQuerySystemInformation(int SystemInformationClass, IntPtr SystemInformation, uint SystemInformationLength, out uint ReturnLength);

            private const int SystemInterruptInformation = 23; // 0x17 (24 bytes per logical processor)

            public static uint[] GetTimerData() {
                uint max, min, cur;
                NtQueryTimerResolution(out max, out min, out cur);
                return new uint[] { max, min, cur };
            }

            public static uint SetTimerResolution(uint desired100Ns, bool enable) {
                uint cur = 0;
                NtSetTimerResolution(desired100Ns, enable, out cur);
                return cur;
            }

            public static uint[] GetProcessorDpcCounts() {
                int lpCount = Environment.ProcessorCount;
                int structSize = 24;
                uint bufLen = (uint)(lpCount * structSize);
                IntPtr buf = Marshal.AllocHGlobal((int)bufLen);
                try {
                    uint retLen = 0;
                    int status = NtQuerySystemInformation(SystemInterruptInformation, buf, bufLen, out retLen);
                    if (status != 0) return new uint[0];

                    int validCount = Math.Min(lpCount, (int)(retLen / structSize));
                    uint[] dpcCounts = new uint[validCount];
                    for (int i = 0; i < validCount; i++) {
                        // Offset 4 inside SYSTEM_INTERRUPT_INFORMATION is DpcCount (uint)
                        dpcCounts[i] = (uint)Marshal.ReadInt32(buf, (i * structSize) + 4);
                    }
                    return dpcCounts;
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
            }
        }

        // Lock-Free Real-Time Kernel ETW ISR/DPC Per-Driver Profiler (With Session Average & Peak Tracking)
        public class DriverLoadRecord {
            public string DriverName;
            public string ServiceKey;
            public double UsPerSec;
            public double AvgUsPerSec;
            public double MaxPeakUs;
            public long CallsPerSec;
            public long TotalCalls;
            public int ElapsedSec;
        }

        public static class DpcDriverProfiler {
            [DllImport("ntdll.dll")]
            private static extern int NtQuerySystemInformation(int SystemInformationClass, IntPtr SystemInformation, uint SystemInformationLength, out uint ReturnLength);

            [DllImport("kernel32.dll")]
            private static extern bool QueryPerformanceFrequency(out long lpFrequency);

            [DllImport("kernel32.dll")]
            private static extern bool QueryPerformanceCounter(out long lpPerformanceCount);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
            private static extern uint StartTraceW(out ulong SessionHandle, string SessionName, IntPtr Properties);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
            private static extern uint ControlTraceW(ulong SessionHandle, string SessionName, IntPtr Properties, uint ControlCode);

            [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern ulong OpenTraceW(IntPtr Logfile);

            [DllImport("advapi32.dll")]
            private static extern uint ProcessTrace(ulong[] HandleArray, uint HandleCount, IntPtr StartTime, IntPtr EndTime);

            [DllImport("advapi32.dll")]
            private static extern uint CloseTrace(ulong TraceHandle);

            [UnmanagedFunctionPointer(CallingConvention.StdCall)]
            private delegate void EventRecordCallback(IntPtr pEventRecord);

            private struct KernelModuleRange : IComparable<KernelModuleRange> {
                public ulong BaseAddress;
                public ulong EndAddress;
                public string DriverName;
                public string ServiceKey;

                public int CompareTo(KernelModuleRange other) {
                    return this.BaseAddress.CompareTo(other.BaseAddress);
                }
            }

            private const int SystemModuleInformation = 11;
            private const uint EVENT_TRACE_CONTROL_STOP = 1;
            private const uint EVENT_TRACE_FLAG_INTERRUPT = 0x00000040;
            private const uint EVENT_TRACE_FLAG_DPC = 0x00000020;
            private const uint EVENT_TRACE_REAL_TIME_MODE = 0x00000100;
            private const uint EVENT_TRACE_SYSTEM_LOGGER_MODE = 0x02000000;
            private const uint WNODE_FLAG_TRACED_GUID = 0x00020000;
            private const uint PROCESS_TRACE_MODE_REAL_TIME = 0x00000100;
            private const uint PROCESS_TRACE_MODE_RAW_TIMESTAMP = 0x00001000;
            private const uint PROCESS_TRACE_MODE_EVENT_RECORD = 0x10000000;
            private const int PERFINFO_GUID_DATA1 = unchecked((int)0xce1dbfb4);

            private static readonly Guid SystemTraceControlGuid = new Guid("9e814aad-3204-11d2-9a82-006008a86939");
            private static readonly EventRecordCallback _callbackDelegate = new EventRecordCallback(OnEventRecord);

            private sealed class ProfilerSessionState {
                public readonly KernelModuleRange[] Modules;
                public readonly long[] WindowTicks;
                public readonly long[] WindowCounts;
                public readonly long[] TotalTicks;
                public readonly long[] TotalCounts;
                public readonly long[] SessionPeakTicks;
                public long SessionStartQpc;

                public ProfilerSessionState(KernelModuleRange[] modules, long startQpc) {
                    Modules          = modules;
                    WindowTicks      = new long[modules.Length];
                    WindowCounts     = new long[modules.Length];
                    TotalTicks       = new long[modules.Length];
                    TotalCounts      = new long[modules.Length];
                    SessionPeakTicks = new long[modules.Length];
                    SessionStartQpc  = startQpc;
                }
            }

            private static readonly object _lifecycleLock = new object();
            private static volatile bool _running = false;
            private static string _activeSessionName = "WinUltix_DpcProfiler";
            private static ulong _sessionHandle = 0;
            private static ulong _traceHandle = 0;
            private static System.Threading.Thread _workerThread = null;
            private static ProfilerSessionState _sessionState = new ProfilerSessionState(new KernelModuleRange[0], 0);
            private static long _qpcFreq = 10000000L;
            private static long _maxSaneTicks = 5000000L;

            public static bool IsRunning { get { return _running; } }

            private static void LoadKernelModules() {
                PrivilegeEnabler.EnablePrivilege("SeSystemProfilePrivilege");

                uint retLen = 0;
                NtQuerySystemInformation(SystemModuleInformation, IntPtr.Zero, 0, out retLen);
                if (retLen == 0) retLen = 262144;
                uint bufLen = retLen + 65536;

                IntPtr buf = Marshal.AllocHGlobal((int)bufLen);
                try {
                    int status = NtQuerySystemInformation(SystemModuleInformation, buf, bufLen, out retLen);
                    if (status != 0) return;

                    int count = Marshal.ReadInt32(buf, 0);
                    int headOffset = IntPtr.Size;
                    int entrySize = (IntPtr.Size == 8) ? 296 : 284;
                    var list = new List<KernelModuleRange>(Math.Max(16, count));

                    for (int i = 0; i < count; i++) {
                        IntPtr item = IntPtr.Add(buf, headOffset + (i * entrySize));
                        ulong imgBase = unchecked((ulong)Marshal.ReadIntPtr(item, IntPtr.Size * 2).ToInt64());
                        uint imgSize  = unchecked((uint)Marshal.ReadInt32(item, IntPtr.Size * 3));
                        if (imgBase == 0 || imgSize == 0) continue;

                        ushort fnOffset = (ushort)Marshal.ReadInt16(item, (IntPtr.Size * 3) + 14);
                        if (fnOffset >= 256) fnOffset = 0;

                        IntPtr pathPtr = IntPtr.Add(item, (IntPtr.Size * 3) + 16 + fnOffset);
                        string drvFile = Marshal.PtrToStringAnsi(pathPtr);
                        if (string.IsNullOrWhiteSpace(drvFile)) drvFile = "Unknown.sys";

                        int slashIdx = drvFile.LastIndexOf('\\');
                        if (slashIdx >= 0 && slashIdx + 1 < drvFile.Length) {
                            drvFile = drvFile.Substring(slashIdx + 1);
                        }

                        string svcKey = drvFile;
                        if (svcKey.EndsWith(".sys", StringComparison.OrdinalIgnoreCase) ||
                            svcKey.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ||
                            svcKey.EndsWith(".dll", StringComparison.OrdinalIgnoreCase)) {
                            svcKey = svcKey.Substring(0, svcKey.Length - 4);
                        }

                        list.Add(new KernelModuleRange {
                            BaseAddress = imgBase,
                            EndAddress  = imgBase + (ulong)imgSize,
                            DriverName  = drvFile,
                            ServiceKey  = svcKey.ToLowerInvariant()
                        });
                    }

                    list.Sort();
                    long nowQpc;
                    QueryPerformanceCounter(out nowQpc);
                    System.Threading.Volatile.Write(ref _sessionState, new ProfilerSessionState(list.ToArray(), nowQpc));
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
            }

            public static void ResetStats() {
                ProfilerSessionState st = System.Threading.Volatile.Read(ref _sessionState);
                if (st == null) return;
                long now;
                QueryPerformanceCounter(out now);
                System.Threading.Interlocked.Exchange(ref st.SessionStartQpc, now);
                for (int i = 0; i < st.Modules.Length; i++) {
                    System.Threading.Interlocked.Exchange(ref st.WindowTicks[i], 0);
                    System.Threading.Interlocked.Exchange(ref st.WindowCounts[i], 0);
                    System.Threading.Interlocked.Exchange(ref st.TotalTicks[i], 0);
                    System.Threading.Interlocked.Exchange(ref st.TotalCounts[i], 0);
                    System.Threading.Interlocked.Exchange(ref st.SessionPeakTicks[i], 0);
                }
            }

            private static int FindModuleIndex(KernelModuleRange[] mods, ulong routineAddr) {
                int lo = 0;
                int hi = mods.Length - 1;
                while (lo <= hi) {
                    int mid = (lo + hi) >> 1;
                    ulong start = mods[mid].BaseAddress;
                    if (routineAddr < start) {
                        hi = mid - 1;
                    } else if (routineAddr >= mods[mid].EndAddress) {
                        lo = mid + 1;
                    } else {
                        return mid;
                    }
                }
                return -1;
            }

            private static void OnEventRecord(IntPtr pEventRecord) {
                if (!_running || pEventRecord == IntPtr.Zero) return;

                ProfilerSessionState st = System.Threading.Volatile.Read(ref _sessionState);
                if (st == null || st.Modules.Length == 0) return;

                byte opcode = Marshal.ReadByte(pEventRecord, 45);
                if (opcode != 68 && opcode != 67 && opcode != 69 && opcode != 66 && opcode != 50) return;

                if (Marshal.ReadInt32(pEventRecord, 24) != PERFINFO_GUID_DATA1) return;

                ushort userDataLen = (ushort)Marshal.ReadInt16(pEventRecord, (IntPtr.Size == 8) ? 86 : 82);
                if (userDataLen < 16) return;

                IntPtr userData = Marshal.ReadIntPtr(pEventRecord, (IntPtr.Size == 8) ? 96 : 88);
                if (userData == IntPtr.Zero) return;

                long exitTs = Marshal.ReadInt64(pEventRecord, 16);
                long initTs = Marshal.ReadInt64(userData, 0);
                ulong routine = unchecked((ulong)Marshal.ReadInt64(userData, 8));
                if (routine < 0xFFFF000000000000UL) return;

                int idx = FindModuleIndex(st.Modules, routine);
                if (idx < 0) return;

                long delta = exitTs - initTs;
                if (delta < 0 || delta > _maxSaneTicks) delta = 0;

                System.Threading.Interlocked.Add(ref st.WindowTicks[idx], delta);
                System.Threading.Interlocked.Increment(ref st.WindowCounts[idx]);
                System.Threading.Interlocked.Add(ref st.TotalTicks[idx], delta);
                System.Threading.Interlocked.Increment(ref st.TotalCounts[idx]);

                long curPeak = System.Threading.Interlocked.Read(ref st.SessionPeakTicks[idx]);
                if (delta > curPeak) {
                    System.Threading.Interlocked.Exchange(ref st.SessionPeakTicks[idx], delta);
                }
            }

            private static IntPtr AllocTraceProperties(string sessionName, Guid sessionGuid, uint logFileMode) {
                int totalSize = 120 + 512;
                IntPtr ptr = Marshal.AllocHGlobal(totalSize);
                for (int i = 0; i < totalSize; i++) Marshal.WriteByte(ptr, i, 0);

                Marshal.WriteInt32(ptr, 0, totalSize);
                byte[] guidBytes = sessionGuid.ToByteArray();
                Marshal.Copy(guidBytes, 0, IntPtr.Add(ptr, 24), 16);
                Marshal.WriteInt32(ptr, 40, 1);
                Marshal.WriteInt32(ptr, 44, unchecked((int)WNODE_FLAG_TRACED_GUID));
                Marshal.WriteInt32(ptr, 48, 64);
                Marshal.WriteInt32(ptr, 52, 4);
                Marshal.WriteInt32(ptr, 56, 16);
                Marshal.WriteInt32(ptr, 64, unchecked((int)logFileMode));
                Marshal.WriteInt32(ptr, 68, 1);
                Marshal.WriteInt32(ptr, 72, unchecked((int)(EVENT_TRACE_FLAG_DPC | EVENT_TRACE_FLAG_INTERRUPT)));
                Marshal.WriteInt32(ptr, 116, 120);

                byte[] nameBytes = Encoding.Unicode.GetBytes(sessionName + "\0");
                Marshal.Copy(nameBytes, 0, IntPtr.Add(ptr, 120), nameBytes.Length);
                return ptr;
            }

            public static bool Start() {
                lock (_lifecycleLock) {
                    if (_running) return true;
                    if (IntPtr.Size != 8) return false;

                    long freq;
                    if (QueryPerformanceFrequency(out freq) && freq > 0) {
                        _qpcFreq = freq;
                        _maxSaneTicks = freq / 2;
                    }

                    LoadKernelModules();
                    ProfilerSessionState st = System.Threading.Volatile.Read(ref _sessionState);
                    if (st == null || st.Modules.Length == 0) return false;

                    _activeSessionName = "WinUltix_DpcProfiler";
                    Guid privGuid = Guid.NewGuid();
                    uint privMode = EVENT_TRACE_REAL_TIME_MODE | EVENT_TRACE_SYSTEM_LOGGER_MODE;
                    IntPtr props = AllocTraceProperties(_activeSessionName, privGuid, privMode);
                    uint status = 0;

                    try {
                        ControlTraceW(0, _activeSessionName, props, EVENT_TRACE_CONTROL_STOP);
                        Marshal.FreeHGlobal(props);
                        props = AllocTraceProperties(_activeSessionName, privGuid, privMode);
                        status = StartTraceW(out _sessionHandle, _activeSessionName, props);

                        if (status != 0) {
                            Marshal.FreeHGlobal(props);
                            _activeSessionName = "NT Kernel Logger";
                            props = AllocTraceProperties(_activeSessionName, SystemTraceControlGuid, EVENT_TRACE_REAL_TIME_MODE);
                            ControlTraceW(0, _activeSessionName, props, EVENT_TRACE_CONTROL_STOP);
                            Marshal.FreeHGlobal(props);
                            props = AllocTraceProperties(_activeSessionName, SystemTraceControlGuid, EVENT_TRACE_REAL_TIME_MODE);
                            status = StartTraceW(out _sessionHandle, _activeSessionName, props);
                        }
                    } finally {
                        Marshal.FreeHGlobal(props);
                    }

                    if (status != 0) return false;

                    IntPtr logfile = IntPtr.Zero;
                    IntPtr loggerNamePtr = IntPtr.Zero;
                    try {
                        logfile = Marshal.AllocHGlobal(448);
                        loggerNamePtr = Marshal.StringToHGlobalUni(_activeSessionName);
                        for (int i = 0; i < 448; i++) Marshal.WriteByte(logfile, i, 0);
                        Marshal.WriteIntPtr(logfile, 8, loggerNamePtr);
                        uint traceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD | PROCESS_TRACE_MODE_RAW_TIMESTAMP;
                        Marshal.WriteInt32(logfile, 28, unchecked((int)traceMode));
                        IntPtr cbPtr = Marshal.GetFunctionPointerForDelegate(_callbackDelegate);
                        Marshal.WriteIntPtr(logfile, 424, cbPtr);

                        _traceHandle = OpenTraceW(logfile);
                    } finally {
                        if (loggerNamePtr != IntPtr.Zero) Marshal.FreeHGlobal(loggerNamePtr);
                        if (logfile != IntPtr.Zero) Marshal.FreeHGlobal(logfile);
                    }

                    if (_traceHandle == 0 || _traceHandle == unchecked((ulong)-1L)) {
                        Stop();
                        return false;
                    }

                    long nowStart;
                    QueryPerformanceCounter(out nowStart);
                    System.Threading.Interlocked.Exchange(ref st.SessionStartQpc, nowStart);

                    _running = true;
                    ulong hTraceCopy = _traceHandle;
                    _workerThread = new System.Threading.Thread(delegate() {
                        try {
                            ProcessTrace(new ulong[] { hTraceCopy }, 1, IntPtr.Zero, IntPtr.Zero);
                        } catch { }
                    });
                    _workerThread.IsBackground = true;
                    _workerThread.Name = "WinUltix_EtwDpcWorker";
                    _workerThread.Start();
                    return true;
                }
            }

            public static void Stop() {
                lock (_lifecycleLock) {
                    _running = false;
                    if (_sessionHandle != 0 || !string.IsNullOrEmpty(_activeSessionName)) {
                        IntPtr props = AllocTraceProperties(_activeSessionName, SystemTraceControlGuid, EVENT_TRACE_REAL_TIME_MODE);
                        try { ControlTraceW(_sessionHandle, _activeSessionName, props, EVENT_TRACE_CONTROL_STOP); } catch { }
                        finally { Marshal.FreeHGlobal(props); }
                        _sessionHandle = 0;
                    }
                    if (_traceHandle != 0 && _traceHandle != unchecked((ulong)-1L)) {
                        try { CloseTrace(_traceHandle); } catch { }
                        _traceHandle = 0;
                    }
                    if (_workerThread != null && _workerThread.IsAlive) {
                        try { _workerThread.Join(1500); } catch { }
                        _workerThread = null;
                    }
                }
            }

            public static List<DriverLoadRecord> SampleDriverLoads() {
                var results = new List<DriverLoadRecord>();
                ProfilerSessionState st = System.Threading.Volatile.Read(ref _sessionState);
                if (!_running || st == null || st.Modules.Length == 0) return results;

                long nowQpc;
                QueryPerformanceCounter(out nowQpc);
                long startQpc = System.Threading.Interlocked.Read(ref st.SessionStartQpc);
                double elapsedSec = Math.Max(1.0, (double)(nowQpc - startQpc) / (double)_qpcFreq);
                int elapsedInt = Math.Max(1, (int)Math.Round(elapsedSec));

                double tickToUs = 1000000.0 / (double)_qpcFreq;
                for (int i = 0; i < st.Modules.Length; i++) {
                    long winTicks  = System.Threading.Interlocked.Exchange(ref st.WindowTicks[i], 0);
                    long winCounts = System.Threading.Interlocked.Exchange(ref st.WindowCounts[i], 0);
                    long totTicks  = System.Threading.Interlocked.Read(ref st.TotalTicks[i]);
                    long totCounts = System.Threading.Interlocked.Read(ref st.TotalCounts[i]);
                    long peakTicks = System.Threading.Interlocked.Read(ref st.SessionPeakTicks[i]);

                    if (totCounts > 0 || winCounts > 0 || peakTicks > 0) {
                        results.Add(new DriverLoadRecord {
                            DriverName  = st.Modules[i].DriverName,
                            ServiceKey  = st.Modules[i].ServiceKey,
                            UsPerSec    = Math.Round(winTicks * tickToUs, 1),
                            AvgUsPerSec = Math.Round((totTicks * tickToUs) / elapsedSec, 1),
                            MaxPeakUs   = Math.Round(peakTicks * tickToUs, 1),
                            CallsPerSec = winCounts,
                            TotalCalls  = totCounts,
                            ElapsedSec  = elapsedInt
                        });
                    }
                }
                return results;
            }
        }

        // Native CfgMgr32 PnP Device Tree Walker & Node Status Inspector (<5ms)
        public static class PnpTree {
            private const uint DN_HAS_PROBLEM = 0x00000400;
            private const uint CM_PROB_DISABLED = 22;

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            private static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

            [DllImport("cfgmgr32.dll")]
            private static extern int CM_Get_Parent(out uint pdnDevInst, uint dnDevInst, uint ulFlags);

            [DllImport("cfgmgr32.dll")]
            private static extern int CM_Get_Child(out uint pdnDevInst, uint dnDevInst, uint ulFlags);

            [DllImport("cfgmgr32.dll")]
            private static extern int CM_Get_Sibling(out uint pdnDevInst, uint dnDevInst, uint ulFlags);

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            private static extern int CM_Get_Device_IDW(uint dnDevInst, StringBuilder Buffer, int BufferLen, uint ulFlags);

            [DllImport("cfgmgr32.dll")]
            private static extern int CM_Get_DevNode_Status(out uint pulStatus, out uint pulProblemNumber, uint dnDevInst, uint ulFlags);

            public static string GetDeviceId(uint devInst) {
                var sb = new StringBuilder(512);
                if (CM_Get_Device_IDW(devInst, sb, sb.Capacity, 0) == 0) return sb.ToString();
                return "";
            }

            // Returns -1 if node does not exist, 0 if active/healthy, or CM_PROB_* code (e.g., 22 = Disabled)
            public static int GetDeviceConfigStatus(string instanceId) {
                if (string.IsNullOrEmpty(instanceId)) return -1;
                uint devInst;
                if (CM_Locate_DevNodeW(out devInst, instanceId, 0) != 0) return -1;
                uint status, problem;
                if (CM_Get_DevNode_Status(out status, out problem, devInst, 0) != 0) return -1;
                if ((status & DN_HAS_PROBLEM) != 0) return (int)problem;
                return 0;
            }

            public static bool IsDeviceDisabled(string instanceId) {
                return GetDeviceConfigStatus(instanceId) == (int)CM_PROB_DISABLED;
            }

            public static List<string> GetParentChain(string instanceId) {
                var chain = new List<string>();
                uint cur;
                if (CM_Locate_DevNodeW(out cur, instanceId, 0) != 0) return chain;
                uint parent;
                int guard = 0;
                while (guard++ < 32 && CM_Get_Parent(out parent, cur, 0) == 0) {
                    string pid = GetDeviceId(parent);
                    if (string.IsNullOrEmpty(pid)) break;
                    chain.Add(pid);
                    cur = parent;
                }
                return chain;
            }

            private static void CollectDescendants(uint devInst, int depth, List<string> output) {
                if (depth > 16) return;
                uint child;
                if (CM_Get_Child(out child, devInst, 0) != 0) return;

                uint cur = child;
                int guard = 0;
                while (guard++ < 256) {
                    string id = GetDeviceId(cur);
                    if (!string.IsNullOrEmpty(id)) {
                        output.Add(depth.ToString() + "|" + id);
                        CollectDescendants(cur, depth + 1, output);
                    }
                    uint sibling;
                    if (CM_Get_Sibling(out sibling, cur, 0) != 0) break;
                    cur = sibling;
                }
            }

            public static List<string> GetDescendants(string instanceId) {
                var list = new List<string>();
                uint root;
                if (CM_Locate_DevNodeW(out root, instanceId, 0) != 0) return list;
                CollectDescendants(root, 1, list);
                return list;
            }

            [StructLayout(LayoutKind.Sequential)]
            private struct DEVPROPKEY {
                public Guid fmtid;
                public uint pid;
            }

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            private static extern int CM_Get_DevNode_PropertyW(
                uint dnDevInst,
                ref DEVPROPKEY PropertyKey,
                out uint PropertyType,
                IntPtr PropertyBuffer,
                ref uint PropertyBufferSize,
                uint ulFlags);

            private static readonly Guid GUID_PCI_DEVICE = new Guid("3ab22e31-8264-4b4e-9af5-a8d2d8e33e62");

            private static int ReadPciDevPropInt(uint devInst, uint pid) {
                DEVPROPKEY key = new DEVPROPKEY { fmtid = GUID_PCI_DEVICE, pid = pid };
                uint propType = 0;
                uint bufSize  = 8;
                IntPtr buf = Marshal.AllocHGlobal(8);
                try {
                    Marshal.WriteInt64(buf, 0, 0L);
                    if (CM_Get_DevNode_PropertyW(devInst, ref key, out propType, buf, ref bufSize, 0) == 0 && bufSize > 0) {
                        if (bufSize == 1) return Marshal.ReadByte(buf, 0);
                        if (bufSize == 2) return Marshal.ReadInt16(buf, 0);
                        return Marshal.ReadInt32(buf, 0);
                    }
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
                return 0;
            }

            public static string GetPcieLinkInfo(string instanceId) {
                if (string.IsNullOrEmpty(instanceId)) return "";
                uint devInst;
                if (CM_Locate_DevNodeW(out devInst, instanceId, 0) != 0) return "";

                // DEVPKEY_PciDevice: 9=CurrentLinkSpeed, 10=CurrentLinkWidth, 11=MaxLinkSpeed, 12=MaxLinkWidth
                int curSpeed = ReadPciDevPropInt(devInst, 9);
                int curWidth = ReadPciDevPropInt(devInst, 10);
                int maxSpeed = ReadPciDevPropInt(devInst, 11);
                int maxWidth = ReadPciDevPropInt(devInst, 12);

                int effSpeed = Math.Max(curSpeed, maxSpeed);
                int effWidth = (curWidth > 0) ? curWidth : maxWidth;
                if (effSpeed <= 0 && effWidth <= 0) return "";

                string genStr = "";
                switch (effSpeed) {
                    case 1: genStr = "1.0"; break;
                    case 2: genStr = "2.0"; break;
                    case 3: genStr = "3.0"; break;
                    case 4: genStr = "4.0"; break;
                    case 5: genStr = "5.0"; break;
                    case 6: genStr = "6.0"; break;
                }

                string prefix = string.IsNullOrEmpty(genStr) ? "PCIe" : ("PCIe " + genStr);
                if (curWidth > 0 && maxWidth > 0 && curWidth < maxWidth) {
                    return string.Format("{0} x{1} (Max: x{2})", prefix, curWidth, maxWidth);
                }
                if (effWidth > 0) {
                    return string.Format("{0} x{1}", prefix, effWidth);
                }
                return prefix;
            }
        }

        // Native USBHUB3 IOCTL & BusReportedDeviceDesc Prober
        public class HubProbeResult {
            public int TotalPorts;
            public int Usb2Ports;
            public int Usb3Ports;
            public int SsPlusPorts;
            public int ActivePorts;
            public Dictionary<int, string> PortSpeeds = new Dictionary<int, string>();
        }

        public static class UsbProberV2 {
            [StructLayout(LayoutKind.Sequential)]
            private struct DEVPROPKEY {
                public Guid fmtid;
                public uint pid;
            }

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            private static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            private static extern int CM_Get_DevNode_PropertyW(
                uint dnDevInst,
                ref DEVPROPKEY PropertyKey,
                out uint PropertyType,
                IntPtr PropertyBuffer,
                ref uint PropertyBufferSize,
                uint ulFlags);

            [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
            private static extern IntPtr CreateFileW(
                string lpFileName, uint dwDesiredAccess, uint dwShareMode,
                IntPtr lpSecurityAttributes, uint dwCreationDisposition,
                uint dwFlagsAndAttributes, IntPtr hTemplateFile);

            [DllImport("kernel32.dll", SetLastError = true)]
            private static extern bool DeviceIoControl(
                IntPtr hDevice, uint dwIoControlCode,
                IntPtr lpInBuffer, uint nInBufferSize,
                IntPtr lpOutBuffer, uint nOutBufferSize,
                out uint lpBytesReturned, IntPtr lpOverlapped);

            [DllImport("kernel32.dll")]
            private static extern bool CloseHandle(IntPtr hObject);

            private const uint GENERIC_WRITE = 0x40000000;
            private const uint FILE_SHARE_READ = 0x00000001;
            private const uint FILE_SHARE_WRITE = 0x00000002;
            private const uint OPEN_EXISTING = 3;

            private const uint IOCTL_USB_GET_NODE_INFORMATION = 0x00220408;
            private const uint IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX = 0x00220448;
            private const uint IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2 = 0x0022045C;

            // DEVPKEY_Device_BusReportedDeviceDesc ({540b947e-8b40-45bc-a8a2-6a0b894cbda2}, 4)
            private static DEVPROPKEY KEY_BUS_REPORTED_DESC = new DEVPROPKEY {
                fmtid = new Guid("540b947e-8b40-45bc-a8a2-6a0b894cbda2"),
                pid = 4
            };

            public static string GetBusReportedDesc(string instanceId) {
                uint devInst;
                if (CM_Locate_DevNodeW(out devInst, instanceId, 0) != 0) return "";

                uint propType = 0;
                uint bufSize = 512;
                IntPtr buf = Marshal.AllocHGlobal((int)bufSize);
                try {
                    int cr = CM_Get_DevNode_PropertyW(devInst, ref KEY_BUS_REPORTED_DESC, out propType, buf, ref bufSize, 0);
                    if (cr == 0 && propType == 18 && bufSize > 2) {
                        string val = Marshal.PtrToStringUni(buf);
                        return (val != null) ? val.Trim() : "";
                    }
                } finally {
                    Marshal.FreeHGlobal(buf);
                }
                return "";
            }

            public static HubProbeResult ProbeHub(string hubInstanceId) {
                if (string.IsNullOrEmpty(hubInstanceId)) return new HubProbeResult();
                if (PnpTree.GetDeviceConfigStatus(hubInstanceId) != 0) return new HubProbeResult();

                HubProbeResult result = new HubProbeResult();
                System.Threading.Thread worker = new System.Threading.Thread(delegate() {
                    result = ProbeHubCore(hubInstanceId);
                });
                worker.IsBackground = true;
                worker.Name = "WinUltix_UsbHubProbe";
                worker.Start();

                if (!worker.Join(350)) {
                    return new HubProbeResult();
                }
                return result;
            }

            private static HubProbeResult ProbeHubCore(string hubInstanceId) {
                var res = new HubProbeResult();
                string symPath = @"\\?\" + hubInstanceId.Replace('\\', '#') + "#{f18a0e88-c30c-11d0-8815-00a0c906bed8}";
                IntPtr hHub = CreateFileW(symPath, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
                if (hHub == IntPtr.Zero || hHub == new IntPtr(-1)) {
                    hHub = CreateFileW(symPath, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero, OPEN_EXISTING, 0, IntPtr.Zero);
                }
                if (hHub == IntPtr.Zero || hHub == new IntPtr(-1)) return res;

                IntPtr bufNode = IntPtr.Zero;
                IntPtr bufV2   = IntPtr.Zero;
                IntPtr bufEx   = IntPtr.Zero;

                try {
                    bufNode = Marshal.AllocHGlobal(128);
                    bufV2   = Marshal.AllocHGlobal(32);
                    bufEx   = Marshal.AllocHGlobal(64);

                    for (int i = 0; i < 128; i++) Marshal.WriteByte(bufNode, i, 0);
                    uint ret = 0;
                    if (!DeviceIoControl(hHub, IOCTL_USB_GET_NODE_INFORMATION, bufNode, 76, bufNode, 76, out ret, IntPtr.Zero)) {
                        return res;
                    }

                    int numPorts = Marshal.ReadByte(bufNode, 6);
                    if (numPorts <= 0 || numPorts > 127) return res;
                    res.TotalPorts = numPorts;

                    for (int p = 1; p <= numPorts; p++) {
                        for (int i = 0; i < 16; i++) Marshal.WriteByte(bufV2, i, 0);
                        Marshal.WriteInt32(bufV2, 0, p);
                        Marshal.WriteInt32(bufV2, 4, 16);
                        Marshal.WriteInt32(bufV2, 8, 7);

                        uint protocols = 0;
                        uint v2Flags   = 0;
                        if (DeviceIoControl(hHub, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX_V2, bufV2, 16, bufV2, 16, out ret, IntPtr.Zero)) {
                            protocols = (uint)Marshal.ReadInt32(bufV2, 8);
                            v2Flags   = (uint)Marshal.ReadInt32(bufV2, 12);
                            if ((protocols & 0x04) != 0) {
                                res.Usb3Ports++;
                                if ((v2Flags & 0x08) != 0 || (v2Flags & 0x04) != 0) res.SsPlusPorts++;
                            } else if ((protocols & 0x02) != 0) {
                                res.Usb2Ports++;
                            }
                        }

                        for (int i = 0; i < 64; i++) Marshal.WriteByte(bufEx, i, 0);
                        Marshal.WriteInt32(bufEx, 0, p);
                        if (DeviceIoControl(hHub, IOCTL_USB_GET_NODE_CONNECTION_INFORMATION_EX, bufEx, 35, bufEx, 35, out ret, IntPtr.Zero)) {
                            ushort bcdUsb   = (ushort)Marshal.ReadInt16(bufEx, 6);
                            byte speed      = Marshal.ReadByte(bufEx, 23);
                            uint connStatus = (uint)Marshal.ReadInt32(bufEx, 31);
                            if (connStatus == 1) {
                                res.ActivePorts++;

                                bool isDedicatedSsPort = ((protocols & 0x04) != 0 && (protocols & 0x02) == 0);
                                bool isOperatingSsPlus = ((v2Flags & 0x04) != 0) || (speed >= 4);
                                bool isOperatingSs     = ((v2Flags & 0x01) != 0) || (speed >= 3) || (isDedicatedSsPort && speed != 2);
                                bool isSsCapableDevice = ((v2Flags & 0x02) != 0) || ((v2Flags & 0x08) != 0);

                                string speedStr = "USB";
                                if (isOperatingSsPlus) {
                                    // EX_V2 bit 2 confirms >=10 Gbps (SS+); bcdUSB 0x0320 covers both Gen 2x1 (10G) and Gen 2x2 (20G)
                                    speedStr = (bcdUsb >= 0x0320) ? "10+ Gbps SS+" : "10 Gbps SS+";
                                } else if (isOperatingSs) {
                                    speedStr = "5 Gbps SS";
                                } else if (speed == 2) {
                                    speedStr = isSsCapableDevice ? "480 Mbps HS [Throttled USB 3.x!]" : "480 Mbps HS";
                                } else if (speed == 1) {
                                    speedStr = "12 Mbps FS";
                                } else if (speed == 0) {
                                    speedStr = "1.5 Mbps LS";
                                }
                                res.PortSpeeds[p] = speedStr;
                            }
                        }
                    }
                } catch { } finally {
                    if (bufNode != IntPtr.Zero) Marshal.FreeHGlobal(bufNode);
                    if (bufV2 != IntPtr.Zero) Marshal.FreeHGlobal(bufV2);
                    if (bufEx != IntPtr.Zero) Marshal.FreeHGlobal(bufEx);
                    CloseHandle(hHub);
                }
                return res;
            }
        }

        // Owner-Drawn Dark TabControl (Eliminates Win32 white 3D borders & gray headers)
        public class DarkTabControl : TabControl {
            [StructLayout(LayoutKind.Sequential)]
            private struct RECT {
                public int Left, Top, Right, Bottom;
            }

            private const int TCM_ADJUSTRECT = 0x1328;
            private int _hoverIndex = -1;

            public DarkTabControl() {
                this.SetStyle(
                    ControlStyles.UserPaint |
                    ControlStyles.ResizeRedraw |
                    ControlStyles.AllPaintingInWmPaint |
                    ControlStyles.OptimizedDoubleBuffer,
                    true);
                this.DoubleBuffered = true;
                this.SizeMode = TabSizeMode.Fixed;
                this.ItemSize = new Size(57, 22);
            }

            protected override void WndProc(ref Message m) {
                if (m.Msg == TCM_ADJUSTRECT && !this.DesignMode) {
                    RECT rc = (RECT)Marshal.PtrToStructure(m.LParam, typeof(RECT));
                    rc.Left   -= 3;
                    rc.Right  += 3;
                    rc.Top    -= 1;
                    rc.Bottom += 3;
                    Marshal.StructureToPtr(rc, m.LParam, true);
                }
                base.WndProc(ref m);
            }

            protected override void OnMouseMove(MouseEventArgs e) {
                base.OnMouseMove(e);
                int newHover = -1;
                for (int i = 0; i < this.TabCount; i++) {
                    if (this.GetTabRect(i).Contains(e.Location)) {
                        newHover = i;
                        break;
                    }
                }
                if (newHover != _hoverIndex) {
                    _hoverIndex = newHover;
                    this.Invalidate();
                }
            }

            protected override void OnMouseLeave(EventArgs e) {
                base.OnMouseLeave(e);
                if (_hoverIndex != -1) {
                    _hoverIndex = -1;
                    this.Invalidate();
                }
            }

            protected override void OnPaint(PaintEventArgs e) {
                Graphics g = e.Graphics;
                g.Clear(Color.FromArgb(30, 30, 30));

                if (this.TabCount <= 0) return;

                Rectangle bodyRect   = this.DisplayRectangle;
                Rectangle borderRect = new Rectangle(bodyRect.X - 1, bodyRect.Y - 1, bodyRect.Width + 1, bodyRect.Height + 1);
                using (Pen borderPen = new Pen(Color.FromArgb(65, 65, 65), 1)) {
                    g.DrawRectangle(borderPen, borderRect);
                }

                for (int i = 0; i < this.TabCount; i++) {
                    Rectangle tabRect = this.GetTabRect(i);
                    bool isSelected = (i == this.SelectedIndex);
                    bool isHovered  = (i == _hoverIndex);

                    Color backColor = isSelected
                        ? Color.FromArgb(40, 40, 42)
                        : (isHovered ? Color.FromArgb(34, 34, 36) : Color.FromArgb(22, 22, 22));

                    using (SolidBrush bgBrush = new SolidBrush(backColor)) {
                        g.FillRectangle(bgBrush, tabRect);
                    }

                    using (Pen tabPen = new Pen(Color.FromArgb(60, 60, 60), 1)) {
                        g.DrawRectangle(tabPen, tabRect.X, tabRect.Y, tabRect.Width - 1, tabRect.Height - 1);
                    }

                    if (isSelected) {
                        using (SolidBrush accentBrush = new SolidBrush(Color.FromArgb(80, 180, 255))) {
                            g.FillRectangle(accentBrush, tabRect.X + 1, tabRect.Y + 1, tabRect.Width - 2, 3);
                        }
                    }

                    Color textColor = isSelected
                        ? Color.White
                        : (isHovered ? Color.LightSkyBlue : Color.Silver);

                    Rectangle textRect = new Rectangle(tabRect.X, tabRect.Y + 1, tabRect.Width, tabRect.Height - 1);
                    TextRenderer.DrawText(
                        g,
                        this.TabPages[i].Text,
                        this.Font,
                        textRect,
                        textColor,
                        TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding);
                }
            }
        }

        // Custom GDI+ Flat Dark ProgressBar with Cached Font & Centered Percentage Readout
        public class DarkProgressBar : ProgressBar {
            private static readonly Font StatusFont = new Font("Consolas", 9.0f, FontStyle.Bold);

            public DarkProgressBar() {
                this.SetStyle(
                    ControlStyles.UserPaint |
                    ControlStyles.ResizeRedraw |
                    ControlStyles.AllPaintingInWmPaint |
                    ControlStyles.OptimizedDoubleBuffer,
                    true);
                this.DoubleBuffered = true;
            }

            protected override void OnPaint(PaintEventArgs e) {
                Graphics g = e.Graphics;
                Rectangle rect = this.ClientRectangle;

                using (SolidBrush bgBrush = new SolidBrush(Color.FromArgb(20, 20, 20))) {
                    g.FillRectangle(bgBrush, rect);
                }

                double range = Math.Max(1, this.Maximum - this.Minimum);
                double pct   = Math.Max(0.0, Math.Min(1.0, (double)(this.Value - this.Minimum) / range));

                if (this.Value > 0 && rect.Width > 2 && rect.Height > 2) {
                    int fillWidth = (int)Math.Round((rect.Width - 2) * pct);
                    if (fillWidth > 0) {
                        Rectangle fillRect = new Rectangle(1, 1, fillWidth, rect.Height - 2);
                        using (SolidBrush fillBrush = new SolidBrush(Color.FromArgb(45, 105, 165))) {
                            g.FillRectangle(fillBrush, fillRect);
                        }
                        if (rect.Height > 4) {
                            using (SolidBrush topGlow = new SolidBrush(Color.FromArgb(75, 145, 210))) {
                                g.FillRectangle(topGlow, 1, 1, fillWidth, 2);
                            }
                        }
                    }
                }

                using (Pen borderPen = new Pen(Color.FromArgb(65, 65, 65), 1)) {
                    g.DrawRectangle(borderPen, 0, 0, rect.Width - 1, rect.Height - 1);
                }

                string statusText = (this.Value > 0)
                    ? string.Format("{0}%", (int)Math.Round(pct * 100.0))
                    : "READY";
                Color textColor = (this.Value > 0) ? Color.White : Color.FromArgb(115, 115, 115);

                TextRenderer.DrawText(
                    g,
                    statusText,
                    StatusFont,
                    rect,
                    textColor,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            }
        }

        // Thread-Safe Dedicated STA WinForms Live Expert Command & Output Console (Zero AllocConsole / Safe X Hide)
        public static class ExpertConsole {
            [DllImport("user32.dll", CharSet = CharSet.Auto)]
            private static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

            private const int WM_SETREDRAW = 0x000B;
            private const int MaxLines = 3000;

            [DllImport("user32.dll")]
            private static extern bool SetForegroundWindow(IntPtr hWnd);

            [DllImport("user32.dll", SetLastError = true)]
            private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

            private static readonly IntPtr HWND_TOPMOST   = new IntPtr(-1);
            private static readonly IntPtr HWND_NOTOPMOST = new IntPtr(-2);
            private const uint SWP_NOMOVE     = 0x0002;
            private const uint SWP_NOSIZE     = 0x0001;
            private const uint SWP_SHOWWINDOW = 0x0040;

            private struct LogEntry {
                public string Text;
                public Color ForeColor;
            }

            private static readonly object _lifecycleLock = new object();
            private static readonly ConcurrentQueue<LogEntry> _queue = new ConcurrentQueue<LogEntry>();

            private static volatile bool _visible = false;
            private static volatile bool _shuttingDown = false;
            private static volatile bool _autoScroll = true;

            private static Thread _uiThread = null;
            private static Form _form = null;
            private static RichTextBox _rtb = null;
            private static System.Windows.Forms.Timer _flushTimer = null;
            private static Icon _ownedIcon = null;
            private static Button _hostButton = null;

            public static bool IsVisible {
                get { return _visible; }
            }

            public static void BindHostButton(Button btn) {
                lock (_lifecycleLock) {
                    _hostButton = btn;
                }
            }

            private static void SyncHostButton(bool isOpen) {
                Button btn;
                lock (_lifecycleLock) {
                    btn = _hostButton;
                }
                if (btn == null || btn.IsDisposed || !btn.IsHandleCreated) return;

                Action applyState = delegate() {
                    if (btn.IsDisposed) return;
                    if (isOpen) {
                        btn.Text = "[ Expert: ON ]";
                        btn.BackColor = Color.FromArgb(255, 165, 85, 15);
                        btn.ForeColor = Color.White;
                    } else {
                        btn.Text = "[ Expert: OFF ]";
                        btn.BackColor = Color.FromArgb(255, 45, 45, 48);
                        btn.ForeColor = Color.LightGray;
                    }
                    btn.Update();
                };

                try {
                    if (btn.InvokeRequired) {
                        btn.BeginInvoke(applyState);
                    } else {
                        applyState();
                    }
                } catch { }
            }

            public static void SetIcon(Icon icon) {
                lock (_lifecycleLock) {
                    if (_ownedIcon != null) {
                        try { _ownedIcon.Dispose(); } catch { }
                        _ownedIcon = null;
                    }
                    if (icon != null) {
                        try { _ownedIcon = (Icon)icon.Clone(); } catch { }
                    }
                    if (_form != null && !_form.IsDisposed && _form.IsHandleCreated && _ownedIcon != null) {
                        Icon icoCopy = _ownedIcon;
                        try {
                            _form.BeginInvoke((Action)delegate() {
                                if (_form != null && !_form.IsDisposed) {
                                    _form.Icon = icoCopy;
                                }
                            });
                        } catch { }
                    }
                }
            }

            private static Color MapAnsiColor(string ansiColor) {
                switch (ansiColor) {
                    case "93": return Color.FromArgb(255, 255, 214, 102); // Amber (Commands)
                    case "90": return Color.FromArgb(255, 138, 146, 156); // Muted Gray (EXIT: 0)
                    case "91": return Color.FromArgb(255, 255, 105, 105); // Bright Red (EXIT: 1)
                    case "92": return Color.FromArgb(255, 144, 238, 144); // Light Green
                    case "96": return Color.FromArgb(255, 120, 220, 255); // Cyan
                    default:   return Color.FromArgb(255, 224, 224, 224); // Light Gray
                }
            }

            private static void EnsureWindowCreated() {
                if (_form != null && !_form.IsDisposed && _uiThread != null && _uiThread.IsAlive) {
                    return;
                }

                _shuttingDown = false;
                ManualResetEvent ready = new ManualResetEvent(false);

                _uiThread = new Thread(delegate() {
                    Font monoFont = null;
                    Font btnFont = null;
                    ContextMenuStrip ctx = null;
                    Form f = null;

                    try {
                        Application.EnableVisualStyles();
                        monoFont = new Font("Consolas", 9.5f, FontStyle.Regular);
                        btnFont  = new Font("Segoe UI Semibold", 8.75f, FontStyle.Regular);

                        f = new Form();
                        f.Text = "WinUltix - Live Expert Command & Output Stream";
                        f.Size = new Size(1060, 560);
                        f.MinimumSize = new Size(700, 340);
                        f.StartPosition = FormStartPosition.CenterScreen;
                        f.BackColor = Color.FromArgb(255, 18, 18, 18);
                        f.ForeColor = Color.FromArgb(255, 224, 224, 224);
                        f.ShowInTaskbar = true;
                        if (_ownedIcon != null) {
                            f.Icon = _ownedIcon;
                        }
                        f.HandleCreated += delegate(object s, EventArgs e) {
                            NativeMethods.EnableDarkTitleBar(f.Handle);
                        };

                        Panel topBar = new Panel();
                        topBar.Dock = DockStyle.Top;
                        topBar.Height = 34;
                        topBar.BackColor = Color.FromArgb(255, 28, 30, 34);
                        topBar.Padding = new Padding(8, 4, 8, 4);

                        Func<string, int, int, Color, Button> makeBtn = delegate(string text, int x, int w, Color bg) {
                            Button b = new Button();
                            b.Text = text;
                            b.Location = new Point(x, 4);
                            b.Size = new Size(w, 25);
                            b.BackColor = bg;
                            b.ForeColor = Color.White;
                            b.FlatStyle = FlatStyle.Flat;
                            b.FlatAppearance.BorderColor = Color.FromArgb(255, 65, 68, 74);
                            b.Font = btnFont;
                            b.UseMnemonic = false;
                            b.TabStop = false;
                            return b;
                        };

                        Button btnClear  = makeBtn("Clear", 8, 68, Color.FromArgb(255, 50, 53, 58));
                        Button btnCopy   = makeBtn("Copy All", 82, 82, Color.FromArgb(255, 50, 53, 58));
                        Button btnScroll = makeBtn("Auto-Scroll: ON", 170, 128, Color.FromArgb(255, 45, 85, 125));
                        Button btnTop    = makeBtn("On Top: OFF", 304, 108, Color.FromArgb(255, 50, 53, 58));

                        Label lblHint = new Label();
                        lblHint.Text = "Close [X] hides window without stopping WinUltix  |  Ctrl+C copies selection";
                        lblHint.ForeColor = Color.FromArgb(255, 145, 152, 162);
                        lblHint.Font = btnFont;
                        lblHint.AutoSize = false;
                        lblHint.TextAlign = ContentAlignment.MiddleRight;
                        lblHint.Location = new Point(420, 4);
                        lblHint.Size = new Size(616, 25);
                        lblHint.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;

                        topBar.Controls.AddRange(new Control[] { btnClear, btnCopy, btnScroll, btnTop, lblHint });

                        RichTextBox rtb = new RichTextBox();
                        rtb.Dock = DockStyle.Fill;
                        rtb.BackColor = Color.FromArgb(255, 18, 18, 18);
                        rtb.ForeColor = Color.FromArgb(255, 224, 224, 224);
                        rtb.BorderStyle = BorderStyle.None;
                        rtb.ReadOnly = true;
                        rtb.DetectUrls = false;
                        rtb.WordWrap = false;
                        rtb.ScrollBars = RichTextBoxScrollBars.Both;
                        rtb.Font = monoFont;
                        rtb.HideSelection = false;

                        rtb.HandleCreated += delegate(object s, EventArgs e) {
                            NativeMethods.EnableDarkScrollbars(rtb.Handle);
                        };

                        ctx = new ContextMenuStrip();
                        ToolStripItem miCopy = ctx.Items.Add("Copy Selected   [Ctrl+C]");
                        ToolStripItem miSelAll = ctx.Items.Add("Select All   [Ctrl+A]");
                        ctx.Items.Add("-");
                        ToolStripItem miClear = ctx.Items.Add("Clear Console");
                        miCopy.Click += delegate { if (rtb.SelectionLength > 0) { try { rtb.Copy(); } catch { } } };
                        miSelAll.Click += delegate { rtb.SelectAll(); };
                        miClear.Click += delegate { rtb.Clear(); };
                        ctx.Opening += delegate {
                            miCopy.Enabled = (rtb.SelectionLength > 0);
                            miSelAll.Enabled = (rtb.TextLength > 0);
                        };
                        rtb.ContextMenuStrip = ctx;

                        btnClear.Click += delegate { rtb.Clear(); };
                        btnCopy.Click += delegate {
                            if (rtb.TextLength > 0) {
                                try { Clipboard.SetText(rtb.Text); } catch { }
                            }
                        };
                        btnScroll.Click += delegate {
                            _autoScroll = !_autoScroll;
                            btnScroll.Text = _autoScroll ? "Auto-Scroll: ON" : "Auto-Scroll: OFF";
                            btnScroll.BackColor = _autoScroll ? Color.FromArgb(255, 45, 85, 125) : Color.FromArgb(255, 50, 53, 58);
                            if (_autoScroll) {
                                rtb.SelectionStart = rtb.TextLength;
                                rtb.ScrollToCaret();
                            }
                        };
                        btnTop.Click += delegate {
                            f.TopMost = !f.TopMost;
                            btnTop.Text = f.TopMost ? "On Top: ON" : "On Top: OFF";
                            btnTop.BackColor = f.TopMost ? Color.FromArgb(255, 165, 85, 15) : Color.FromArgb(255, 50, 53, 58);
                        };

                        f.Controls.Add(rtb);
                        f.Controls.Add(topBar);

                        System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
                        timer.Interval = 50;
                        timer.Tick += delegate {
                            if (rtb.IsDisposed || _queue.IsEmpty) return;
                            var batch = new List<LogEntry>(64);
                            LogEntry item;
                            while (batch.Count < 250 && _queue.TryDequeue(out item)) {
                                batch.Add(item);
                            }
                            if (batch.Count == 0) return;

                            SendMessage(rtb.Handle, WM_SETREDRAW, IntPtr.Zero, IntPtr.Zero);
                            try {
                                int savedSelStart = rtb.SelectionStart;
                                int savedSelLen   = rtb.SelectionLength;
                                bool preserveSel  = (!_autoScroll || savedSelLen > 0);

                                foreach (LogEntry entry in batch) {
                                    rtb.SelectionStart = rtb.TextLength;
                                    rtb.SelectionLength = 0;
                                    rtb.SelectionColor = entry.ForeColor;
                                    rtb.AppendText(entry.Text + "\r\n");
                                }

                                int totalLines = rtb.GetLineFromCharIndex(rtb.TextLength);
                                if (totalLines > MaxLines) {
                                    int cutIdx = rtb.GetFirstCharIndexFromLine(totalLines - MaxLines);
                                    if (cutIdx > 0) {
                                        rtb.Select(0, cutIdx);
                                        rtb.ReadOnly = false;
                                        rtb.SelectedText = "";
                                        rtb.ReadOnly = true;
                                        if (preserveSel) {
                                            savedSelStart = Math.Max(0, savedSelStart - cutIdx);
                                        }
                                    }
                                }

                                if (preserveSel) {
                                    rtb.Select(Math.Min(savedSelStart, rtb.TextLength), savedSelLen);
                                } else {
                                    rtb.SelectionStart = rtb.TextLength;
                                    rtb.SelectionLength = 0;
                                    rtb.ScrollToCaret();
                                }
                            } finally {
                                SendMessage(rtb.Handle, WM_SETREDRAW, new IntPtr(1), IntPtr.Zero);
                                rtb.Invalidate();
                            }
                        };

                        f.FormClosing += delegate(object s, FormClosingEventArgs e) {
                            if (!_shuttingDown && e.CloseReason == CloseReason.UserClosing) {
                                e.Cancel = true;
                                _visible = false;
                                f.Hide();
                                SyncHostButton(false);
                            }
                        };

                        f.Shown += delegate {
                            timer.Start();
                        };

                        // Force handle creation before signaling ready
                        IntPtr h = f.Handle;
                        _form = f;
                        _rtb = rtb;
                        _flushTimer = timer;
                        ready.Set();

                        Application.Run(f);
                    } catch {
                        ready.Set();
                    } finally {
                        if (_flushTimer != null) {
                            try { _flushTimer.Stop(); _flushTimer.Dispose(); } catch { }
                            _flushTimer = null;
                        }
                        if (ctx != null) { try { ctx.Dispose(); } catch { } }
                        if (f != null && !f.IsDisposed) { try { f.Dispose(); } catch { } }
                        if (monoFont != null) { try { monoFont.Dispose(); } catch { } }
                        if (btnFont != null) { try { btnFont.Dispose(); } catch { } }
                        _form = null;
                        _rtb = null;
                    }
                });

                _uiThread.SetApartmentState(ApartmentState.STA);
                _uiThread.IsBackground = true;
                _uiThread.Name = "WinUltix_ExpertConsoleUI";
                _uiThread.Start();

                ready.WaitOne(3000);
                ready.Dispose();
            }

            public static bool Toggle() {
                SetVisible(!_visible);
                return _visible;
            }

            public static void SetVisible(bool show) {
                lock (_lifecycleLock) {
                    if (show) {
                        EnsureWindowCreated();
                        _visible = true;
                        if (_form != null && !_form.IsDisposed && _form.IsHandleCreated) {
                            try {
                                _form.BeginInvoke((Action)delegate() {
                                    if (_form != null && !_form.IsDisposed) {
                                        if (!_form.Visible) _form.Show();
                                        if (_form.WindowState == FormWindowState.Minimized) {
                                            _form.WindowState = FormWindowState.Normal;
                                        }
                                        if (!_form.TopMost) {
                                            SetWindowPos(_form.Handle, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
                                            SetWindowPos(_form.Handle, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
                                        }
                                        _form.BringToFront();
                                        _form.Activate();
                                        SetForegroundWindow(_form.Handle);
                                    }
                                });
                            } catch { }
                        }
                    } else {
                        _visible = false;
                        if (_form != null && !_form.IsDisposed && _form.IsHandleCreated) {
                            try {
                                _form.BeginInvoke((Action)delegate() {
                                    if (_form != null && !_form.IsDisposed) {
                                        _form.Hide();
                                    }
                                });
                            } catch { }
                        }
                    }
                }
                SyncHostButton(show);
            }

            public static void Shutdown() {
                lock (_lifecycleLock) {
                    _visible = false;
                    _shuttingDown = true;
                    _hostButton = null;

                    LogEntry discard;
                    while (_queue.TryDequeue(out discard)) { }

                    if (_form != null && !_form.IsDisposed && _form.IsHandleCreated) {
                        try {
                            _form.BeginInvoke((Action)delegate() {
                                if (_form != null && !_form.IsDisposed) {
                                    _form.Close();
                                }
                            });
                        } catch { }
                    }
                    if (_uiThread != null && _uiThread.IsAlive) {
                        try { _uiThread.Join(1500); } catch { }
                    }
                    _uiThread = null;
                    _form = null;
                    _rtb = null;
                    _shuttingDown = false;

                    if (_ownedIcon != null) {
                        try { _ownedIcon.Dispose(); } catch { }
                        _ownedIcon = null;
                    }
                }
            }

            public static void WriteLine(string text, string ansiColor) {
                if (!_visible || _shuttingDown || string.IsNullOrEmpty(text)) return;
                _queue.Enqueue(new LogEntry {
                    Text = text,
                    ForeColor = MapAnsiColor(ansiColor)
                });
            }
        }
    }
"@ -ErrorAction SilentlyContinue
}
function Read-HighResBitmapFromIco {
param([Parameter(Mandatory=$true)][string]$IcoFilePath)
try {
[byte[]]$bytes = [System.IO.File]::ReadAllBytes($IcoFilePath)
if ($bytes.Length -lt 22) { return $null }
$count = [BitConverter]::ToUInt16($bytes, 4)
$bestOffset = 0
$bestLength = 0
$bestDim    = -1
for ($i = 0; $i -lt $count; $i++) {
$entryPos = 6 + ($i * 16)
if (($entryPos + 16) -gt $bytes.Length) { break }
$w = [int]$bytes[$entryPos]
if ($w -eq 0) { $w = 256 }
$len = [BitConverter]::ToInt32($bytes, $entryPos + 8)
$off = [BitConverter]::ToInt32($bytes, $entryPos + 12)
if ($w -ge $bestDim -and ($off + $len) -le $bytes.Length) {
$bestDim    = $w
$bestOffset = $off
$bestLength = $len
}
}
if ($bestLength -gt 8) {
if ($bytes[$bestOffset] -eq 0x89 -and $bytes[$bestOffset + 1] -eq 0x50 -and $bytes[$bestOffset + 2] -eq 0x4E -and $bytes[$bestOffset + 3] -eq 0x47) {
$ms  = $null
$img = $null
try {
$ms  = New-Object System.IO.MemoryStream($bytes, $bestOffset, $bestLength)
$img = [System.Drawing.Image]::FromStream($ms)
return (New-Object System.Drawing.Bitmap($img))
} finally {
if ($null -ne $img) { $img.Dispose() }
if ($null -ne $ms)  { $ms.Dispose() }
}
}
}
$icoLarge = $null
try {
$icoLarge = New-Object System.Drawing.Icon($IcoFilePath, 256, 256)
return $icoLarge.ToBitmap()
} finally {
if ($null -ne $icoLarge) { $icoLarge.Dispose() }
}
} catch {
return $null
}
}
function Initialize-WinUltixIcon {
if ($null -ne $global:UltixAppIcon) { return }
try {
$hostExe = if (-not [string]::IsNullOrWhiteSpace($env:WINULTIX_HOST_EXE) -and (Test-Path -LiteralPath $env:WINULTIX_HOST_EXE)) {
$env:WINULTIX_HOST_EXE
} else {
[System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
}
if ($hostExe -and $hostExe -notmatch '(?i)(powershell|pwsh|ise)\.exe$' -and (Test-Path -LiteralPath $hostExe)) {
$global:UltixAppIcon     = [System.Drawing.Icon]::ExtractAssociatedIcon($hostExe)
$global:UltixHighResLogo = [WinUltix.NativeMethods]::ExtractHighResExeIcon($hostExe, 256)
if ($null -eq $global:UltixHighResLogo) {
$global:UltixHighResLogo = [WinUltix.NativeMethods]::ExtractHighResExeIcon($hostExe, 64)
}
if ($null -ne $global:UltixAppIcon) { return }
}
$resolvedIco = $null
if (-not [string]::IsNullOrWhiteSpace($ScriptDir)) {
$parentDir = Split-Path -Path $ScriptDir -Parent
foreach ($cand in @((Join-Path $ScriptDir "assets\WinUltix.ico"), (Join-Path $parentDir "assets\WinUltix.ico"))) {
if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath $cand)) {
if ((Get-Item -LiteralPath $cand -ErrorAction SilentlyContinue).Length -gt 1024) {
$resolvedIco = $cand
break
}
}
}
}
if ([string]::IsNullOrWhiteSpace($resolvedIco)) {
$cacheDir = Join-Path $env:LOCALAPPDATA "WinUltix"
$cacheIco = Join-Path $cacheDir "WinUltix.ico"
if (Test-Path -LiteralPath $cacheIco) {
if ((Get-Item -LiteralPath $cacheIco -Force -ErrorAction SilentlyContinue).Length -le 1024) {
Remove-Item -LiteralPath $cacheIco -Force -ErrorAction SilentlyContinue
}
}
if (-not (Test-Path -LiteralPath $cacheIco)) {
$wc = $null
try {
if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -Path $cacheDir -ItemType Directory -Force | Out-Null }
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
$wc = New-Object System.Net.WebClient
$urls = @(
"https://raw.githubusercontent.com/Firever-ultix/WinUltix/main/assets/WinUltix.ico",
"https://raw.githubusercontent.com/Firever-ultix/WinUltix/main/assets/winultix.ico"
)
foreach ($url in $urls) {
try {
[byte[]]$icoBytes = $wc.DownloadData($url)
if ($null -ne $icoBytes -and $icoBytes.Length -gt 1024 -and $icoBytes[0] -eq 0 -and $icoBytes[1] -eq 0 -and $icoBytes[2] -eq 1 -and $icoBytes[3] -eq 0) {
[System.IO.File]::WriteAllBytes($cacheIco, $icoBytes)
break
}
} catch { }
}
} catch {
} finally {
if ($null -ne $wc) { $wc.Dispose() }
}
}
if ((Test-Path -LiteralPath $cacheIco) -and (Get-Item -LiteralPath $cacheIco -Force -ErrorAction SilentlyContinue).Length -gt 1024) {
$resolvedIco = $cacheIco
}
}
if (-not [string]::IsNullOrWhiteSpace($resolvedIco)) {
$global:UltixAppIcon     = New-Object System.Drawing.Icon($resolvedIco, 32, 32)
$global:UltixHighResLogo = Read-HighResBitmapFromIco -IcoFilePath $resolvedIco
}
} catch { }
}
function Enable-WinUltixDarkTitleBar {
param([Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Form)
try {
[WinUltix.NativeMethods]::EnableDarkTitleBar($Form.Handle)
Initialize-WinUltixIcon
if ($null -ne $global:UltixAppIcon) {
$Form.Icon = $global:UltixAppIcon
}
} catch { }
}
function Enable-UltixDoubleBuffer {
param([Parameter(Mandatory=$true)][System.Windows.Forms.Control]$Control)
try {
$propInfo = $Control.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic)
if ($null -ne $propInfo) { $propInfo.SetValue($Control, $true, $null) }
} catch { }
}
function Get-UltixUserProfiles {
$results  = [System.Collections.Generic.List[PSCustomObject]]::new()
$seenSids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$profListRoot = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList"
if (Test-Path -LiteralPath $profListRoot) {
foreach ($subKey in (Get-ChildItem -LiteralPath $profListRoot -ErrorAction SilentlyContinue)) {
try {
$sid = $subKey.PSChildName
if ($sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$') { continue }
$rawPath = (Get-ItemProperty -LiteralPath $subKey.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }
$localPath = [System.Environment]::ExpandEnvironmentVariables($rawPath).TrimEnd('\')
if (-not [System.IO.Directory]::Exists($localPath)) { continue }
$userName = [System.IO.Path]::GetFileName($localPath)
if ($userName -match '^(?i)(Public|Default.*|All Users|systemprofile|LocalService|NetworkService)$') { continue }
$hiveRoot = "Registry::HKEY_USERS\$sid"
$isLoaded = (Test-Path -LiteralPath $hiveRoot)
if ($seenSids.Add($sid)) {
$results.Add([PSCustomObject]@{
SID          = $sid
UserName     = $userName
LocalPath    = $localPath
HiveRoot     = $hiveRoot
IsHiveLoaded = $isLoaded
})
}
} finally {
if ($null -ne $subKey -and $subKey -is [System.IDisposable]) {
$subKey.Dispose()
}
}
}
}
if ($results.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
$results.Add([PSCustomObject]@{
SID          = "CurrentUser"
UserName     = $env:USERNAME
LocalPath    = $env:USERPROFILE.TrimEnd('\')
HiveRoot     = "HKCU:"
IsHiveLoaded = (Test-Path -LiteralPath "HKCU:\Software")
})
}
return @($results)
}
function Get-UltixFastSize {
param([Parameter(Mandatory=$true)][AllowEmptyCollection()][string[]]$TargetPaths)
[int64]$totalBytes = 0
foreach ($rawPath in $TargetPaths) {
if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }
try {
if ([System.IO.File]::Exists($rawPath)) {
$totalBytes += ([System.IO.FileInfo]::new($rawPath)).Length
continue
}
} catch { }
if (-not [System.IO.Directory]::Exists($rawPath)) { continue }
$dirStack = [System.Collections.Generic.Stack[string]]::new()
$dirStack.Push($rawPath)
while ($dirStack.Count -gt 0) {
$currentDir = $dirStack.Pop()
try {
foreach ($filePath in [System.IO.Directory]::EnumerateFiles($currentDir)) {
try {
$totalBytes += ([System.IO.FileInfo]::new($filePath)).Length
} catch [System.UnauthorizedAccessException] {
} catch { }
}
} catch [System.UnauthorizedAccessException] {
} catch { }
try {
foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($currentDir)) {
try {
$attr = [System.IO.File]::GetAttributes($subDir)
if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
$dirStack.Push($subDir)
}
} catch [System.UnauthorizedAccessException] {
} catch { }
}
} catch [System.UnauthorizedAccessException] {
} catch { }
}
}
return $totalBytes
}
function Grant-UltixRegistryKeyAccess {
param(
[Parameter(Mandatory=$true)][string]$RegistryPath,
[switch]$Recursive,
[switch]$PassThru
)
if ([string]::IsNullOrWhiteSpace($RegistryPath)) {
if ($PassThru.IsPresent) { return $false }
throw [System.ArgumentException]::new("RegistryPath cannot be empty.")
}
$baseHive   = $null
$subKeyPath = ""
if ($RegistryPath -match '^(?i)(HKLM:\\|Registry::HKEY_LOCAL_MACHINE\\)(.+)$') {
$baseHive   = [Microsoft.Win32.Registry]::LocalMachine
$subKeyPath = $matches[2]
} elseif ($RegistryPath -match '^(?i)(HKCU:\\|Registry::HKEY_CURRENT_USER\\)(.+)$') {
$baseHive   = [Microsoft.Win32.Registry]::CurrentUser
$subKeyPath = $matches[2]
} elseif ($RegistryPath -match '^(?i)(HKCR:\\|Registry::HKEY_CLASSES_ROOT\\)(.+)$') {
$baseHive   = [Microsoft.Win32.Registry]::ClassesRoot
$subKeyPath = $matches[2]
} elseif ($RegistryPath -match '^(?i)(HKU:\\|Registry::HKEY_USERS\\)(.+)$') {
$baseHive   = [Microsoft.Win32.Registry]::Users
$subKeyPath = $matches[2]
}
if ($null -eq $baseHive -or [string]::IsNullOrWhiteSpace($subKeyPath)) {
if ($PassThru.IsPresent) { return $false }
throw [System.ArgumentException]::new("Unsupported registry path format: $RegistryPath")
}
try {
[WinUltix.PrivilegeEnabler]::EnablePrivilege("SeTakeOwnershipPrivilege")
[WinUltix.PrivilegeEnabler]::EnablePrivilege("SeRestorePrivilege")
$adminSid = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid, $null)
$grantSingleKey = {
param([string]$RelPath)
$ownError = $null
$keyOwn   = $null
try {
$keyOwn = $baseHive.OpenSubKey(
$RelPath,
[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
[System.Security.AccessControl.RegistryRights]::TakeOwnership
)
if ($null -ne $keyOwn) {
try {
$aclOwn = $keyOwn.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
$aclOwn.SetOwner($adminSid)
$keyOwn.SetAccessControl($aclOwn)
} finally {
$keyOwn.Dispose()
}
}
} catch {
$ownError = $_
}
$keyAcl = $baseHive.OpenSubKey(
$RelPath,
[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
([System.Security.AccessControl.RegistryRights]::ReadPermissions -bor [System.Security.AccessControl.RegistryRights]::ChangePermissions)
)
if ($null -eq $keyAcl) {
if ($null -ne $ownError) { throw $ownError.Exception }
throw [System.IO.IOException]::new("Registry key not found: $RelPath")
}
try {
$acl = $keyAcl.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
$rule = New-Object System.Security.AccessControl.RegistryAccessRule(
$adminSid,
[System.Security.AccessControl.RegistryRights]::FullControl,
([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit),
[System.Security.AccessControl.PropagationFlags]::None,
[System.Security.AccessControl.AccessControlType]::Allow
)
$acl.SetAccessRule($rule)
$keyAcl.SetAccessControl($acl)
} finally {
$keyAcl.Dispose()
}
}
& $grantSingleKey $subKeyPath
if ($Recursive.IsPresent) {
$stack = [System.Collections.Generic.Stack[string]]::new()
$stack.Push($subKeyPath)
while ($stack.Count -gt 0) {
$curRel  = $stack.Pop()
$enumKey = $baseHive.OpenSubKey($curRel, $false)
if ($null -eq $enumKey) { continue }
try {
foreach ($childName in $enumKey.GetSubKeyNames()) {
$childRel = "$curRel\$childName"
try {
& $grantSingleKey $childRel
$stack.Push($childRel)
} catch {
$null = $_
}
}
} finally {
$enumKey.Dispose()
}
}
}
if ($PassThru.IsPresent) { return $true }
} catch {
if ($PassThru.IsPresent) { return $false }
throw
}
}
function Set-ProtectedServiceStart {
param(
[Parameter(Mandatory=$true)][string]$ServiceName,
[Parameter(Mandatory=$true)][int]$StartValue,
[switch]$StartService,
[string]$Module = ""
)
$regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
if (-not (Test-Path -LiteralPath $regPath)) { return }
$startFlag = if ($StartService.IsPresent) { " -StartService" } else { "" }
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertCommand -CommandText "Set-ProtectedServiceStart -ServiceName '$ServiceName' -StartValue $StartValue$startFlag" -Module $Module
}
$escalatedAcl = $false
try {
Set-ItemProperty -LiteralPath $regPath -Name "Start" -Value $StartValue -Type DWord -Force -ErrorAction Stop
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
$escalatedAcl = $true
try {
Grant-UltixRegistryKeyAccess -RegistryPath $regPath
Set-ItemProperty -LiteralPath $regPath -Name "Start" -Value $StartValue -Type DWord -Force -ErrorAction Stop
} catch {
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
}
throw
}
} catch {
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
}
throw
}
$scmSynced = $false
$hasScmApi = ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("SetServiceConfigLive")))
if ($hasScmApi) {
$scmSynced = [WinUltix.PrivilegeEnabler]::SetServiceConfigLive($ServiceName, $StartValue, $false)
}
$startRequested = ($StartService.IsPresent -and $StartValue -ne 4)
$liveStarted    = $false
$startErrMsg    = ""
if ($startRequested) {
if ($hasScmApi) {
$liveStarted = [WinUltix.PrivilegeEnabler]::SetServiceConfigLive($ServiceName, -1, $true)
}
if (-not $liveStarted) {
try {
Start-Service -Name $ServiceName -WarningAction SilentlyContinue -ErrorAction Stop
$liveStarted = $true
} catch {
$startErrMsg = $_.Exception.Message
}
}
}
$aclNote   = if ($escalatedAcl) { " | ACL: TrustedInstaller Bypassed" } else { "" }
$scmNote   = if ($scmSynced) { " | Live SCM: Synced" } else { " | Live SCM: Not Synced (Reboot required or SCM access denied)" }
$startNote = if ($startRequested) {
if ($liveStarted) { " | Started" } else { " | Start Failed: $startErrMsg" }
} else {
""
}
$exitCode  = if ($scmSynced -and (-not $startRequested -or $liveStarted)) { 0 } else { 1 }
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertResult -OutputText "$ServiceName -> Start=$StartValue$scmNote$startNote$aclNote" -ExitCode $exitCode -Module $Module
}
if ($exitCode -ne 0) {
if (-not $scmSynced) {
Write-GUI "    [!] ${ServiceName}: Registry Start=$StartValue saved, but live SCM sync failed (reboot required or PPL-protected)."
Set-UltixRebootRequired -Reason "Services ($ServiceName)"
}
if ($startRequested -and -not $liveStarted) {
Write-GUI "    [!] ${ServiceName}: Failed to start service ($startErrMsg)."
}
}
}
function Stop-UltixService {
param(
[Parameter(Mandatory=$true)][string]$ServiceName,
[switch]$IncludePerUserInstances,
[string]$Module = "",
[switch]$PassThru
)
$targets = [System.Collections.Generic.List[object]]::new()
try {
$mainSvc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($null -ne $mainSvc) { $targets.Add($mainSvc) }
if ($IncludePerUserInstances.IsPresent) {
foreach ($subSvc in @(Get-Service -Name "${ServiceName}_*" -ErrorAction SilentlyContinue)) {
$targets.Add($subSvc)
}
}
if ($targets.Count -eq 0) {
if ($PassThru.IsPresent) { return $true }
return
}
$runningTargets = @($targets | Where-Object { $_.Status -ne 'Stopped' })
if ($runningTargets.Count -eq 0) {
if ($PassThru.IsPresent) { return $true }
return
}
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertCommand -CommandText "Stop-UltixService -ServiceName '$ServiceName'" -Module $Module
}
$usedScmFallback = $false
$hasStopLive     = ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("StopServiceLive")))
foreach ($svc in $runningTargets) {
Stop-Service -InputObject $svc -Force -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
$svc.Refresh()
if ($svc.Status -ne 'Stopped' -and $hasStopLive) {
$usedScmFallback = $true
$ctrlAccepted = [WinUltix.PrivilegeEnabler]::StopServiceLive($svc.ServiceName)
if ($ctrlAccepted) {
Start-Sleep -Milliseconds 150
$svc.Refresh()
for ($waitStep = 0; $waitStep -lt 6 -and $svc.Status -eq 'StopPending'; $waitStep++) {
Start-Sleep -Milliseconds 150
$svc.Refresh()
}
} else {
$svc.Refresh()
}
}
}
$stillActive = @($runningTargets | Where-Object { $_.Status -ne 'Stopped' })
$allStopped  = ($stillActive.Count -eq 0)
$exitCode    = if ($allStopped) { 0 } else { 1 }
$finalStates = ($runningTargets | ForEach-Object { "$($_.ServiceName)=$($_.Status)" }) -join ", "
$scmNote     = if ($usedScmFallback) { " | Live SCM ControlService" } else { "" }
$diagNote    = if (-not $allStopped) { " | Failed to stop $($stillActive.Count)/$($runningTargets.Count) instance(s) (PPL/kernel-protected or StopPending)" } else { "" }
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertResult -OutputText "$finalStates$scmNote$diagNote" -ExitCode $exitCode -Module $Module
}
if ($PassThru.IsPresent) { return $allStopped }
} finally {
foreach ($t in $targets) {
if ($null -ne $t) { $t.Dispose() }
}
}
}
function Stop-UltixProcess {
param(
[Parameter(Mandatory=$true)][string[]]$Name,
[string]$Module = "",
[switch]$PassThru
)
$procs = @(Get-Process -Name $Name -ErrorAction SilentlyContinue)
if ($procs.Count -eq 0) {
if ($PassThru.IsPresent) {
return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true }
}
return 0
}
$killedCount = 0
$exitedCount = 0
$failedCount = 0
$procNames   = ($procs | Select-Object -ExpandProperty ProcessName -Unique) -join ","
if (-not [string]::IsNullOrWhiteSpace($Module)) {
Write-UltixExpertCommand -CommandText "Stop-Process -Name '$procNames' -Force" -Module $Module
}
try {
foreach ($p in $procs) {
try {
if ($p.HasExited) {
$exitedCount++
} else {
$p.Kill()
$killedCount++
}
} catch {
try {
Stop-Process -Id $p.Id -Force -ErrorAction Stop
$killedCount++
} catch {
$probe = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
if ($null -eq $probe) {
$exitedCount++
} else {
$probe.Dispose()
$failedCount++
}
}
}
}
} finally {
foreach ($p in $procs) {
if ($null -ne $p) { $p.Dispose() }
}
}
$allTerminated = ($failedCount -eq 0)
$exitCode      = if ($allTerminated) { 0 } else { 1 }
if (-not [string]::IsNullOrWhiteSpace($Module)) {
if ($failedCount -gt 0) {
$summary = "Terminated $killedCount/$($procs.Count) instance(s) ($procNames) | Failed/Denied: $failedCount"
} elseif ($exitedCount -gt 0) {
$summary = "Terminated $killedCount instance(s), $exitedCount already exited ($procNames)"
} else {
$summary = "Terminated $killedCount instance(s) ($procNames)"
}
Write-UltixExpertResult -OutputText $summary -ExitCode $exitCode -Module $Module
}
if ($PassThru.IsPresent) {
return [PSCustomObject]@{
Found         = $procs.Count
Killed        = $killedCount
Exited        = $exitedCount
Failed        = $failedCount
AllTerminated = $allTerminated
}
}
return $killedCount
}
function Unlock-UltixTrustedInstaller {
param([string]$Module = "CORE")
$tiRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\TrustedInstaller"
$tiStart   = (Get-ItemProperty -LiteralPath $tiRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
if ($tiStart -eq 4) {
Set-ProtectedServiceStart -ServiceName "TrustedInstaller" -StartValue 3 -Module $Module
}
}
function Grant-UltixDirectoryAdminAccess {
param(
[Parameter(Mandatory=$true)][string]$TargetPath,
[string]$Module = "CORE",
[switch]$PassThru
)
if ([string]::IsNullOrWhiteSpace($TargetPath)) {
if ($PassThru.IsPresent) { return $false }
return
}
try {
[WinUltix.PrivilegeEnabler]::EnablePrivilege("SeTakeOwnershipPrivilege")
[WinUltix.PrivilegeEnabler]::EnablePrivilege("SeRestorePrivilege")
[WinUltix.PrivilegeEnabler]::EnablePrivilege("SeBackupPrivilege")
} catch { }
$ecOwner = Invoke-UltixExe -FilePath "icacls.exe" -Arguments @($TargetPath, "/setowner", "*S-1-5-32-544", "/T", "/C", "/Q") -Module $Module
$ecGrant = Invoke-UltixExe -FilePath "icacls.exe" -Arguments @($TargetPath, "/grant", "*S-1-5-32-544:F", "/T", "/C", "/Q") -Module $Module
if ($PassThru.IsPresent) {
return ($ecOwner -eq 0 -and $ecGrant -eq 0)
}
}
function Get-UltixPowerAcIndex {
param(
[Parameter(Mandatory=$true)][string]$SettingGuid,
[string]$SubGroupGuid = "SUB_PROCESSOR",
[switch]$IncludeHidden
)
$queryFlag = if ($IncludeHidden -or $SubGroupGuid -eq "SUB_PROCESSOR") { "/qh" } else { "/q" }
$out = powercfg.exe $queryFlag SCHEME_CURRENT $SubGroupGuid $SettingGuid 2>$null
if (-not $out) { return $null }
$hexLines = @($out -match ':\s*(0x[0-9a-fA-F]+)\s*$')
if ($hexLines.Count -ge 2 -and $hexLines[-2] -match '(0x[0-9a-fA-F]+)\s*$') {
return [convert]::ToInt32($matches[1], 16)
} elseif ($hexLines.Count -eq 1 -and $hexLines[0] -match '(0x[0-9a-fA-F]+)\s*$') {
return [convert]::ToInt32($matches[1], 16)
}
return $null
}
function Update-ShellEnvironment {
param(
[array]$ModifiedItems = @(),
[switch]$ForceExplorerRestart,
[string]$Module = "CORE"
)
$needsExplorerRestart = $ForceExplorerRestart.IsPresent
$needsSearchRestart   = $false
foreach ($item in $ModifiedItems) {
if ($null -ne $item.ActionData) {
if ($item.ActionData.RestartShell -eq $true)  { $needsExplorerRestart = $true }
if ($item.ActionData.RestartSearch -eq $true) { $needsSearchRestart   = $true }
}
}
try {
[void](Invoke-UltixStep -Command "[WinUltix.ShellInterop]::BroadcastShellRefresh()" -Action {
[WinUltix.ShellInterop]::BroadcastShellRefresh()
} -SuccessOutput "Broadcasted WM_SETTINGCHANGE & SHChangeNotify" -Module $Module)
} catch {
Write-GUI "    [!] Shell broadcast refresh failed: $($_.Exception.Message)"
}
if ($needsSearchRestart) {
[void](Stop-UltixProcess -Name "SearchHost" -Module $Module)
Write-GUI " -> Refreshed Windows Search UI host (SearchHost.exe)."
}
if ($needsExplorerRestart) {
Write-GUI " -> Policy change requires shell reload. Restarting explorer.exe..."
[void](Stop-UltixProcess -Name "explorer" -Module $Module)
Start-Sleep -Milliseconds 400
$expProcs = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
if ($expProcs.Count -eq 0) {
try {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell restarted" -Module $Module)
} catch {
Write-GUI "    [!] Failed to restart explorer.exe: $($_.Exception.Message)"
}
} else {
foreach ($ep in $expProcs) { if ($null -ne $ep) { $ep.Dispose() } }
}
} else {
Write-GUI " -> Shell & Taskbar refreshed live via Win32 WM_SETTINGCHANGE / SHChangeNotify."
}
}
function Format-UltixDeviceName {
param([AllowEmptyString()][string]$RawName)
if ([string]::IsNullOrWhiteSpace($RawName)) { return "" }
$clean = $RawName.Trim()
if ($clean -match '^@([^,;]+),([^;]+);(.+)$') {
$infFile  = $matches[1].Trim().ToLowerInvariant()
$infToken = $matches[2].Trim().ToLowerInvariant()
$restPart = $matches[3].Trim()
switch ($infFile) {
"usbxhci.inf" {
if ($restPart -match ';\(([^,]+),([^,]+),([^)]+)\)\s*$') {
return "$($matches[1].Trim()) USB $($matches[2].Trim()) eXtensible Host Controller - $($matches[3].Trim()) (Microsoft)"
}
}
"hdaudbus.inf" { return "High Definition Audio Controller" }
"hdaudio.inf"  { return "High Definition Audio Device" }
"stornvme.inf" { return "Standard NVM Express Controller" }
"mshdc.inf" {
if ($infToken -match 'storahci|ahci') { return "Standard SATA AHCI Controller" }
}
"usb.inf" {
if ($infToken -match 'composite') { return "USB Composite Device" }
}
"input.inf" {
if ($infToken -match 'hid\.devicedesc') { return "USB Input Device" }
}
"keyboard.inf" {
if ($infToken -match 'hid\.keyboarddevice') { return "HID Keyboard Device" }
}
"msmouse.inf" {
if ($infToken -match 'hid\.mousedevice') { return "HID-compliant mouse" }
}
"hidclass.inf" { return "HID-compliant device" }
"hidserv.inf"  { return "HID-compliant consumer control device" }
"usbhub3.inf" {
if ($infToken -match 'usb30hub') { return "Generic SuperSpeed USB Hub" }
if ($infToken -match 'usb20hub') { return "Generic USB Hub" }
}
}
$clean = $restPart
}
$lastSemi = $clean.LastIndexOf(';')
if ($lastSemi -gt 0 -and $lastSemi -lt ($clean.Length - 1)) {
$basePart = $clean.Substring(0, $lastSemi).Trim()
$paramRaw = $clean.Substring($lastSemi + 1).Trim()
if ($paramRaw.StartsWith("(") -and $paramRaw.EndsWith(")") -and $paramRaw.Length -gt 2) {
$paramRaw = $paramRaw.Substring(1, $paramRaw.Length - 2).Trim()
}
if (-not [string]::IsNullOrWhiteSpace($paramRaw)) {
$paramList = @($paramRaw.Split(','))
if ($basePart -match '%\d+') {
for ($i = 0; $i -lt $paramList.Count; $i++) {
$token = "%$($i + 1)"
$basePart = $basePart.Replace($token, $paramList[$i].Trim())
}
$clean = $basePart.Trim()
} else {
if ($basePart -notmatch [regex]::Escape($paramRaw)) {
$clean = "$basePart ($paramRaw)"
} else {
$clean = $basePart
}
}
}
}
return $clean.Trim()
}
function Write-UltixExpertCommand {
param(
[Parameter(Mandatory=$true)][string]$CommandText,
[string]$Module = "CORE"
)
if (-not [WinUltix.ExpertConsole]::IsVisible) { return }
$ts = [DateTime]::Now.ToString("HH:mm:ss")
$modPadded = "[$Module]".PadRight(15)
[WinUltix.ExpertConsole]::WriteLine("[$ts] $modPadded > $CommandText", "93")
}
function Write-UltixExpertResult {
param(
[AllowEmptyString()][string]$OutputText,
[int]$ExitCode = 0,
[string]$Module = "CORE"
)
if (-not [WinUltix.ExpertConsole]::IsVisible) { return }
$ts = [DateTime]::Now.ToString("HH:mm:ss")
$modPad = " " * 15
$color = if ($ExitCode -eq 0) { "90" } else { "91" }
$cleanOut = if ([string]::IsNullOrWhiteSpace($OutputText)) { "OK (No stdout)" } else { $OutputText.Trim() }
[WinUltix.ExpertConsole]::WriteLine("[$ts] $modPad|-> [EXIT: $ExitCode] $cleanOut", $color)
}
function Set-UltixRegValue {
param(
[Parameter(Mandatory=$true)][string]$Path,
[AllowEmptyString()][string]$Name = "",
[Parameter(Mandatory=$true)]$Value,
[string]$Type = "DWord",
[string]$Module = "CORE"
)
$isDefaultVal = ($Name -eq "" -or $Name -eq "(Default)")
$fmtVal = if ($Type -eq "Binary" -and $Value -is [byte[]]) {
$hexPreview = ($Value | Select-Object -First 4 | ForEach-Object { "0x{0:X2}" -f $_ }) -join ","
if ($Value.Length -gt 4) { "[byte[]]($hexPreview,..[$($Value.Length)B])" } else { "[byte[]]($hexPreview)" }
} elseif ($Type -eq "MultiString" -and $Value -is [array]) {
"@(" + (($Value | ForEach-Object { "'$_'" }) -join ",") + ")"
} elseif ($Type -in @("String", "ExpandString") -or $isDefaultVal) {
"'$(([string]$Value).Replace("'", "''"))'"
} else {
"$Value"
}
if ($isDefaultVal) {
Write-UltixExpertCommand -CommandText "Set-Item -LiteralPath '$Path' -Value $fmtVal -Force" -Module $Module
} else {
Write-UltixExpertCommand -CommandText "Set-ItemProperty -LiteralPath '$Path' -Name '$Name' -Value $fmtVal -Type $Type -Force" -Module $Module
}
try {
if (-not (Test-Path -LiteralPath $Path)) {
New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
}
if ($isDefaultVal) {
Set-Item -LiteralPath $Path -Value ([string]$Value) -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "(Default) = '$Value'" -ExitCode 0 -Module $Module
} else {
$writeVal = $Value
if ($Type -eq "DWord" -and ($writeVal -is [long] -or $writeVal -is [uint32] -or $writeVal -is [uint64]) -and $writeVal -gt [int]::MaxValue -and $writeVal -le [uint32]::MaxValue) {
$writeVal = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$writeVal), 0)
}
Set-ItemProperty -LiteralPath $Path -Name $Name -Value $writeVal -Type $Type -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "$Name = $fmtVal ($Type)" -ExitCode 0 -Module $Module
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
throw
}
}
function Remove-UltixRegItem {
param(
[Parameter(Mandatory=$true)][string]$Path,
[AllowEmptyString()][string]$Name = "",
[switch]$IgnoreMissing,
[string]$Module = "CORE"
)
$isKeyDelete = [string]::IsNullOrEmpty($Name)
if (-not (Test-Path -LiteralPath $Path)) {
if ($IgnoreMissing.IsPresent) { return }
}
if ($isKeyDelete) {
Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$Path' -Recurse -Force" -Module $Module
} else {
Write-UltixExpertCommand -CommandText "Remove-ItemProperty -LiteralPath '$Path' -Name '$Name' -Force" -Module $Module
}
try {
if ($isKeyDelete) {
Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "Deleted key: $Path" -ExitCode 0 -Module $Module
} else {
Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "Deleted value: $Name" -ExitCode 0 -Module $Module
}
} catch [System.Management.Automation.PSArgumentException], [System.Management.Automation.ItemNotFoundException] {
if ($IgnoreMissing.IsPresent) {
Write-UltixExpertResult -OutputText "Already absent (No-op)" -ExitCode 0 -Module $Module
return
}
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
throw
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
throw
}
}
function Invoke-UltixExe {
param(
[Parameter(Mandatory=$true)][string]$FilePath,
[string[]]$Arguments = @(),
[string]$Module = "CORE"
)
$argLine = ($Arguments | ForEach-Object {
if ($_ -eq "") {
'""'
} elseif ($_ -match '\s' -and $_ -notmatch '^".*"$') {
$safeArg = $_ -replace '\\+$', '$0$0'
"`"$safeArg`""
} else {
$_
}
}) -join " "
Write-UltixExpertCommand -CommandText "$FilePath $argLine".Trim() -Module $Module
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $FilePath
$psi.Arguments = $argLine
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$proc = $null
try {
$proc = [System.Diagnostics.Process]::Start($psi)
if ($null -eq $proc) {
throw [System.InvalidOperationException]::new("Process failed to start: $FilePath")
}
$stderrTask = $proc.StandardError.ReadToEndAsync()
$stdout = $proc.StandardOutput.ReadToEnd()
$proc.WaitForExit()
$stderr = $stderrTask.GetAwaiter().GetResult()
$ec = $proc.ExitCode
$rawMsg = if ($ec -ne 0 -and -not [string]::IsNullOrWhiteSpace($stderr)) {
$stderr
} elseif (-not [string]::IsNullOrWhiteSpace($stdout)) {
$stdout
} else {
$stderr
}
$cleanOut = ($rawMsg -replace '\x00', '' -replace '\s+', ' ').Trim()
if ($cleanOut.Length -gt 180) { $cleanOut = $cleanOut.Substring(0, 177) + "..." }
Write-UltixExpertResult -OutputText $cleanOut -ExitCode $ec -Module $Module
return $ec
} catch {
$errMsg = $_.Exception.Message
if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
$errMsg = $_.Exception.InnerException.Message
}
Write-UltixExpertResult -OutputText "Process launch failed ($FilePath): $errMsg" -ExitCode 1 -Module $Module
throw
} finally {
if ($null -ne $proc) { $proc.Dispose() }
}
}
function Invoke-UltixStep {
param(
[Parameter(Mandatory=$true)][string]$Command,
[Parameter(Mandatory=$true)][scriptblock]$Action,
[string]$SuccessOutput = "Completed",
[string]$Module = "CORE"
)
Write-UltixExpertCommand -CommandText $Command -Module $Module
try {
$res = & $Action
$msg = if ($res -is [string] -and -not [string]::IsNullOrWhiteSpace($res)) {
($res -replace '\s+', ' ').Trim()
} else {
$SuccessOutput
}
Write-UltixExpertResult -OutputText $msg -ExitCode 0 -Module $Module
if ($null -ne $res) { return $res }
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
throw
}
}
function Get-UltixDnsCatalog {
return [ordered]@{
"Quad9 (9.9.9.9)" = @{
IPv4     = @("9.9.9.9", "149.112.112.112")
IPv6     = @("2620:fe::fe", "2620:fe::9")
Template = "https://dns.quad9.net/dns-query"
Badge    = "[SECURITY | CH]"
Category = "Security"
Summary  = "Blocks malware, phishing & C2 domains (Swiss non-profit, DNSSEC, zero-log)."
}
"Cloudflare (1.1.1.1)" = @{
IPv4     = @("1.1.1.1", "1.0.0.1")
IPv6     = @("2606:4700:4700::1111", "2606:4700:4700::1001")
Template = "https://cloudflare-dns.com/dns-query"
Badge    = "[FAST | UNFILTERED]"
Category = "Standard"
Summary  = "Unfiltered ultra-low latency global Anycast resolver (no content blocking)."
}
"Cloudflare Security (1.1.1.2)" = @{
IPv4     = @("1.1.1.2", "1.0.0.2")
IPv6     = @("2606:4700:4700::1112", "2606:4700:4700::1002")
Template = "https://security.cloudflare-dns.com/dns-query"
Badge    = "[SECURITY]"
Category = "Security"
Summary  = "Fast Anycast resolver with automatic malware & phishing domain blocking."
}
"Cloudflare Family (1.1.1.3)" = @{
IPv4     = @("1.1.1.3", "1.0.0.3")
IPv6     = @("2606:4700:4700::1113", "2606:4700:4700::1003")
Template = "https://family.cloudflare-dns.com/dns-query"
Badge    = "[PARENTAL | 18+]"
Category = "Parental"
Summary  = "Parental Control: blocks malware, phishing and adult (18+) websites."
}
"AdGuard (94.140.14.14)" = @{
IPv4     = @("94.140.14.14", "94.140.15.15")
IPv6     = @("2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff")
Template = "https://dns.adguard-dns.com/dns-query"
Badge    = "[ADBLOCK]"
Category = "AdBlock"
Summary  = "System-wide DNS blocking of ads, trackers, telemetry and phishing domains."
}
"AdGuard Family (94.140.14.15)" = @{
IPv4     = @("94.140.14.15", "94.140.15.16")
IPv6     = @("2a10:50c0::bad1:ff", "2a10:50c0::bad2:ff")
Template = "https://family.adguard-dns.com/dns-query"
Badge    = "[PARENTAL | ADS+18+]"
Category = "Parental"
Summary  = "Parental Control: blocks ads, trackers, adult (18+) & enforces SafeSearch."
}
"DNS4EU Protective (86.54.11.1)" = @{
IPv4     = @("86.54.11.1", "86.54.11.201")
IPv6     = @("2a13:1001::86:54:11:1", "2a13:1001::86:54:11:201")
Template = "https://protective.joindns4.eu/dns-query"
Badge    = "[SECURITY | EU]"
Category = "Security"
Summary  = "EU sovereign GDPR resolver: blocks malware, phishing & C2 domains."
}
"DNS4EU AdBlock (86.54.11.13)" = @{
IPv4     = @("86.54.11.13", "86.54.11.213")
IPv6     = @("2a13:1001::86:54:11:13", "2a13:1001::86:54:11:213")
Template = "https://noads.joindns4.eu/dns-query"
Badge    = "[ADBLOCK | EU]"
Category = "AdBlock"
Summary  = "EU GDPR resolver: blocks malware, phishing, web/app ads & trackers."
}
"DNS4EU Child (86.54.11.12)" = @{
IPv4     = @("86.54.11.12", "86.54.11.212")
IPv6     = @("2a13:1001::86:54:11:12", "2a13:1001::86:54:11:212")
Template = "https://child.joindns4.eu/dns-query"
Badge    = "[PARENTAL | EU 18+]"
Category = "Parental"
Summary  = "EU Parental Control: blocks malware, explicit (18+), violence & drug sites."
}
"DNS4EU Child+Ads (86.54.11.11)" = @{
IPv4     = @("86.54.11.11", "86.54.11.211")
IPv6     = @("2a13:1001::86:54:11:11", "2a13:1001::86:54:11:211")
Template = "https://child-noads.joindns4.eu/dns-query"
Badge    = "[PARENTAL | EU ALL]"
Category = "Parental"
Summary  = "EU Full Filter: blocks malware, ads/trackers, 18+, violence & drug sites."
}
"Control D Ads+Malware (76.76.2.2)" = @{
IPv4     = @("76.76.2.2", "76.76.10.2")
IPv6     = @("2606:1a40::2", "2606:1a40:1::2")
Template = "https://freedns.controld.com/p2"
Badge    = "[ADBLOCK]"
Category = "AdBlock"
Summary  = "Global Anycast DNS blocking malware, ads & tracking domains (DNSSEC, no ECS)."
}
"Control D Family (76.76.2.4)" = @{
IPv4     = @("76.76.2.4", "76.76.10.4")
IPv6     = @("2606:1a40::4", "2606:1a40:1::4")
Template = "https://freedns.controld.com/family"
Badge    = "[PARENTAL | ADS+18+]"
Category = "Parental"
Summary  = "Parental Control: blocks malware, ads, trackers, adult (18+) & drug sites."
}
"CleanBrowsing Family (185.228.168.168)" = @{
IPv4     = @("185.228.168.168", "185.228.169.168")
IPv6     = @("2a0d:2a00:1::", "2a0d:2a00:2::")
Template = "https://doh.cleanbrowsing.org/doh/family-filter/"
Badge    = "[PARENTAL | STRICT]"
Category = "Parental"
Summary  = "Strict Parental Filter: blocks 18+, proxies/VPNs, mixed-content & SafeSearch."
}
"OpenDNS (208.67.222.222)" = @{
IPv4     = @("208.67.222.222", "208.67.220.220")
IPv6     = @("2620:119:35::35", "2620:119:53::53")
Template = "https://doh.opendns.com/dns-query"
Badge    = "[SECURITY | CISCO]"
Category = "Security"
Summary  = "Cisco Umbrella Home resolver blocking phishing & known malicious domains."
}
"OpenDNS Family (208.67.222.123)" = @{
IPv4     = @("208.67.222.123", "208.67.220.123")
IPv6     = @()
Template = "https://doh.familyshield.opendns.com/dns-query"
Badge    = "[PARENTAL | IPv4]"
Category = "Parental"
Summary  = "Cisco FamilyShield: blocks adult (18+), proxies & phishing (IPv4-only)."
}
"Google (8.8.8.8)" = @{
IPv4     = @("8.8.8.8", "8.8.4.4")
IPv6     = @("2001:4860:4860::8888", "2001:4860:4860::8844")
Template = "https://dns.google/dns-query"
Badge    = "[FAST | UNFILTERED]"
Category = "Standard"
Summary  = "Unfiltered Google Public DNS (high availability, DNSSEC, no parental filter)."
}
"Default (DHCP)" = @{
IPv4     = @()
IPv6     = @()
Template = ""
Badge    = "[ISP / ROUTER]"
Category = "Dhcp"
Summary  = "Reverts all active adapters to router/ISP DHCP DNS and clears DoH locks."
}
}
}
function Format-UltixDnsDescription {
param([AllowEmptyString()][string]$Provider)
$catalog = Get-UltixDnsCatalog
if ([string]::IsNullOrWhiteSpace($Provider) -or -not $catalog.Contains($Provider)) {
return "Select a hardened or parental-control DNS profile, then click Apply DNS."
}
$cfg = $catalog[$Provider]
if ($cfg.Category -eq "Dhcp") {
return "[DNS] $Provider $($cfg.Badge)`r`n$($cfg.Summary)`r`nClears static IPv4/IPv6 NameServer entries & Dnscache DoH policies on all active NICs."
}
$v4Text = ($cfg.IPv4 -join ", ")
$v6Text = if (@($cfg.IPv6).Count -gt 0) { ($cfg.IPv6 -join ", ") } else { "Not offered (IPv4-only; disable DHCPv6 if needed)" }
return "[DNS] $Provider $($cfg.Badge) - $($cfg.Summary)`r`nIPv4: $v4Text | IPv6: $v6Text`r`nDoH : $($cfg.Template)"
}
function Get-UltixActiveNetworkAdapters {
$dnsCatalog = Get-UltixDnsCatalog
$ipToProvider = @{}
foreach ($kvp in $dnsCatalog.GetEnumerator()) {
foreach ($ip in @($kvp.Value.IPv4)) {
if (-not [string]::IsNullOrWhiteSpace($ip)) { $ipToProvider[$ip] = $kvp.Key }
}
}
$adapters = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
if ($nic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }
try {
$ipProps = $nic.GetIPProperties()
if ($null -eq $ipProps) { continue }
$validGw = @($ipProps.GatewayAddresses | Where-Object { $_.Address.ToString() -notin @("0.0.0.0", "::") })
if ($validGw.Count -eq 0) { continue }
$v4Props = $ipProps.GetIPv4Properties()
if ($null -eq $v4Props -or $v4Props.Index -le 0) { continue }
$v4Addrs = [System.Collections.Generic.List[string]]::new()
$v6Addrs = [System.Collections.Generic.List[string]]::new()
foreach ($dnsIp in $ipProps.DnsAddresses) {
if ($dnsIp.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
$v4Addrs.Add($dnsIp.ToString())
} elseif ($dnsIp.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6 -and -not $dnsIp.IsIPv6SiteLocal) {
$v6Addrs.Add($dnsIp.ToString())
}
}
$ifGuid     = [string]$nic.Id
$v4RegKey   = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$ifGuid"
$v6RegKey   = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$ifGuid"
$staticNs   = [string](Get-ItemProperty -LiteralPath $v4RegKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
$staticNsV6 = [string](Get-ItemProperty -LiteralPath $v6RegKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
$primaryV4  = if ($v4Addrs.Count -gt 0) { $v4Addrs[0] } else { "" }
$providerName = if ([string]::IsNullOrWhiteSpace($staticNs)) {
"Default (DHCP)"
} elseif ($ipToProvider.ContainsKey($primaryV4)) {
$ipToProvider[$primaryV4]
} else {
"Custom"
}
$isDohActive = $false
if (-not [string]::IsNullOrWhiteSpace($ifGuid) -and -not [string]::IsNullOrWhiteSpace($primaryV4)) {
$dohKey = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\$ifGuid\DohInterfaceSettings\Doh\$primaryV4"
$flags  = (Get-ItemProperty -LiteralPath $dohKey -Name "DohFlags" -ErrorAction SilentlyContinue).DohFlags
if ($null -ne $flags -and ($flags -band 1) -eq 1) { $isDohActive = $true }
}
$adapters.Add([PSCustomObject]@{
InterfaceIndex   = [int]$v4Props.Index
InterfaceGuid    = $ifGuid
InterfaceName    = [string]$nic.Description
InterfaceAlias   = [string]$nic.Name
DnsV4            = @($v4Addrs)
DnsV6            = @($v6Addrs)
PrimaryV4        = $primaryV4
StaticNameServer = $staticNs
StaticNameServerV6 = $staticNsV6
ProviderName     = $providerName
IsDohActive      = $isDohActive
})
} catch { }
}
return @($adapters)
}
function Invoke-AsyncTask {
param(
[Parameter(Mandatory=$true)][scriptblock]$ScriptBlock,
[array]$Arguments = @(),
[Parameter(Mandatory=$true)][scriptblock]$OnComplete,
[scriptblock]$OnError = $null,
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[int]$PollIntervalMs = 150
)
if ($null -ne $UltixSync) {
$prevLock = $UltixSync.LockProgress
$prevProg = $UltixSync.Progress
$UltixSync.LockProgress = $true
try {
$nestedOut = & $ScriptBlock @Arguments
if ($null -ne $OnComplete) { & $OnComplete $nestedOut }
} catch {
$errDetail = $_.Exception.Message
if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
$errDetail = $_.Exception.InnerException.Message
}
if ($null -ne $UltixSync.NestedErrors) {
$UltixSync.NestedErrors.Enqueue($errDetail)
}
Write-GUI "  [ERROR] Nested task failed: $errDetail"
Write-UltixExpertResult -OutputText "Nested task failed: $errDetail" -ExitCode 1 -Module "CORE"
if ($null -ne $OnError) {
& $OnError $errDetail
}
} finally {
$UltixSync.LockProgress = $prevLock
$UltixSync.Progress     = $prevProg
}
return
}
foreach ($ctrl in $ControlsToDisable) {
if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $false }
}
$syncContext = [hashtable]::Synchronized(@{
Logs             = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
RebootReasons    = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
NestedErrors     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
Progress         = -1
LockProgress     = $false
TrackFailureLogs = $false
TrackedFailures  = 0
})
$iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
$fnRoster = if ($null -ne $Global:UltixToolkitFunctions -and $Global:UltixToolkitFunctions.Count -gt 0) {
$Global:UltixToolkitFunctions
} else {
@("Get-UltixUserProfiles", "Get-UltixFastSize", "Set-ProtectedServiceStart", "Get-UltixPowerAcIndex")
}
foreach ($fnName in $fnRoster) {
if ($fnName -in @("Write-GUI", "Update-Progress", "Show-Description", "Restore-Log", "Set-UltixRebootRequired")) { continue }
$cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction SilentlyContinue
if ($null -ne $cmd) {
$iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList $fnName, $cmd.Definition))
}
}
$iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Write-GUI", 'param([AllowEmptyString()][string]$Message, [switch]$DeferUpdate) if ($null -ne $UltixSync -and -not [string]::IsNullOrWhiteSpace($Message)) { $UltixSync.Logs.Enqueue($Message) }'))
$iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Update-Progress", 'param([int]$Percent) if ($null -ne $UltixSync -and -not $UltixSync.LockProgress) { $UltixSync.Progress = $Percent }'))
$iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Set-UltixRebootRequired", 'param([string]$Reason = "Pending Changes") if ($null -ne $UltixSync -and $null -ne $UltixSync.RebootReasons) { $UltixSync.RebootReasons.Enqueue($Reason) }'))
if ($null -eq $global:UltixActiveTasks) {
$global:UltixActiveTasks = [System.Collections.Generic.List[hashtable]]::new()
}
$runspace  = $null
$ps        = $null
$timer     = $null
$taskEntry = $null
try {
$runspace = [runspacefactory]::CreateRunspace($iss)
$runspace.ApartmentState = "STA"
$runspace.ThreadOptions  = "ReuseThread"
$runspace.Open()
$runspace.SessionStateProxy.SetVariable("UltixSync", $syncContext)
$runspace.SessionStateProxy.SetVariable("AppVersion", $Global:AppVersion)
$runspace.SessionStateProxy.SetVariable("ScriptDir", $ScriptDir)
$ps = [powershell]::Create()
$ps.Runspace = $runspace
[void]$ps.AddScript($ScriptBlock)
foreach ($arg in $Arguments) {
[void]$ps.AddArgument($arg)
}
$asyncResult = $ps.BeginInvoke()
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $PollIntervalMs
$taskEntry = @{
PS           = $ps
Runspace     = $runspace
AsyncResult  = $asyncResult
Controls     = $ControlsToDisable
OnComplete   = $OnComplete
OnError      = $OnError
SyncContext  = $syncContext
Timer        = $timer
LastProgress = -1
}
$timer.Tag = $taskEntry
[void]$global:UltixActiveTasks.Add($taskEntry)
} catch {
if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
if ($null -ne $runspace) { try { $runspace.Close(); $runspace.Dispose() } catch { } }
foreach ($ctrl in $ControlsToDisable) {
if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
}
Write-GUI "  [ERROR] Failed to initialize background Runspace: $($_.Exception.Message)"
return
}
$timer.Add_Tick({
$state = $this.Tag
$sync  = $state.SyncContext
$dequeuedAny = $false
$logLine = $null
while ($sync.Logs.TryDequeue([ref]$logLine)) {
if ($sync.TrackFailureLogs -and
$logLine -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
$logLine -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
$sync.TrackedFailures++
}
Write-GUI -Message $logLine -DeferUpdate
$dequeuedAny = $true
}
if ($dequeuedAny -and $null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
$global:infoBox.ScrollToCaret()
$global:infoBox.Update()
}
$rbReason = $null
while ($sync.RebootReasons.TryDequeue([ref]$rbReason)) {
Set-UltixRebootRequired -Reason $rbReason
}
if (-not $sync.LockProgress -and $sync.Progress -ge 0 -and $sync.Progress -ne $state.LastProgress) {
$state.LastProgress = $sync.Progress
Update-Progress $sync.Progress
}
if (-not $state.AsyncResult.IsCompleted) { return }
$this.Stop()
$taskOutput    = $null
$taskError     = $null
$nonTermErrors = [System.Collections.Generic.List[string]]::new()
try {
$taskOutput = $state.PS.EndInvoke($state.AsyncResult)
} catch {
$taskError = $_
} finally {
if ($state.PS.HadErrors -and $state.PS.Streams.Error.Count -gt 0) {
foreach ($errRec in $state.PS.Streams.Error) {
$errMsg = if ($null -ne $errRec.Exception -and -not [string]::IsNullOrWhiteSpace($errRec.Exception.Message)) {
$errRec.Exception.Message
} else {
[string]$errRec
}
if (-not [string]::IsNullOrWhiteSpace($errMsg)) {
$nonTermErrors.Add($errMsg)
}
}
}
$dequeuedFinal = $false
while ($sync.Logs.TryDequeue([ref]$logLine)) {
if ($sync.TrackFailureLogs -and
$logLine -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
$logLine -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
$sync.TrackedFailures++
}
Write-GUI -Message $logLine -DeferUpdate
$dequeuedFinal = $true
}
$rbReasonFinal = $null
while ($sync.RebootReasons.TryDequeue([ref]$rbReasonFinal)) {
Set-UltixRebootRequired -Reason $rbReasonFinal
}
if ($dequeuedFinal -and $null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
$global:infoBox.ScrollToCaret()
$global:infoBox.Update()
}
if ($null -ne $global:UltixActiveTasks) {
[void]$global:UltixActiveTasks.Remove($state)
}
$state.PS.Dispose()
$state.Runspace.Close()
$state.Runspace.Dispose()
$this.Dispose()
foreach ($ctrl in $state.Controls) {
if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
}
}
if ($nonTermErrors.Count -gt 0) {
if ($sync.TrackFailureLogs) {
$sync.TrackedFailures += $nonTermErrors.Count
}
$maxShow = [math]::Min(10, $nonTermErrors.Count)
for ($eIdx = 0; $eIdx -lt $maxShow; $eIdx++) {
$eLine = ($nonTermErrors[$eIdx] -replace '\s+', ' ').Trim()
Write-GUI "  [ERROR] Non-terminating error: $eLine"
Write-UltixExpertResult -OutputText "Non-terminating error: $eLine" -ExitCode 1 -Module "CORE"
}
if ($nonTermErrors.Count -gt $maxShow) {
$extraCnt = $nonTermErrors.Count - $maxShow
Write-GUI "  [ERROR] ... and $extraCnt additional non-terminating error(s) suppressed."
Write-UltixExpertResult -OutputText "$extraCnt additional non-terminating error(s) suppressed" -ExitCode 1 -Module "CORE"
}
}
if ($null -ne $taskError) {
Update-Progress 0
$errDetail = $taskError.Exception.Message
if ($null -ne $taskError.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($taskError.Exception.InnerException.Message)) {
$errDetail = $taskError.Exception.InnerException.Message
}
Write-GUI "  [ERROR] Background task failed: $errDetail"
Write-UltixExpertResult -OutputText "Background task failed: $errDetail" -ExitCode 1 -Module "CORE"
if ($null -ne $state.OnError) {
& $state.OnError $errDetail
}
return
}
if ($null -ne $state.OnComplete) {
& $state.OnComplete $taskOutput
}
})
$timer.Start()
}
function Invoke-UltixAuditFlow {
param(
[Parameter(Mandatory=$true)][string]$ScannerFunction,
[array]$ScannerArguments = @(),
[Parameter(Mandatory=$true)][string]$AuditLabel,
[string]$ModalTitle = "",
[string]$ModalDescription = "",
[string]$ExecutorFunction = "",
[hashtable]$ExecutorExtraParams = @{},
[scriptblock]$PostExecuteScript = $null,
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$AuditOnly,
[switch]$EnableRevert,
[switch]$SkipModalIfClean,
[string]$AuditPrefix = "Detected"
)
if ($AuditOnly) {
Write-GUI "--- AUDIT: $AuditLabel (Background Thread) ---"
} else {
Write-GUI " -> Scanning $AuditLabel (Background Thread)..."
}
Update-Progress 5
$sb          = (Get-Command -Name $ScannerFunction).ScriptBlock
$isAuditOnly = $AuditOnly.IsPresent
$skipClean   = $SkipModalIfClean.IsPresent
$useRevert   = $EnableRevert.IsPresent
Invoke-AsyncTask -ScriptBlock $sb -Arguments $ScannerArguments -ControlsToDisable $ControlsToDisable -OnComplete ({
param($output)
Update-Progress 0
[array]$auditData = @($output | Where-Object { $null -ne $_ })
$detected = @($auditData | Where-Object { $_.IsDetected })
if ($isAuditOnly) {
if ($detected.Count -gt 0) {
foreach ($d in $detected) {
$isOpt = (
($d.PSObject.Properties.Match("OptIn").Count -gt 0 -and [bool]$d.OptIn) -or
($null -ne $d.ActionData -and $d.ActionData -is [hashtable] -and $d.ActionData.OptIn -eq $true)
)
if ($isOpt) {
Write-GUI "  [*] Optional (${AuditPrefix}): $($d.UIDisplayName)"
} else {
Write-GUI "  [!] ${AuditPrefix}: $($d.UIDisplayName)"
}
}
Write-GUI "-> STATUS: $($detected.Count) item(s) flagged.`n"
} else {
Write-GUI "  [OK] Optimized / Clean.`n"
}
return
}
if ($skipClean -and $detected.Count -eq 0) {
Write-GUI "  [OK] System is completely clean. Nothing to process.`n"
return
}
$modalRes = Show-ActionModal -Title $ModalTitle -Description $ModalDescription -AuditResults $auditData -EnableRevert:$useRevert
if ($null -ne $modalRes -and $null -ne $modalRes.Items -and $modalRes.Items.Count -gt 0) {
$execCmd = Get-Command -Name $ExecutorFunction -ErrorAction SilentlyContinue
if ($null -ne $execCmd) {
$invokeParams = @{ SelectedItems = $modalRes.Items }
if ($execCmd.Parameters.ContainsKey("Operation")) {
$invokeParams["Operation"] = $modalRes.Action
}
if ($execCmd.Parameters.ContainsKey("ControlsToDisable")) {
$invokeParams["ControlsToDisable"] = $ControlsToDisable
}
foreach ($kvp in $ExecutorExtraParams.GetEnumerator()) {
$invokeParams[$kvp.Key] = $kvp.Value
}
& $ExecutorFunction @invokeParams
}
if ($null -ne $PostExecuteScript) {
& $PostExecuteScript $modalRes.Items $modalRes.Action
}
} else {
Write-GUI " -> Operation cancelled.`n"
}
}.GetNewClosure())
}
function Write-GUI {
param(
[AllowEmptyString()][string]$Message,
[switch]$DeferUpdate
)
if ($null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
if ($global:infoBox -is [System.Windows.Forms.RichTextBox]) {
if ($Message -eq "") {
$global:infoBox.AppendText("`r`n")
if (-not $DeferUpdate) {
$global:infoBox.ScrollToCaret()
$global:infoBox.Update()
}
return
}
$msgColor = [System.Drawing.Color]::LightGray
if ($Message -match '^\s*(===|---)') {
$msgColor = [System.Drawing.Color]::Cyan
} elseif ($Message -match '\[ERROR\]|\[\-\]|(?i)\bfailed\b|(?i)(?<!Windows\s|Hardware\s)\berror\b(?!\s+Reporting)') {
$msgColor = [System.Drawing.Color]::IndianRed
} elseif ($Message -match '\[!\]|(?i)\bWARNING\b|-> STATUS:') {
$msgColor = [System.Drawing.Color]::Orange
} elseif ($Message -match '\[OK\]|\[\+\]|\[ENABLED\]|(?i)\b(completed|online|restored|clean)\b') {
$msgColor = [System.Drawing.Color]::LightGreen
} elseif ($Message -match '\[\*\]|\[DISABLED\]|^\s*->') {
$msgColor = [System.Drawing.Color]::LightSkyBlue
}
$global:infoBox.SelectionStart  = $global:infoBox.TextLength
$global:infoBox.SelectionLength = 0
$global:infoBox.SelectionColor  = [System.Drawing.Color]::FromArgb(255, 115, 115, 115)
$global:infoBox.AppendText("`r`n[$(Get-Date -Format 'HH:mm:ss')] ")
$global:infoBox.SelectionStart  = $global:infoBox.TextLength
$global:infoBox.SelectionLength = 0
$global:infoBox.SelectionColor  = $msgColor
$global:infoBox.AppendText($Message)
if (-not $DeferUpdate) {
$global:infoBox.ScrollToCaret()
$global:infoBox.Update()
}
} else {
$line = if ($Message -eq "") { "`r`n" } else { "`r`n[$(Get-Date -Format 'HH:mm:ss')] $Message" }
$global:infoBox.AppendText($line)
if (-not $DeferUpdate) {
$global:infoBox.Update()
}
}
} else {
Write-Host $Message -ForegroundColor Cyan
}
}
function Write-UltixSystemBanner {
param(
[string]$StatusMessage = "Ready for deployment. Modular architecture loaded successfully.",
[switch]$ShowQuickGuide
)
if ($null -eq $global:infoBox -or $global:infoBox.IsDisposed) { return }
$ntCur = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -Name "ProductName", "DisplayVersion", "ReleaseId", "CurrentBuild", "UBR" -ErrorAction SilentlyContinue
$prodName = if ($null -ne $ntCur -and $ntCur.ProductName) { [string]$ntCur.ProductName } else { "Windows OS" }
$buildNum = if ($null -ne $ntCur -and $ntCur.CurrentBuild) { [int]$ntCur.CurrentBuild } else { [Environment]::OSVersion.Version.Build }
if ($buildNum -ge 22000 -and $prodName -match 'Windows 10') {
$prodName = $prodName -replace 'Windows 10', 'Windows 11'
}
$dispVer = if ($null -ne $ntCur -and $ntCur.DisplayVersion) { [string]$ntCur.DisplayVersion } elseif ($null -ne $ntCur -and $ntCur.ReleaseId) { [string]$ntCur.ReleaseId } else { "" }
$ubr     = if ($null -ne $ntCur -and $null -ne $ntCur.UBR) { ".$($ntCur.UBR)" } else { "" }
$osStr   = "$prodName $(if($dispVer){"$dispVer "})(Build $buildNum$ubr)"
$biosProps = Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\BIOS" -Name "BaseBoardProduct" -ErrorAction SilentlyContinue
$boardStr  = if ($null -ne $biosProps -and -not [string]::IsNullOrWhiteSpace($biosProps.BaseBoardProduct)) { " | Board: $($biosProps.BaseBoardProduct.Trim())" } else { "" }
$cpuName = (Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\CentralProcessor\0" -Name "ProcessorNameString" -ErrorAction SilentlyContinue).ProcessorNameString
if ([string]::IsNullOrWhiteSpace($cpuName)) { $cpuName = "Unknown CPU" } else { $cpuName = $cpuName.Trim() }
$physCores = if (Get-Command Get-UltixPhysicalCoreMasks -ErrorAction SilentlyContinue) { (Get-UltixPhysicalCoreMasks).Count } else { [Environment]::ProcessorCount }
$logCores  = [Environment]::ProcessorCount
$topoLabel = if (Get-Command Get-CPUTopologyProfile -ErrorAction SilentlyContinue) { (Get-CPUTopologyProfile).Label } else { "Standard" }
$l3Str  = ""
$l3List = @([WinUltix.CpuTopology]::GetL3Caches())
if ($l3List.Count -gt 0) {
[uint64]$totalL3Bytes = 0
foreach ($c in $l3List) { $totalL3Bytes += [uint64]$c.SizeBytes }
$totalL3MB = [math]::Round($totalL3Bytes / 1MB, 0)
if ($l3List.Count -gt 1) {
$domParts = @($l3List | Sort-Object SizeBytes -Descending | ForEach-Object { "$([math]::Round($_.SizeBytes / 1MB, 0))" }) -join "+"
$l3Str = " | L3: $totalL3MB MB ($domParts MB)"
} elseif ($totalL3MB -gt 0) {
$l3Str = " | L3: $totalL3MB MB"
}
}
$rawRamKB = [uint64][WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()
$ramStr   = [WinUltix.SmbiosRamInfo]::GetRamSummary($rawRamKB)
$activeMt = if ($ramStr -match '@\s*(\d+)\s*MT/s') { [int]$matches[1] } else { 0 }
$specMt = 0
$specCl = 0
if ($ramStr -match '(?i)(?:^|[^0-9])([2-9]\d00)[A-Z0-9]{0,5}?(?:CL|[CJZL])(\d{2})(?:[^0-9]|$)') {
$specMt = [int]$matches[1]
$specCl = [int]$matches[2]
}
elseif ($ramStr -match '(?i)(?:KF[45]|G)(\d{2,3})C(\d{2})\b') {
$rawSpd = [int]$matches[1]
$specMt = if ($rawSpd -lt 100) { $rawSpd * 100 } else { $rawSpd * 10 }
$specCl = [int]$matches[2]
}
elseif ($ramStr -match '(?i)\bCL(\d{2})\b') {
$specCl = [int]$matches[1]
}
if ($specMt -gt 0 -and $specCl -gt 0) {
if ($activeMt -gt 0 -and [math]::Abs($activeMt - $specMt) -le 200) {
$ramStr = $ramStr -replace ' MT/s ', " MT/s CL$specCl "
} elseif ($activeMt -gt 0 -and $activeMt -lt ($specMt - 200)) {
$ramStr = $ramStr -replace ' MT/s ', " MT/s [XMP/EXPO Off - Spec: $specMt CL$specCl] "
}
} elseif ($specCl -gt 0) {
$ramStr = $ramStr -replace ' MT/s ', " MT/s CL$specCl "
}
$gpuEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
$pciRoot    = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
$classRoot  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class", $false)
if ($null -ne $pciRoot -and $null -ne $classRoot) {
try {
foreach ($venName in $pciRoot.GetSubKeyNames()) {
$venKey = $pciRoot.OpenSubKey($venName, $false)
if ($null -eq $venKey) { continue }
try {
foreach ($instName in $venKey.GetSubKeyNames()) {
$instKey = $venKey.OpenSubKey($instName, $false)
if ($null -eq $instKey) { continue }
try {
$clsName = [string]$instKey.GetValue("Class", "")
$clsGuid = [string]$instKey.GetValue("ClassGUID", "")
$drvRel  = [string]$instKey.GetValue("Driver", "")
$svcName = [string]$instKey.GetValue("Service", "")
$isDisplay = (
$clsName -match '^(?i)Display$' -or
$clsGuid -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or
$drvRel  -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or
$svcName -match '^(?i)(nvlddmkm|amdkmdag|amdwddmg|igfx|igfxn)$'
)
if (-not $isDisplay) { continue }
$instanceId = "PCI\$venName\$instName"
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }
$rawGpuName = [string]$instKey.GetValue("FriendlyName", "")
if ([string]::IsNullOrWhiteSpace($rawGpuName)) { $rawGpuName = [string]$instKey.GetValue("DeviceDesc", "") }
$gpuName = Format-UltixDeviceName -RawName $rawGpuName
[uint64]$vramBytes = 0
$drvVer = ""
if (-not [string]::IsNullOrWhiteSpace($drvRel)) {
$drvKey = $classRoot.OpenSubKey($drvRel, $false)
if ($null -ne $drvKey) {
try {
$descVal = [string]$drvKey.GetValue("DriverDesc", "")
if (-not [string]::IsNullOrWhiteSpace($descVal)) { $gpuName = $descVal.Trim() }
$drvVer  = [string]$drvKey.GetValue("DriverVersion", "")
foreach ($qwProp in @("HardwareInformation.qwMemorySize", "Settings\HardwareInformation.qwMemorySize")) {
$rawQw = $drvKey.GetValue($qwProp, $null)
if ($null -ne $rawQw) {
if ($rawQw -is [long] -or $rawQw -is [uint64] -or $rawQw -is [int]) {
if ([int64]$rawQw -gt 0) { $vramBytes = [uint64]$rawQw; break }
} elseif ($rawQw -is [byte[]] -and $rawQw.Length -ge 8) {
$vramBytes = [BitConverter]::ToUInt64($rawQw, 0)
if ($vramBytes -gt 0) { break }
}
}
}
if ($vramBytes -eq 0) {
$rawMem = $drvKey.GetValue("HardwareInformation.MemorySize", $null)
if ($null -ne $rawMem) {
if ($rawMem -is [int] -or $rawMem -is [long]) {
$vramBytes = [uint64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$rawMem), 0)
} elseif ($rawMem -is [byte[]] -and $rawMem.Length -ge 4) {
$vramBytes = [uint64][BitConverter]::ToUInt32($rawMem, 0)
}
}
}
} finally {
$drvKey.Dispose()
}
}
}
if ([string]::IsNullOrWhiteSpace($gpuName)) { $gpuName = "PCI Display Adapter" }
$vramStr = if ($vramBytes -ge 1073741824) {
"$([math]::Round($vramBytes / 1GB, 1)) GB VRAM"
} elseif ($vramBytes -gt 0) {
"$([math]::Round($vramBytes / 1MB, 0)) MB VRAM"
} else {
"Shared VRAM"
}
$drvFormatted = $drvVer
if (($svcName -eq "nvlddmkm" -or $gpuName -match '(?i)(NVIDIA|GeForce|RTX|GTX|Quadro)') -and $drvVer -match '^\d+\.\d+\.\d*(\d)\.(\d{2})(\d{2})$') {
$drvFormatted = "$($matches[1])$($matches[2]).$($matches[3])"
}
$pcieLink = [WinUltix.PnpTree]::GetPcieLinkInfo($instanceId)
$pcieStr  = if (-not [string]::IsNullOrWhiteSpace($pcieLink))      { " | $pcieLink" } else { "" }
$verStr   = if (-not [string]::IsNullOrWhiteSpace($drvFormatted))  { " | Drv: $drvFormatted" } else { "" }
$gpuEntries.Add([PSCustomObject]@{
VramBytes = $vramBytes
Text      = "$gpuName ($vramStr$pcieStr$verStr)"
})
} finally {
$instKey.Dispose()
}
}
} finally {
$venKey.Dispose()
}
}
} finally {
$pciRoot.Dispose()
$classRoot.Dispose()
}
}
$gpuStr = if ($gpuEntries.Count -gt 0) {
@($gpuEntries | Sort-Object VramBytes -Descending | Select-Object -ExpandProperty Text) -join " + "
} else {
"Standard Display Adapter"
}
$global:infoBox.SelectionColor = [System.Drawing.Color]::Cyan
$global:infoBox.AppendText("--- WINULTIX $Global:AppVersion ---`r`n")
$global:infoBox.SelectionColor = [System.Drawing.Color]::FromArgb(255, 165, 175, 185)
$global:infoBox.AppendText("[SYS] OS  : $osStr$boardStr`r`n")
$global:infoBox.AppendText("[CPU] PRC : $cpuName ($($physCores)C/$($logCores)T | $topoLabel$l3Str)`r`n")
$global:infoBox.AppendText("[RAM] MEM : $ramStr`r`n")
$global:infoBox.AppendText("[GPU] GFX : $gpuStr`r`n`r`n")
if (-not [string]::IsNullOrWhiteSpace($StatusMessage)) {
$global:infoBox.SelectionColor = [System.Drawing.Color]::LightGreen
$global:infoBox.AppendText("$StatusMessage`r`n")
}
if ($null -ne $global:UltixRebootReasons -and $global:UltixRebootReasons.Count -gt 0) {
$global:infoBox.SelectionColor = [System.Drawing.Color]::Orange
$global:infoBox.AppendText("[*] Reboot Recommended to finalize: $(@($global:UltixRebootReasons) -join ', ')`r`n")
}
if ($ShowQuickGuide.IsPresent) {
$cHead = [System.Drawing.Color]::Cyan
$cKey  = [System.Drawing.Color]::LightSkyBlue
$cText = [System.Drawing.Color]::FromArgb(255, 195, 200, 208)
$appendSeg = {
param([string]$Text, [System.Drawing.Color]$Color)
$global:infoBox.SelectionStart  = $global:infoBox.TextLength
$global:infoBox.SelectionLength = 0
$global:infoBox.SelectionColor  = $Color
$global:infoBox.AppendText($Text)
}
& $appendSeg "`r`n--- QUICK START (ZERO BLACK BOXES) ---`r`n" $cHead
& $appendSeg "  * Checklists     : " $cKey
& $appendSeg "Cleanup, Debloat, Tweaks, Services & Security ask before changing.`r`n" $cText
& $appendSeg "  * [ ? ] Buttons  : " $cKey
& $appendSeg "Read-only audit printed directly into this log (zero OS changes).`r`n" $cText
& $appendSeg "  * [ OPTIONAL ]   : " ([System.Drawing.Color]::Gold)
& $appendSeg "Opt-In items stay unchecked (Camera, Mic, Printer, Xbox, VBS, USB).`r`n" $cText
& $appendSeg "  * 1-Click Revert : " ([System.Drawing.Color]::LightGreen)
& $appendSeg "Tweaks, Services, Security & Hardware support symmetric rollback.`r`n" $cText
& $appendSeg "  * [ Expert: ON ] : " ([System.Drawing.Color]::Orange)
& $appendSeg "Live Win32 console showing exact commands, reg writes & exit codes.`r`n`r`n" $cText
& $appendSeg "  Button Colors    : " $cKey
& $appendSeg "Slate" ([System.Drawing.Color]::Silver)
& $appendSeg " = Standard | " $cText
& $appendSeg "Blue" ([System.Drawing.Color]::LightSkyBlue)
& $appendSeg " = Inspector / Read-Only | " $cText
& $appendSeg "Red" ([System.Drawing.Color]::IndianRed)
& $appendSeg " = Aggressive`r`n" $cText
& $appendSeg "  Typical Order    : " $cKey
& $appendSeg "Debloat -> Tweaks -> Services -> Security -> Hardware (Scan First)`r`n" $cText
$global:infoBox.SelectionStart  = $global:infoBox.TextLength
$global:infoBox.SelectionLength = 0
$global:infoBox.SelectionColor  = [System.Drawing.Color]::LightGray
}
}
function Show-Description {
param([string]$Desc)
if ($null -ne $global:descBox -and -not $global:descBox.IsDisposed) {
$global:descBox.Text = $Desc -replace "(?<!`r)`n", "`r`n"
}
}
$global:UltixTabDescriptions = @{
"Cleanup"   = "[CLEANUP] Disk, cache & orphan hygiene (WU, Temp, Browsers, Shaders, DriverStore, MSI).`r`nEvery tool scans first and opens a checklist or grid so you review items before removal.`r`nHover any button for details, or click [?] for a read-only audit into the log below."
"Debloat"   = "[DEBLOAT] OneDrive removal, 68 UWP/AI targets (Recall/Copilot), FOD & Appx GC.`r`nCore OS/Store/Xbox runtimes are protected; daily apps (Photos/Camera/Xbox) are Opt-In.`r`nBottom grids are manual inspectors for targeted review only (do not Select All)."
"Tweaks"    = "[TWEAKS] Taskbar, Start Menu, Explorer, Power/Display, Raw Mouse & Gaming Registry.`r`nEvery category supports read-only [?] audits and 1-click Symmetric Revert to defaults.`r`nHover any button for details before opening its interactive checklist."
"Services"  = "[SERVICES] Reversible Office (12) & Gaming (60) profiles, Telemetry Tasks & 3 managers.`r`nCritical OS services are locked in Red; Printer, Camera, RDP & Xbox are Opt-In.`r`nUse the bottom grids for targeted manual control of services, tasks & startup items."
"Security"  = "[SECURITY] Privacy/AppPrivacy, UEFI WPBT block, 4-Layer USB Guard, SRP+IFEO & DoH DNS.`r`nAll policy locks support 1-click Revert; restrictive USB & device locks are Opt-In.`r`nBottom buttons launch classic Win32 Control Panel & MMC tools directly."
"Integrity" = "[INTEGRITY] OS recovery (ChkDisk/DISM/SFC, WinSxS, WMI, WU, Network, Spooler, Store).`r`nRun [?] health audits first (read-only); heavy/disruptive repairs prompt before running.`r`nHover any button to inspect exact recovery actions before launching."
"Hardware"  = "[HARDWARE] Low-level latency cockpit. Read-only diagnostics: USB Map, WHEA & Live DPC.`r`nTuners (Affinity, CPPC, Quantum, MSI/IRQ, Timer, NVMe, NDIS) include backup & restore.`r`nHover any button to check whether changes apply live or require a reboot."
}
function Restore-Log {
if ($null -ne $global:descBox -and -not $global:descBox.IsDisposed) {
$tabKey = if ($null -ne $global:tabControl -and -not $global:tabControl.IsDisposed -and $null -ne $global:tabControl.SelectedTab) {
[string]$global:tabControl.SelectedTab.Text
} else {
""
}
if (-not [string]::IsNullOrWhiteSpace($tabKey) -and $global:UltixTabDescriptions.ContainsKey($tabKey)) {
$global:descBox.Text = $global:UltixTabDescriptions[$tabKey]
} else {
$global:descBox.Text = "Hover over any button to see operation details."
}
}
}
function Update-Progress {
param([int]$Percent)
if ($null -ne $global:progBar -and -not $global:progBar.IsDisposed) {
$clamped = [math]::Max(0, [math]::Min(100, $Percent))
$global:progBar.Value = $clamped
$global:progBar.Invalidate()
$global:progBar.Update()
}
}
$global:UltixRebootReasons = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
function Set-UltixRebootRequired {
param([string]$Reason = "Pending Changes")
if ($null -eq $global:UltixRebootReasons) {
$global:UltixRebootReasons = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
}
$cleanReason = if ([string]::IsNullOrWhiteSpace($Reason)) { "Pending Changes" } else { $Reason.Trim() }
[void]$global:UltixRebootReasons.Add($cleanReason)
if ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired) {
$baseTitle = "WinUltix - Ultimate System Toolkit $Global:AppVersion"
$tag = if ($global:UltixRebootReasons.Count -le 3) {
"  [Reboot Recommended: $(@($global:UltixRebootReasons) -join ', ')]"
} else {
"  [Reboot Recommended ($($global:UltixRebootReasons.Count) subsystems)]"
}
$global:form.Text = "$baseTitle$tag"
}
}
function Update-DNSLabel {
if ($null -eq $global:lblCurrentDNS -or $global:lblCurrentDNS.IsDisposed) { return }
try {
$activeNic = @(Get-UltixActiveNetworkAdapters) | Select-Object -First 1
if ($null -eq $activeNic) {
$global:lblCurrentDNS.Text = "Current DNS: No active internet route"
$global:lblCurrentDNS.AccessibleDescription = "No active network adapter with a default gateway was detected."
$global:lblCurrentDNS.ForeColor = [System.Drawing.Color]::DarkGray
return
}
if ([string]::IsNullOrWhiteSpace($activeNic.StaticNameServer)) {
$dhcpIp = if (-not [string]::IsNullOrWhiteSpace($activeNic.PrimaryV4)) { $activeNic.PrimaryV4 } else { "Auto" }
$global:lblCurrentDNS.Text = "Current DNS: Default (DHCP)`r`nActive IP  : $dhcpIp [$($activeNic.InterfaceAlias)]"
$global:lblCurrentDNS.AccessibleDescription = "[ACTIVE DNS] Adapter: $($activeNic.InterfaceName) ($($activeNic.InterfaceAlias))`r`nMode: Automatic DHCP | IPv4: $(($activeNic.DnsV4 -join ', '))`r`nIPv6: $(if($activeNic.DnsV6.Count -gt 0){ $activeNic.DnsV6 -join ', ' }else{ 'None' })"
$global:lblCurrentDNS.ForeColor = [System.Drawing.Color]::LightSkyBlue
return
}
$shortProv  = ($activeNic.ProviderName -replace '\s*\([^)]*\)$', '')
$stackBadge = if (-not [string]::IsNullOrWhiteSpace($activeNic.StaticNameServerV6)) { "IPv4+v6" } else { "IPv4" }
$dohShort   = if ($activeNic.IsDohActive) { "[DoH]" } else { "[Plain]" }
$dohFull    = if ($activeNic.IsDohActive) { "Native DoH Encrypted" } else { "Plaintext UDP/53" }
$global:lblCurrentDNS.Text = "Current DNS: $shortProv $dohShort`r`nActive IP  : $($activeNic.PrimaryV4) ($stackBadge)"
$global:lblCurrentDNS.AccessibleDescription = "[ACTIVE DNS] $($activeNic.ProviderName) | $dohFull`r`nAdapter: $($activeNic.InterfaceName) ($($activeNic.InterfaceAlias))`r`nIPv4: $(($activeNic.DnsV4 -join ', ')) | IPv6: $(if($activeNic.DnsV6.Count -gt 0){ $activeNic.DnsV6 -join ', ' }else{ 'None' })"
$global:lblCurrentDNS.ForeColor = if ($activeNic.IsDohActive) { [System.Drawing.Color]::LightGreen } else { [System.Drawing.Color]::LightSkyBlue }
} catch {
$global:lblCurrentDNS.Text = "Current DNS: Unknown"
}
}
$global:UltixColors = @{
Standard  = @(55, 58, 64)
Inspector = @(45, 85, 125)
Danger    = @(135, 50, 50)
Audit     = @(72, 76, 82)
Add       = @(45, 95, 60)
TabBg     = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
}
$global:UltixTypography = @{
UiFamily        = "Segoe UI Semibold"
TextFamily      = "Segoe UI"
MonoFamily      = "Consolas"
ScaleOffset     = 0.0
TabHeaderSize   = 9.0
FooterBtnSize   = 9.25
MainBtnSize     = 9.75
CompactBtnSize  = 9.25
ToolbarBtnSize  = 9.5
ModalActionSize = 9.75
SectionHdrSize  = 9.5
ModalDescSize   = 10.5
GridTextSize    = 10.25
}
$global:UltixFontCache = @{}
try {
$savedScale = (Get-ItemProperty -LiteralPath "HKCU:\Software\WinUltix" -Name "FontScaleOffset" -ErrorAction SilentlyContinue).FontScaleOffset
if ($null -ne $savedScale) {
$parsedScale = [double]::Parse([string]$savedScale, [System.Globalization.CultureInfo]::InvariantCulture)
$global:UltixTypography.ScaleOffset = [math]::Max(-1.0, [math]::Min(1.5, [math]::Round($parsedScale * 2.0) / 2.0))
}
} catch { }
function Get-UltixFont {
param(
[ValidateSet("TabHeader", "MainButton", "CompactButton", "IconButton", "FooterButton", "ToolbarButton", "ModalAction", "SectionHeader", "ModalDesc", "GridText", "GridMono")]
[string]$Role = "MainButton",
[double]$CustomSize = 0.0
)
$t = $global:UltixTypography
$offset     = [double]$t.ScaleOffset
$halfOffset = [math]::Round(($offset * 0.5) * 4.0) / 4.0
$family = $t.UiFamily
$size   = 9.5
$style  = [System.Drawing.FontStyle]::Regular
switch ($Role) {
"TabHeader"     { $family = $t.UiFamily;   $size = $t.TabHeaderSize;                                     $style = [System.Drawing.FontStyle]::Regular }
"FooterButton"  { $family = $t.UiFamily;   $size = $t.FooterBtnSize;                                     $style = [System.Drawing.FontStyle]::Regular }
"MainButton"    { $family = $t.UiFamily;   $size = $t.MainBtnSize + $offset;                             $style = [System.Drawing.FontStyle]::Regular }
"CompactButton" { $family = $t.UiFamily;   $size = [math]::Min(9.75, $t.CompactBtnSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Regular }
"IconButton"    { $family = $t.TextFamily; $size = 10.0 + $halfOffset;                                   $style = [System.Drawing.FontStyle]::Bold    }
"ToolbarButton" { $family = $t.UiFamily;   $size = [math]::Min(10.0, $t.ToolbarBtnSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Regular }
"ModalAction"   { $family = $t.TextFamily; $size = [math]::Min(10.25, $t.ModalActionSize + $halfOffset); $style = [System.Drawing.FontStyle]::Bold    }
"SectionHeader" { $family = $t.TextFamily; $size = [math]::Min(10.0, $t.SectionHdrSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Bold    }
"ModalDesc"     { $family = $t.TextFamily; $size = [math]::Min(11.0, $t.ModalDescSize + $halfOffset);    $style = [System.Drawing.FontStyle]::Regular }
"GridText"      { $family = $t.TextFamily; $size = $t.GridTextSize + $offset;                            $style = [System.Drawing.FontStyle]::Regular }
"GridMono"      { $family = $t.MonoFamily; $size = $t.GridTextSize + $offset;                            $style = [System.Drawing.FontStyle]::Regular }
}
if ($CustomSize -gt 0.0) {
$size = [math]::Round($CustomSize * 4.0) / 4.0
}
$cacheKey = "$family|$([int]$style)|$size"
if ($global:UltixFontCache.ContainsKey($cacheKey)) {
return $global:UltixFontCache[$cacheKey]
}
if ($family -eq "Segoe UI Semibold" -and $style -eq [System.Drawing.FontStyle]::Regular) {
try {
$fontObj = New-Object System.Drawing.Font("Segoe UI Semibold", [float]$size, [System.Drawing.FontStyle]::Regular)
} catch {
$fontObj = New-Object System.Drawing.Font("Segoe UI", [float]$size, [System.Drawing.FontStyle]::Bold)
}
} else {
$fontObj = New-Object System.Drawing.Font($family, [float]$size, $style)
}
$global:UltixFontCache[$cacheKey] = $fontObj
return $fontObj
}
function Get-UltixFittedFont {
param(
[Parameter(Mandatory=$true)][System.Windows.Forms.Control]$Control,
[string]$Role = ""
)
if ([string]::IsNullOrWhiteSpace($Role)) {
$Role = if (-not [string]::IsNullOrWhiteSpace($Control.AccessibleName)) { $Control.AccessibleName } else { "MainButton" }
}
$baseFont = Get-UltixFont -Role $Role
if (-not ($Control -is [System.Windows.Forms.Button]) -or [string]::IsNullOrWhiteSpace($Control.Text) -or $Role -eq "IconButton" -or $Control.Width -le 45) {
return $baseFont
}
$maxWidth  = [math]::Max(20, $Control.Width - 22)
$maxHeight = [math]::Max(12, $Control.Height - 8)
$isTallMultiLine = ($Control.Height -ge 55)
$curSize           = [double]$baseFont.SizeInPoints
$minSingleLineSize = 8.0
$minFallbackSize   = 7.25
if ($isTallMultiLine) {
while ($curSize -ge $minFallbackSize) {
$candFont = Get-UltixFont -Role $Role -CustomSize $curSize
$wordsFit = $true
foreach ($word in ($Control.Text -split '\s+')) {
if ([string]::IsNullOrEmpty($word)) { continue }
$wSz = [System.Windows.Forms.TextRenderer]::MeasureText($word, $candFont, [System.Drawing.Size]::new(2000, 2000), [System.Windows.Forms.TextFormatFlags]::SingleLine)
if ($wSz.Width -gt $maxWidth) {
$wordsFit = $false
break
}
}
if ($wordsFit) {
$wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak -bor [System.Windows.Forms.TextFormatFlags]::TextBoxControl
$wrapSz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new($maxWidth, 2000), $wrapFlags)
if ($wrapSz.Height -le ($Control.Height - 12)) {
return $candFont
}
}
$curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
}
return (Get-UltixFont -Role $Role -CustomSize $minFallbackSize)
}
while ($curSize -ge $minSingleLineSize) {
$candFont = Get-UltixFont -Role $Role -CustomSize $curSize
$sz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new(2000, 2000), [System.Windows.Forms.TextFormatFlags]::SingleLine)
if ($sz.Width -le $maxWidth -and $sz.Height -le $maxHeight) {
return $candFont
}
$curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
}
while ($curSize -ge $minFallbackSize) {
$candFont = Get-UltixFont -Role $Role -CustomSize $curSize
$wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak -bor [System.Windows.Forms.TextFormatFlags]::TextBoxControl
$wrapSz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new($maxWidth, 2000), $wrapFlags)
if ($wrapSz.Height -le ($Control.Height - 10)) {
return $candFont
}
$curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
}
return (Get-UltixFont -Role $Role -CustomSize $minFallbackSize)
}
function Set-UltixFontScale {
param([double]$Delta = 0.0)
$cur = [double]$global:UltixTypography.ScaleOffset
$newOffset = [math]::Max(-1.0, [math]::Min(1.5, [math]::Round(($cur + $Delta) * 2.0) / 2.0))
$global:UltixTypography.ScaleOffset = $newOffset
try {
if (-not (Test-Path -LiteralPath "HKCU:\Software\WinUltix")) { New-Item -Path "HKCU:\Software\WinUltix" -Force | Out-Null }
Set-ItemProperty -LiteralPath "HKCU:\Software\WinUltix" -Name "FontScaleOffset" -Value ($newOffset.ToString([System.Globalization.CultureInfo]::InvariantCulture)) -Type String -Force -ErrorAction SilentlyContinue
} catch { }
if ($null -ne $global:form -and -not $global:form.IsDisposed) {
$global:form.SuspendLayout()
try {
if ($null -ne $global:tabControl -and -not $global:tabControl.IsDisposed) {
foreach ($tab in $global:tabControl.TabPages) {
foreach ($c in $tab.Controls) {
if (-not [string]::IsNullOrWhiteSpace($c.AccessibleName)) {
$c.Font = Get-UltixFittedFont -Control $c -Role $c.AccessibleName
}
}
}
}
if ($null -ne $global:btnFontDec -and -not $global:btnFontDec.IsDisposed) {
$global:btnFontDec.Enabled = ($newOffset -gt -1.0)
}
if ($null -ne $global:btnFontInc -and -not $global:btnFontInc.IsDisposed) {
$global:btnFontInc.Enabled = ($newOffset -lt 1.5)
}
} finally {
$global:form.ResumeLayout($true)
}
}
$sign = if ($newOffset -gt 0) { "+$newOffset" } else { "$newOffset" }
Show-Description "UI Font Scale: $sign pt (Bounds: -1.0 pt Min to +1.5 pt Max | Main Buttons: $($global:UltixTypography.MainBtnSize + $newOffset) pt)."
}
function New-UltixButton {
param(
[Parameter(Mandatory=$true)][string]$Text,
[Parameter(Mandatory=$true)][int]$X,
[Parameter(Mandatory=$true)][int]$Y,
[int]$Width = 370,
[int]$Height = 40,
[int[]]$RGB = @(55, 58, 64),
[System.Drawing.Color]$ForeColor = [System.Drawing.Color]::White,
[System.Drawing.Font]$Font = $null,
[string]$Description = "",
[scriptblock]$OnClick = $null,
[System.Windows.Forms.Control]$Parent = $null
)
$btn = New-Object System.Windows.Forms.Button
$btn.Text = $Text
$btn.Location = New-Object System.Drawing.Point($X, $Y)
$btn.Size = New-Object System.Drawing.Size($Width, $Height)
$btn.BackColor = [System.Drawing.Color]::FromArgb(255, $RGB[0], $RGB[1], $RGB[2])
$btn.ForeColor = $ForeColor
$btn.FlatStyle = "Flat"
$btn.UseMnemonic = $false
if ($null -ne $Font) {
$btn.Font = $Font
} else {
if ($Parent -is [System.Windows.Forms.Form]) {
if ($Height -le 30) {
$btn.AccessibleName = "ToolbarButton"
} else {
$btn.AccessibleName = "ModalAction"
}
} elseif ($Width -le 45) {
$btn.AccessibleName = "IconButton"
} elseif ($Width -le 245) {
$btn.AccessibleName = "CompactButton"
} else {
$btn.AccessibleName = "MainButton"
}
$btn.Font = Get-UltixFittedFont -Control $btn -Role $btn.AccessibleName
$btn.Add_TextChanged({
if (-not [string]::IsNullOrWhiteSpace($this.AccessibleName)) {
$this.Font = Get-UltixFittedFont -Control $this -Role $this.AccessibleName
}
})
}
if (-not [string]::IsNullOrWhiteSpace($Description)) {
$btn.AccessibleDescription = $Description
$btn.Add_MouseEnter({ Show-Description $this.AccessibleDescription })
$btn.Add_MouseLeave({ Restore-Log })
}
if ($null -ne $OnClick) {
$btn.Add_Click($OnClick)
}
if ($null -ne $Parent) {
$Parent.Controls.Add($btn)
}
return $btn
}
function New-UltixActionRow {
param(
[Parameter(Mandatory=$true)][string]$Text,
[Parameter(Mandatory=$true)][int]$Y,
[int[]]$MainRGB = @(55, 58, 64),
[int[]]$AuditRGB = @(72, 76, 82),
[string]$Description = "",
[string]$AuditDescription = "",
[scriptblock]$OnClick = $null,
[scriptblock]$OnAudit = $null,
[System.Windows.Forms.Control]$Parent = $null
)
$btnMain = New-UltixButton -Text $Text -X 15 -Y $Y -Width 320 -Height 40 -RGB $MainRGB -Description $Description -OnClick $OnClick -Parent $Parent
$btnAudit = New-UltixButton -Text "?" -X 345 -Y $Y -Width 40 -Height 40 -RGB $AuditRGB -Description $AuditDescription -OnClick $OnAudit -Parent $Parent
return [PSCustomObject]@{
MainButton  = $btnMain
AuditButton = $btnAudit
Controls    = [System.Windows.Forms.Control[]]@($btnMain, $btnAudit)
}
}
function Show-ActionModal {
param (
[Parameter(Mandatory=$true)][string]$Title,
[Parameter(Mandatory=$true)][string]$Description,
[Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$AuditResults,
[switch]$EnableRevert
)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title
$modal.Size = New-Object System.Drawing.Size(840, 695)
$modal.MinimumSize = New-Object System.Drawing.Size(840, 540)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "Sizable"
$modal.KeyPreview = $true
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = $Description
$lblDesc.UseMnemonic = $false
$lblDesc.Location = New-Object System.Drawing.Point(15, 10)
$lblDesc.Size = New-Object System.Drawing.Size(795, 38)
$lblDesc.Font = Get-UltixFont -Role "ModalDesc"
$lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
$lblDesc.Anchor = 'Top, Left, Right'
$hasValidItems = ($null -ne $AuditResults -and $AuditResults.Count -gt 0)
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntSearchLbl = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fntSearchTxt = New-Object System.Drawing.Font("Segoe UI", 10.0)
$fntCountLbl  = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
$fntDetailTxt = New-Object System.Drawing.Font("Consolas", 9.0)
$localFonts.AddRange([System.Drawing.Font[]]@($fntSearchLbl, $fntSearchTxt, $fntCountLbl, $fntDetailTxt))
$lblSearch = New-Object System.Windows.Forms.Label
$lblSearch.Text = "Filter:"
$lblSearch.UseMnemonic = $false
$lblSearch.Location = New-Object System.Drawing.Point(15, 54)
$lblSearch.Size = New-Object System.Drawing.Size(48, 22)
$lblSearch.Font = $fntSearchLbl
$lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue
$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Location = New-Object System.Drawing.Point(65, 51)
$txtSearch.Size = New-Object System.Drawing.Size(270, 26)
$txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
$txtSearch.ForeColor = [System.Drawing.Color]::White
$txtSearch.BorderStyle = "FixedSingle"
$txtSearch.Font = $fntSearchTxt
$txtSearch.Enabled = $hasValidItems
$btnClearFilter = New-Object System.Windows.Forms.Button
$btnClearFilter.Text = "X"
$btnClearFilter.UseMnemonic = $false
$btnClearFilter.Location = New-Object System.Drawing.Point(340, 51)
$btnClearFilter.Size = New-Object System.Drawing.Size(28, 25)
$btnClearFilter.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
$btnClearFilter.ForeColor = [System.Drawing.Color]::LightGray
$btnClearFilter.FlatStyle = "Flat"
$btnClearFilter.Font = Get-UltixFont -Role "IconButton" -CustomSize 8.5
$btnClearFilter.Enabled = $hasValidItems
$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Location = New-Object System.Drawing.Point(380, 54)
$lblCount.Size = New-Object System.Drawing.Size(430, 22)
$lblCount.Font = $fntCountLbl
$lblCount.ForeColor = [System.Drawing.Color]::LightGray
$lblCount.TextAlign = "MiddleRight"
$lblCount.Anchor = 'Top, Right'
$btnSelDet = New-Object System.Windows.Forms.Button
$btnSelDet.Text = "Select Detected"
$btnSelDet.UseMnemonic = $false
$btnSelDet.Location = New-Object System.Drawing.Point(15, 85)
$btnSelDet.Size = New-Object System.Drawing.Size(142, 28)
$btnSelDet.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnSelDet.ForeColor = [System.Drawing.Color]::White
$btnSelDet.FlatStyle = "Flat"
$btnSelDet.Font = Get-UltixFittedFont -Control $btnSelDet -Role "ToolbarButton"
$btnSelDet.Enabled = $hasValidItems
$nextX = 164
$btnSelOpt = $null
if ($EnableRevert) {
$btnSelOpt = New-Object System.Windows.Forms.Button
$btnSelOpt.Text = "Select Optimized"
$btnSelOpt.UseMnemonic = $false
$btnSelOpt.Location = New-Object System.Drawing.Point($nextX, 85)
$btnSelOpt.Size = New-Object System.Drawing.Size(148, 28)
$btnSelOpt.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
$btnSelOpt.ForeColor = [System.Drawing.Color]::White
$btnSelOpt.FlatStyle = "Flat"
$btnSelOpt.Font = Get-UltixFittedFont -Control $btnSelOpt -Role "ToolbarButton"
$btnSelOpt.Enabled = $hasValidItems
$nextX += 155
}
$btnSelAll = New-Object System.Windows.Forms.Button
$btnSelAll.Text = "Select All"
$btnSelAll.UseMnemonic = $false
$btnSelAll.Location = New-Object System.Drawing.Point($nextX, 85)
$btnSelAll.Size = New-Object System.Drawing.Size(124, 28)
$btnSelAll.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelAll.ForeColor = [System.Drawing.Color]::White
$btnSelAll.FlatStyle = "Flat"
$btnSelAll.Font = Get-UltixFittedFont -Control $btnSelAll -Role "ToolbarButton"
$btnSelAll.Enabled = $hasValidItems
$nextX += 131
$btnSelNone = New-Object System.Windows.Forms.Button
$btnSelNone.Text = "Deselect All"
$btnSelNone.UseMnemonic = $false
$btnSelNone.Location = New-Object System.Drawing.Point($nextX, 85)
$btnSelNone.Size = New-Object System.Drawing.Size(118, 28)
$btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelNone.ForeColor = [System.Drawing.Color]::White
$btnSelNone.FlatStyle = "Flat"
$btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
$btnSelNone.Enabled = $hasValidItems
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 120)
$listView.Size = New-Object System.Drawing.Size(795, 452)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listView.BorderStyle = "FixedSingle"
$listView.Font = Get-UltixFont -Role "GridText"
$listView.View = [System.Windows.Forms.View]::Details
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $false
$listView.ShowItemToolTips = $true
$listView.Anchor = 'Top, Bottom, Left, Right'
Enable-UltixDoubleBuffer -Control $listView
$sorter = New-Object WinUltix.ListViewColumnSorter
$listView.ListViewItemSorter = $sorter
[void]$listView.Columns.Add("Status", 136)
[void]$listView.Columns.Add("Setting / Target", 632)
$listView.Add_Resize({
if ($listView.Columns.Count -ge 2) {
$listView.Columns[1].Width = [math]::Max(260, $listView.ClientSize.Width - $listView.Columns[0].Width - 4)
}
}.GetNewClosure())
$txtDetail = New-Object System.Windows.Forms.TextBox
$txtDetail.Location = New-Object System.Drawing.Point(15, 578)
$txtDetail.Size = New-Object System.Drawing.Size(795, 24)
$txtDetail.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$txtDetail.ForeColor = [System.Drawing.Color]::FromArgb(255, 185, 205, 225)
$txtDetail.BorderStyle = "FixedSingle"
$txtDetail.ReadOnly = $true
$txtDetail.Font = $fntDetailTxt
$txtDetail.Text = "Tip: Ctrl+F to filter, click column headers to sort, Ctrl+C to copy selected item."
$txtDetail.Anchor = 'Bottom, Left, Right'
$bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$bgOpt  = [System.Drawing.Color]::FromArgb(255, 44, 39, 25)
$fgBadgeDet = [System.Drawing.Color]::LightSkyBlue
$fgBadgeOpt = [System.Drawing.Color]::Gold
$fgBadgeOk  = [System.Drawing.Color]::LightGreen
$fgTextDet = [System.Drawing.Color]::FromArgb(255, 238, 242, 248)
$fgTextOpt = [System.Drawing.Color]::FromArgb(255, 252, 232, 175)
$fgTextOk  = [System.Drawing.Color]::FromArgb(255, 158, 170, 182)
$indexedData = [System.Collections.Generic.List[PSCustomObject]]::new()
$checkedIds  = [System.Collections.Generic.HashSet[int]]::new()
$syncGuard   = @{ SuppressEvents = $false }
if ($hasValidItems) {
for ($i = 0; $i -lt $AuditResults.Count; $i++) {
$item = $AuditResults[$i]
$isOptIn = (
($item.PSObject.Properties.Match("OptIn").Count -gt 0 -and [bool]$item.OptIn) -or
($null -ne $item.ActionData -and $item.ActionData -is [hashtable] -and $item.ActionData.OptIn -eq $true)
)
$statusKind = if ($item.IsDetected) {
if ($isOptIn) { "Optional" } else { "Detected" }
} else {
"Optimized"
}
$statusText = switch ($statusKind) {
"Detected"  { "[ DETECTED ]" }
"Optional"  { "[ OPTIONAL ]" }
default     { "[ OPTIMIZED ]" }
}
$indexedData.Add([PSCustomObject]@{
RowId      = $i
Item       = $item
StatusKind = $statusKind
StatusText = $statusText
Label      = [string]$item.UIDisplayName
})
if ($statusKind -eq "Detected") {
[void]$checkedIds.Add($i)
}
}
}
$updateCounter = ({
$lblCount.Text = "Selected: $($checkedIds.Count) / $($indexedData.Count) (Showing: $($listView.Items.Count))"
}.GetNewClosure())
$applyRowShading = ({
for ($r = 0; $r -lt $listView.Items.Count; $r++) {
$it = $listView.Items[$r]
if ($null -eq $it.Tag) { continue }
$entry = $indexedData[[int]$it.Tag]
$rowBg = if ($entry.StatusKind -eq "Optional") {
$bgOpt
} elseif (($r % 2) -eq 0) {
$bgEven
} else {
$bgOdd
}
$it.BackColor = $rowBg
foreach ($sub in $it.SubItems) { $sub.BackColor = $rowBg }
}
}.GetNewClosure())
$populateList = ({
param([string]$FilterText = "")
$syncGuard.SuppressEvents = $true
$listView.BeginUpdate()
$listView.ListViewItemSorter = $null
$listView.Items.Clear()
if (-not $hasValidItems) {
$emptyItem = New-Object System.Windows.Forms.ListViewItem("[ INFO ]")
[void]$emptyItem.SubItems.Add("No actionable items returned from audit scanner.")
$emptyItem.ForeColor = [System.Drawing.Color]::DarkGray
[void]$listView.Items.Add($emptyItem)
$listView.Enabled = $false
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
$lblCount.Text = "Selected: 0 / 0"
return
}
$cleanFilter = $FilterText.Trim()
$btnSelAll.Text = if ($cleanFilter.Length -gt 0) { "Select Visible" } else { "Select All" }
$visIdx = 0
foreach ($entry in $indexedData) {
if ($cleanFilter.Length -gt 0) {
$hitLabel  = ($entry.Label.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
$hitStatus = ($entry.StatusText.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
if (-not $hitLabel -and -not $hitStatus) { continue }
}
$lvItem = New-Object System.Windows.Forms.ListViewItem($entry.StatusText)
$lvItem.UseItemStyleForSubItems = $false
$subLabel = $lvItem.SubItems.Add($entry.Label)
$lvItem.Tag = $entry.RowId
$lvItem.ToolTipText = "$($entry.StatusText) $($entry.Label)"
$lvItem.Checked = $checkedIds.Contains($entry.RowId)
$rowBg = if ($entry.StatusKind -eq "Optional") {
$bgOpt
} elseif (($visIdx % 2) -eq 0) {
$bgEven
} else {
$bgOdd
}
$lvItem.BackColor   = $rowBg
$subLabel.BackColor = $rowBg
switch ($entry.StatusKind) {
"Detected"  { $lvItem.ForeColor = $fgBadgeDet; $subLabel.ForeColor = $fgTextDet }
"Optional"  { $lvItem.ForeColor = $fgBadgeOpt; $subLabel.ForeColor = $fgTextOpt }
default     { $lvItem.ForeColor = $fgBadgeOk;  $subLabel.ForeColor = $fgTextOk  }
}
[void]$listView.Items.Add($lvItem)
$visIdx++
}
$listView.ListViewItemSorter = $sorter
if ($sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
& $applyRowShading
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
$listView.Add_ItemChecked({
param($src, $e)
if ($syncGuard.SuppressEvents -or $null -eq $e.Item.Tag) { return }
$rowId = [int]$e.Item.Tag
if ($e.Item.Checked) {
[void]$checkedIds.Add($rowId)
} else {
[void]$checkedIds.Remove($rowId)
}
& $updateCounter
}.GetNewClosure())
$listView.Add_SelectedIndexChanged({
if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
$entry = $indexedData[[int]$listView.SelectedItems[0].Tag]
$txtDetail.Text = "$($entry.StatusText) $($entry.Label)"
}
}.GetNewClosure())
$listView.Add_ColumnClick({
param($src, $e)
$listView.BeginUpdate()
if ($e.Column -eq $sorter.ColumnToSort) {
$sorter.OrderOfSort = if ($sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending) {
[System.Windows.Forms.SortOrder]::Descending
} else {
[System.Windows.Forms.SortOrder]::Ascending
}
} else {
$sorter.ColumnToSort = $e.Column
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
}
$listView.Sort()
& $applyRowShading
$listView.EndUpdate()
}.GetNewClosure())
$txtSearch.Add_TextChanged({ & $populateList $txtSearch.Text }.GetNewClosure())
$txtSearch.Add_KeyDown({
param($src, $e)
if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
$e.SuppressKeyPress = $true
[void]$listView.Focus()
}
}.GetNewClosure())
$btnClearFilter.Add_Click({
$txtSearch.Text = ""
[void]$txtSearch.Focus()
}.GetNewClosure())
$btnSelAll.Add_Click({
$syncGuard.SuppressEvents = $true
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) {
if ($null -eq $lvItem.Tag) { continue }
$lvItem.Checked = $true
[void]$checkedIds.Add([int]$lvItem.Tag)
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
$btnSelNone.Add_Click({
$syncGuard.SuppressEvents = $true
$checkedIds.Clear()
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) { $lvItem.Checked = $false }
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
$btnSelDet.Add_Click({
$syncGuard.SuppressEvents = $true
$checkedIds.Clear()
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) {
if ($null -eq $lvItem.Tag) { continue }
$rowId = [int]$lvItem.Tag
$isDet = ($indexedData[$rowId].StatusKind -eq "Detected")
$lvItem.Checked = $isDet
if ($isDet) { [void]$checkedIds.Add($rowId) }
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
if ($null -ne $btnSelOpt) {
$btnSelOpt.Add_Click({
$syncGuard.SuppressEvents = $true
$checkedIds.Clear()
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) {
if ($null -eq $lvItem.Tag) { continue }
$rowId = [int]$lvItem.Tag
$isOpt = ($indexedData[$rowId].StatusKind -eq "Optimized")
$lvItem.Checked = $isOpt
if ($isOpt) { [void]$checkedIds.Add($rowId) }
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
}
$modal.Add_KeyDown({
param($src, $e)
if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
if ($txtSearch.Enabled) {
[void]$txtSearch.Focus()
$txtSearch.SelectAll()
}
$e.SuppressKeyPress = $true
} elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
if ($listView.Focused -and $listView.SelectedItems.Count -gt 0) {
$lines = [System.Collections.Generic.List[string]]::new()
foreach ($sel in $listView.SelectedItems) {
if ($null -ne $sel.Tag) {
$en = $indexedData[[int]$sel.Tag]
$lines.Add("$($en.StatusText) $($en.Label)")
}
}
if ($lines.Count -gt 0) {
try { [System.Windows.Forms.Clipboard]::SetText($lines -join "`r`n") } catch { }
$e.SuppressKeyPress = $true
}
}
}
}.GetNewClosure())
& $populateList ""
$btnApply = New-Object System.Windows.Forms.Button
$btnApply.Text = "Execute Selected"
$btnApply.UseMnemonic = $false
$btnApply.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
$btnApply.ForeColor = [System.Drawing.Color]::White
$btnApply.FlatStyle = "Flat"
$btnApply.DialogResult = "OK"
$btnApply.Enabled = $hasValidItems
$btnApply.Anchor = 'Bottom, Left'
$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "Cancel"
$btnCancel.UseMnemonic = $false
$btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
$btnCancel.ForeColor = [System.Drawing.Color]::White
$btnCancel.FlatStyle = "Flat"
$btnCancel.DialogResult = "Cancel"
$btnCancel.Anchor = 'Bottom, Right'
$baseControls = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
foreach ($c in @($lblDesc, $lblSearch, $txtSearch, $btnClearFilter, $lblCount, $btnSelDet, $btnSelAll, $btnSelNone, $listView, $txtDetail)) {
$baseControls.Add($c)
}
if ($null -ne $btnSelOpt) { $baseControls.Add($btnSelOpt) }
if ($EnableRevert) {
$btnApply.Location = New-Object System.Drawing.Point(15, 610)
$btnApply.Size = New-Object System.Drawing.Size(256, 36)
$btnApply.Font = Get-UltixFittedFont -Control $btnApply -Role "ModalAction"
$btnRevert = New-Object System.Windows.Forms.Button
$btnRevert.Text = "Revert Selected"
$btnRevert.UseMnemonic = $false
$btnRevert.Location = New-Object System.Drawing.Point(284, 610)
$btnRevert.Size = New-Object System.Drawing.Size(256, 36)
$btnRevert.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnRevert.ForeColor = [System.Drawing.Color]::White
$btnRevert.FlatStyle = "Flat"
$btnRevert.Font = Get-UltixFittedFont -Control $btnRevert -Role "ModalAction"
$btnRevert.DialogResult = "Yes"
$btnRevert.Enabled = $hasValidItems
$btnRevert.Anchor = 'Bottom, Left'
$btnCancel.Location = New-Object System.Drawing.Point(554, 610)
$btnCancel.Size = New-Object System.Drawing.Size(256, 36)
$btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
$baseControls.Add($btnApply)
$baseControls.Add($btnRevert)
$baseControls.Add($btnCancel)
} else {
$btnApply.Location = New-Object System.Drawing.Point(15, 610)
$btnApply.Size = New-Object System.Drawing.Size(388, 36)
$btnApply.Font = Get-UltixFittedFont -Control $btnApply -Role "ModalAction"
$btnCancel.Location = New-Object System.Drawing.Point(422, 610)
$btnCancel.Size = New-Object System.Drawing.Size(388, 36)
$btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
$baseControls.Add($btnApply)
$baseControls.Add($btnCancel)
}
$modal.Controls.AddRange($baseControls.ToArray())
$modal.CancelButton = $btnCancel
try {
$useOwner = ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired)
$result   = if ($useOwner) { $modal.ShowDialog($global:form) } else { $modal.ShowDialog() }
if ($hasValidItems -and ($result -eq "OK" -or $result -eq "Yes")) {
$selectedItems = [System.Collections.Generic.List[object]]::new()
foreach ($entry in $indexedData) {
if ($checkedIds.Contains($entry.RowId)) {
$selectedItems.Add($entry.Item)
}
}
if ($selectedItems.Count -eq 0 -and $AuditResults.Count -eq 1) {
$selectedItems.Add($AuditResults[0])
}
$actionData = if ($result -eq "OK") { "Apply" } else { "Revert" }
return [PSCustomObject]@{ Action = $actionData; Items = @($selectedItems) }
}
return $null
} finally {
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
function Show-UltixGridModal {
param(
[Parameter(Mandatory=$true)][string]$Title,
[Parameter(Mandatory=$true)][string]$Description,
[Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$Data,
[Parameter(Mandatory=$true)][array]$Columns,
[string]$PrimaryButtonText = "Remove Selected",
[string]$SecondaryButtonText = "",
[switch]$SecondaryAlwaysEnabled
)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title
$modal.Size = New-Object System.Drawing.Size(980, 715)
$modal.MinimumSize = New-Object System.Drawing.Size(980, 590)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "Sizable"
$modal.KeyPreview = $true
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = $Description
$lblDesc.UseMnemonic = $false
$lblDesc.Location = New-Object System.Drawing.Point(15, 10)
$lblDesc.Size = New-Object System.Drawing.Size(935, 38)
$lblDesc.Font = Get-UltixFont -Role "ModalDesc"
$lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
$lblDesc.Anchor = 'Top, Left, Right'
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntSearchLbl = New-Object System.Drawing.Font("Segoe UI", 10.0, [System.Drawing.FontStyle]::Bold)
$fntSearchTxt = New-Object System.Drawing.Font("Segoe UI", 10.5)
$fntCountLbl  = New-Object System.Drawing.Font("Consolas", 10.0, [System.Drawing.FontStyle]::Bold)
$fntDetailTxt = New-Object System.Drawing.Font("Consolas", 8.75)
$localFonts.AddRange([System.Drawing.Font[]]@($fntSearchLbl, $fntSearchTxt, $fntCountLbl, $fntDetailTxt))
$lblSearch = New-Object System.Windows.Forms.Label
$lblSearch.Text = "Filter:"
$lblSearch.Location = New-Object System.Drawing.Point(15, 55)
$lblSearch.Size = New-Object System.Drawing.Size(52, 22)
$lblSearch.Font = $fntSearchLbl
$lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue
$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Location = New-Object System.Drawing.Point(68, 52)
$txtSearch.Size = New-Object System.Drawing.Size(265, 26)
$txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
$txtSearch.ForeColor = [System.Drawing.Color]::White
$txtSearch.BorderStyle = "FixedSingle"
$txtSearch.Font = $fntSearchTxt
$btnSelVis = New-Object System.Windows.Forms.Button
$btnSelVis.Text = "Select Visible"
$btnSelVis.UseMnemonic = $false
$btnSelVis.Location = New-Object System.Drawing.Point(343, 50)
$btnSelVis.Size = New-Object System.Drawing.Size(124, 30)
$btnSelVis.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelVis.ForeColor = [System.Drawing.Color]::White
$btnSelVis.FlatStyle = "Flat"
$btnSelVis.Font = Get-UltixFittedFont -Control $btnSelVis -Role "ToolbarButton"
$btnSelNone = New-Object System.Windows.Forms.Button
$btnSelNone.Text = "Deselect All"
$btnSelNone.UseMnemonic = $false
$btnSelNone.Location = New-Object System.Drawing.Point(475, 50)
$btnSelNone.Size = New-Object System.Drawing.Size(124, 30)
$btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelNone.ForeColor = [System.Drawing.Color]::White
$btnSelNone.FlatStyle = "Flat"
$btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Location = New-Object System.Drawing.Point(605, 55)
$lblCount.Size = New-Object System.Drawing.Size(340, 22)
$lblCount.Font = $fntCountLbl
$lblCount.ForeColor = [System.Drawing.Color]::LightGray
$lblCount.TextAlign = "MiddleRight"
$lblCount.Anchor = 'Top, Right'
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 88)
$listView.Size = New-Object System.Drawing.Size(935, 440)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listView.BorderStyle = "FixedSingle"
$listView.Font = Get-UltixFont -Role "GridText"
$listView.View = [System.Windows.Forms.View]::Details
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $false
$listView.Anchor = 'Top, Bottom, Left, Right'
Enable-UltixDoubleBuffer -Control $listView
$sorter = New-Object WinUltix.ListViewColumnSorter
$listView.ListViewItemSorter = $sorter
$totalColWidth = 0
for ($cIdx = 0; $cIdx -lt $Columns.Count; $cIdx++) {
$colW = [int]$Columns[$cIdx].Width
if ($cIdx -eq ($Columns.Count - 1) -and ($totalColWidth + $colW) -lt 905) {
$colW = 905 - $totalColWidth
}
$totalColWidth += $colW
[void]$listView.Columns.Add($Columns[$cIdx].Header, $colW)
}
$bgEven    = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd     = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$bgLocked  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)
$bgGhost   = [System.Drawing.Color]::FromArgb(255, 48, 38, 20)
$fgNormal  = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$fgLocked  = [System.Drawing.Color]::FromArgb(255, 255, 155, 155)
$fgGhost   = [System.Drawing.Color]::FromArgb(255, 255, 210, 90)
$fgStopped = [System.Drawing.Color]::FromArgb(255, 170, 188, 208)
$fgMuted   = [System.Drawing.Color]::FromArgb(255, 125, 134, 145)
$indexedData = [System.Collections.Generic.List[PSCustomObject]]::new()
for ($i = 0; $i -lt $Data.Count; $i++) {
$indexedData.Add([PSCustomObject]@{
RowId = $i
Item  = $Data[$i]
})
}
$checkedIds = [System.Collections.Generic.HashSet[int]]::new()
$syncGuard  = @{ SuppressEvents = $false }
$updateCounter = ({
$lblCount.Text = "Selected: $($checkedIds.Count) / $($indexedData.Count) (Showing: $($listView.Items.Count))"
}.GetNewClosure())
$applyRowShading = ({
for ($r = 0; $r -lt $listView.Items.Count; $r++) {
$it = $listView.Items[$r]
$rowObj = $indexedData[[int]$it.Tag].Item
$isLockedRow = ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked)
$isGhostRow  = ($rowObj.PSObject.Properties.Match("Category").Count -gt 0 -and [string]$rowObj.Category -match "GHOST")
if ($isLockedRow) {
$it.BackColor = $bgLocked
} elseif ($isGhostRow) {
$it.BackColor = $bgGhost
} else {
$it.BackColor = if (($r % 2) -eq 0) { $bgEven } else { $bgOdd }
}
}
}.GetNewClosure())
$populateList = ({
param([string]$FilterText = "")
$syncGuard.SuppressEvents = $true
$listView.BeginUpdate()
$listView.ListViewItemSorter = $null
$listView.Items.Clear()
$cleanFilter = $FilterText.Trim()
$visIdx = 0
foreach ($entry in $indexedData) {
$obj = $entry.Item
if ($cleanFilter.Length -gt 0) {
$matched = $false
foreach ($col in $Columns) {
$val = [string]$obj.($col.Property)
if ($val.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
$matched = $true
break
}
}
if (-not $matched) { continue }
}
$isLockedRow = ($obj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$obj.IsLocked)
$isGhostRow  = ($obj.PSObject.Properties.Match("Category").Count -gt 0 -and [string]$obj.Category -match "GHOST")
$firstVal = [string]$obj.($Columns[0].Property)
$lvItem = New-Object System.Windows.Forms.ListViewItem($firstVal)
for ($c = 1; $c -lt $Columns.Count; $c++) {
$subVal = [string]$obj.($Columns[$c].Property)
[void]$lvItem.SubItems.Add($subVal)
}
$lvItem.Tag = $entry.RowId
$lvItem.Checked = (-not $isLockedRow) -and $checkedIds.Contains($entry.RowId)
if ($isLockedRow) {
$lvItem.BackColor = $bgLocked
$lvItem.ForeColor = $fgLocked
} elseif ($isGhostRow) {
$lvItem.BackColor = $bgGhost
$lvItem.ForeColor = $fgGhost
} else {
$lvItem.BackColor = if (($visIdx % 2) -eq 0) { $bgEven } else { $bgOdd }
if ($obj.PSObject.Properties.Match("State").Count -gt 0 -and [string]$obj.State -match "^Disabled") {
$lvItem.ForeColor = $fgMuted
} elseif ($obj.PSObject.Properties.Match("Status").Count -gt 0 -and [string]$obj.Status -eq "Stopped") {
$lvItem.ForeColor = $fgStopped
} else {
$lvItem.ForeColor = $fgNormal
}
}
[void]$listView.Items.Add($lvItem)
$visIdx++
}
$listView.ListViewItemSorter = $sorter
if ($sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
& $applyRowShading
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
$listView.Add_ItemCheck({
param($src, $e)
if ($syncGuard.SuppressEvents) { return }
$lvItem = $src.Items[$e.Index]
if ($null -ne $lvItem -and $null -ne $lvItem.Tag) {
$rowObj = $indexedData[[int]$lvItem.Tag].Item
if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
$e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
}
}
}.GetNewClosure())
$listView.Add_ItemChecked({
param($src, $e)
if ($syncGuard.SuppressEvents) { return }
$rowId  = [int]$e.Item.Tag
$rowObj = $indexedData[$rowId].Item
if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
if ($e.Item.Checked) {
$syncGuard.SuppressEvents = $true
$e.Item.Checked = $false
$syncGuard.SuppressEvents = $false
}
[void]$checkedIds.Remove($rowId)
return
}
if ($e.Item.Checked) {
[void]$checkedIds.Add($rowId)
} else {
[void]$checkedIds.Remove($rowId)
}
& $updateCounter
}.GetNewClosure())
$listView.Add_ColumnClick({
param($src, $e)
$listView.BeginUpdate()
if ($e.Column -eq $sorter.ColumnToSort) {
if ($sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending) {
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending
} else {
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
}
} else {
$sorter.ColumnToSort = $e.Column
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
}
$listView.Sort()
& $applyRowShading
$listView.EndUpdate()
}.GetNewClosure())
$txtSearch.Add_TextChanged({
& $populateList $txtSearch.Text
}.GetNewClosure())
$btnSelVis.Add_Click({
$syncGuard.SuppressEvents = $true
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) {
$rowId  = [int]$lvItem.Tag
$rowObj = $indexedData[$rowId].Item
if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
$lvItem.Checked = $false
continue
}
$lvItem.Checked = $true
[void]$checkedIds.Add($rowId)
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
$btnSelNone.Add_Click({
$syncGuard.SuppressEvents = $true
$checkedIds.Clear()
$listView.BeginUpdate()
foreach ($lvItem in $listView.Items) {
$lvItem.Checked = $false
}
$listView.EndUpdate()
$syncGuard.SuppressEvents = $false
& $updateCounter
}.GetNewClosure())
& $populateList ""
$txtRowDetail = New-Object System.Windows.Forms.TextBox
$txtRowDetail.Location = New-Object System.Drawing.Point(15, 534)
$txtRowDetail.Size = New-Object System.Drawing.Size(935, 68)
$txtRowDetail.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$txtRowDetail.ForeColor = [System.Drawing.Color]::FromArgb(255, 205, 220, 235)
$txtRowDetail.BorderStyle = "FixedSingle"
$txtRowDetail.Multiline = $true
$txtRowDetail.ReadOnly = $true
$txtRowDetail.WordWrap = $true
$txtRowDetail.ScrollBars = "Vertical"
$txtRowDetail.Font = $fntDetailTxt
$txtRowDetail.Text = "Click any row to inspect full untruncated values. Use Ctrl+C (or Right-Click) to copy, Ctrl+F to filter."
$txtRowDetail.Anchor = 'Bottom, Left, Right'
$formatRowSummary = ({
param([object]$RowObj)
$shortParts = [System.Collections.Generic.List[string]]::new()
$longLines  = [System.Collections.Generic.List[string]]::new()
foreach ($col in $Columns) {
$hdr = [string]$col.Header
$val = [string]$RowObj.($col.Property)
if ([string]::IsNullOrWhiteSpace($val)) { continue }
if ($val.Length -gt 44 -or $hdr -match '(?i)(Path|Command|Target|Key|Package|Details|Description|Location|File|Args|Publisher|Image)') {
$longLines.Add("${hdr}: $val")
} else {
$shortParts.Add("${hdr}: $val")
}
}
$outLines = [System.Collections.Generic.List[string]]::new()
if ($shortParts.Count -gt 0) { $outLines.Add($shortParts -join " | ") }
foreach ($ll in $longLines) { $outLines.Add($ll) }
return ($outLines -join "`r`n")
}.GetNewClosure())
$listView.Add_SelectedIndexChanged({
if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
$rowObj = $indexedData[[int]$listView.SelectedItems[0].Tag].Item
$txtRowDetail.Text = & $formatRowSummary $rowObj
}
}.GetNewClosure())
$copySelectedRows = ({
if ($listView.SelectedItems.Count -eq 0) { return }
$buf = [System.Collections.Generic.List[string]]::new()
foreach ($sel in $listView.SelectedItems) {
if ($null -eq $sel.Tag) { continue }
$rowObj = $indexedData[[int]$sel.Tag].Item
$cells = foreach ($col in $Columns) { "$($col.Header): $([string]$rowObj.($col.Property))" }
$buf.Add($cells -join " | ")
}
if ($buf.Count -gt 0) {
try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
}
}.GetNewClosure())
$ctxMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miCopyRow = $ctxMenu.Items.Add("Copy Selected Row (All Fields)   [Ctrl+C]")
$miCopyRow.Add_Click({ & $copySelectedRows }.GetNewClosure())
$firstHdr = [string]$Columns[0].Header
$firstProp = [string]$Columns[0].Property
$miCopyFirst = $ctxMenu.Items.Add("Copy '$firstHdr'")
$miCopyFirst.Add_Click({
if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
$val = [string]$indexedData[[int]$listView.SelectedItems[0].Tag].Item.($firstProp)
if (-not [string]::IsNullOrEmpty($val)) {
try { [System.Windows.Forms.Clipboard]::SetText($val) } catch { }
}
}
}.GetNewClosure())
$miCopyLast = $null
if ($Columns.Count -gt 1) {
$lastCol  = $Columns[$Columns.Count - 1]
$lastHdr  = [string]$lastCol.Header
$lastProp = [string]$lastCol.Property
$miCopyLast = $ctxMenu.Items.Add("Copy '$lastHdr'")
$miCopyLast.Add_Click({
if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
$val = [string]$indexedData[[int]$listView.SelectedItems[0].Tag].Item.($lastProp)
if (-not [string]::IsNullOrEmpty($val)) {
try { [System.Windows.Forms.Clipboard]::SetText($val) } catch { }
}
}
}.GetNewClosure())
}
[void]$ctxMenu.Items.Add("-")
$miCopyChecked = $ctxMenu.Items.Add("Copy All Checked Rows")
$miCopyChecked.Add_Click({
if ($checkedIds.Count -eq 0) { return }
$buf = [System.Collections.Generic.List[string]]::new()
foreach ($entry in $indexedData) {
if ($checkedIds.Contains($entry.RowId)) {
$cells = foreach ($col in $Columns) { "$($col.Header): $([string]$entry.Item.($col.Property))" }
$buf.Add($cells -join " | ")
}
}
if ($buf.Count -gt 0) {
try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
}
}.GetNewClosure())
$ctxMenu.Add_Opening({
param($src, $e)
$hasSel = ($listView.SelectedItems.Count -gt 0)
$miCopyRow.Enabled   = $hasSel
$miCopyFirst.Enabled = $hasSel
if ($null -ne $miCopyLast) { $miCopyLast.Enabled = $hasSel }
$miCopyChecked.Enabled = ($checkedIds.Count -gt 0)
}.GetNewClosure())
$listView.ContextMenuStrip = $ctxMenu
$modal.Add_KeyDown({
param($src, $e)
if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
[void]$txtSearch.Focus()
$txtSearch.SelectAll()
$e.SuppressKeyPress = $true
} elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
if ($listView.Focused -and $listView.SelectedItems.Count -gt 0) {
& $copySelectedRows
$e.SuppressKeyPress = $true
}
}
}.GetNewClosure())
$btnPrimary = New-Object System.Windows.Forms.Button
$btnPrimary.Text = $PrimaryButtonText
$btnPrimary.UseMnemonic = $false
$btnPrimary.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
$btnPrimary.ForeColor = [System.Drawing.Color]::White
$btnPrimary.FlatStyle = "Flat"
$btnPrimary.DialogResult = [System.Windows.Forms.DialogResult]::OK
$btnPrimary.Enabled = ($indexedData.Count -gt 0)
$btnPrimary.Anchor = 'Bottom, Left'
$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "Cancel"
$btnCancel.UseMnemonic = $false
$btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
$btnCancel.ForeColor = [System.Drawing.Color]::White
$btnCancel.FlatStyle = "Flat"
$btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$btnCancel.Anchor = 'Bottom, Right'
$controlsToAdd = @($lblDesc, $lblSearch, $txtSearch, $btnSelVis, $btnSelNone, $lblCount, $listView, $txtRowDetail, $btnPrimary, $btnCancel)
if (-not [string]::IsNullOrWhiteSpace($SecondaryButtonText)) {
$btnPrimary.Location = New-Object System.Drawing.Point(15, 612)
$btnPrimary.Size = New-Object System.Drawing.Size(295, 38)
$btnPrimary.Font = Get-UltixFittedFont -Control $btnPrimary -Role "ModalAction"
$btnSecondary = New-Object System.Windows.Forms.Button
$btnSecondary.Text = $SecondaryButtonText
$btnSecondary.UseMnemonic = $false
$btnSecondary.Location = New-Object System.Drawing.Point(322, 612)
$btnSecondary.Size = New-Object System.Drawing.Size(295, 38)
$btnSecondary.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnSecondary.ForeColor = [System.Drawing.Color]::White
$btnSecondary.FlatStyle = "Flat"
$btnSecondary.Font = Get-UltixFittedFont -Control $btnSecondary -Role "ModalAction"
$btnSecondary.DialogResult = [System.Windows.Forms.DialogResult]::Yes
$btnSecondary.Enabled = ($SecondaryAlwaysEnabled.IsPresent -or $indexedData.Count -gt 0)
$btnSecondary.Anchor = 'Bottom, Left'
$btnCancel.Location = New-Object System.Drawing.Point(630, 612)
$btnCancel.Size = New-Object System.Drawing.Size(320, 38)
$btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
$controlsToAdd += $btnSecondary
} else {
$btnPrimary.Location = New-Object System.Drawing.Point(15, 612)
$btnPrimary.Size = New-Object System.Drawing.Size(455, 38)
$btnPrimary.Font = Get-UltixFittedFont -Control $btnPrimary -Role "ModalAction"
$btnCancel.Location = New-Object System.Drawing.Point(495, 612)
$btnCancel.Size = New-Object System.Drawing.Size(455, 38)
$btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
}
$modal.Controls.AddRange($controlsToAdd)
$modal.CancelButton = $btnCancel
try {
$useOwner = ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired)
$dlgRes   = if ($useOwner) { $modal.ShowDialog($global:form) } else { $modal.ShowDialog() }
if ($dlgRes -eq [System.Windows.Forms.DialogResult]::Yes -and $SecondaryAlwaysEnabled.IsPresent) {
$selectedList = [System.Collections.Generic.List[object]]::new()
foreach ($entry in $indexedData) {
if ($checkedIds.Contains($entry.RowId)) {
$selectedList.Add($entry.Item)
}
}
return [PSCustomObject]@{
Action = "Secondary"
Items  = @($selectedList)
}
}
if ($checkedIds.Count -gt 0 -and ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK -or $dlgRes -eq [System.Windows.Forms.DialogResult]::Yes)) {
$selectedList = [System.Collections.Generic.List[object]]::new()
foreach ($entry in $indexedData) {
if ($checkedIds.Contains($entry.RowId)) {
$selectedList.Add($entry.Item)
}
}
$actionName = if ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK) { "Primary" } else { "Secondary" }
return [PSCustomObject]@{
Action = $actionName
Items  = @($selectedList)
}
}
return $null
} finally {
$ctxMenu.Dispose()
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
function Export-WinUltixProfile {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
$sfd = New-Object System.Windows.Forms.SaveFileDialog
$sfd.Filter = "WinUltix Profile (*.json)|*.json"
$sfd.Title = "Export WinUltix Configuration Snapshot"
$sfd.FileName = "WinUltix_Profile_$($env:COMPUTERNAME)_$(Get-Date -Format 'yyyyMMdd').json"
$sfd.InitialDirectory = [Environment]::GetFolderPath("Desktop")
try {
if ($sfd.ShowDialog($global:form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
$targetFile = $sfd.FileName
} finally {
$sfd.Dispose()
}
Write-GUI " -> Auditing live system state for JSON profile export (Background Thread)..."
Update-Progress 10
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($targetFile) -ScriptBlock {
param([string]$OutFile)
$UltixSync.Progress = 15
$regCategories = @(
"Get-RegState_Taskbar", "Get-RegState_Explorer", "Get-RegState_Annoyances",
"Get-RegState_Privacy", "Get-RegState_SystemBoot", "Get-RegState_Mouse", "Get-RegState_Gaming"
)
$activeRegTweaks = [System.Collections.Generic.List[string]]::new()
foreach ($fn in $regCategories) {
if (Get-Command $fn -ErrorAction SilentlyContinue) {
foreach ($item in (& $fn)) {
if (-not $item.IsDetected) {
$activeRegTweaks.Add($item.UIDisplayName)
}
}
}
}
$prioPath = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
$rawQuantum = (Get-ItemProperty -LiteralPath $prioPath -Name "Win32PrioritySeparation" -ErrorAction SilentlyContinue).Win32PrioritySeparation
$exactQuantum = if ($null -ne $rawQuantum) { [int]$rawQuantum } else { 2 }
$UltixSync.Progress = 40
$customSrpMap = @{}
$customSrpKey = "HKLM:\SOFTWARE\WinUltix\SRP"
if (Test-Path -LiteralPath $customSrpKey) {
$regObj = Get-Item -LiteralPath $customSrpKey -ErrorAction SilentlyContinue
if ($null -ne $regObj) {
try {
foreach ($p in $regObj.Property) {
$customSrpMap[$p] = $regObj.GetValue($p)
}
} finally {
$regObj.Dispose()
}
}
}
$activeSrpLocks = @()
if (Get-Command Get-RegState_SRP -ErrorAction SilentlyContinue) {
$activeSrpLocks = @(Get-RegState_SRP | Where-Object { -not $_.IsDetected } | Select-Object -ExpandProperty UIDisplayName)
}
$UltixSync.Progress = 60
$svcSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($svcFn in @("Get-ServicesState_Light", "Get-ServicesState_Heavy")) {
if (Get-Command $svcFn -ErrorAction SilentlyContinue) {
foreach ($s in (& $svcFn)) {
if (-not $s.IsDetected -and $null -ne $s.ActionData.Name) {
[void]$svcSet.Add([string]$s.ActionData.Name)
}
}
}
}
$activeServices = @($svcSet)
$activeTasks = @()
if (Get-Command Get-TelemetryTasksState -ErrorAction SilentlyContinue) {
$activeTasks = @(Get-TelemetryTasksState | Where-Object { -not $_.IsDetected } | Select-Object -ExpandProperty UIDisplayName)
}
$UltixSync.Progress = 75
$activePowerDisplay = [System.Collections.Generic.List[string]]::new()
if (Get-Command Get-PowerDisplayState -ErrorAction SilentlyContinue) {
foreach ($pItem in (Get-PowerDisplayState)) {
if (-not $pItem.IsDetected) {
$cleanKey = ($pItem.UIDisplayName -replace '\s*\(Current[^)]*\)\s*$', '').Trim()
$activePowerDisplay.Add($cleanKey)
}
}
}
$activeUsbLayers = [System.Collections.Generic.List[string]]::new()
if (Get-Command Get-UsbSecurityState -ErrorAction SilentlyContinue) {
foreach ($uItem in (Get-UsbSecurityState)) {
if (-not $uItem.IsDetected -and $null -ne $uItem.ActionData.Layer) {
$activeUsbLayers.Add([string]$uItem.ActionData.Layer)
}
}
}
$UltixSync.Progress = 90
$hwSnapshot = if (Get-Command Export-UltixHardwareSnapshot -ErrorAction SilentlyContinue) {
Export-UltixHardwareSnapshot
} else {
@{ AffinityLasso = @(); CPPCUnhidden = @(); TimerTweaks = @(); NVMeTweaks = @(); GlobalNetwork = @() }
}
$isStartMenuClean = $false
if (Get-Command Get-StartMenuState -ErrorAction SilentlyContinue) {
$smState = @(Get-StartMenuState) | Select-Object -First 1
if ($null -ne $smState -and -not $smState.IsDetected) { $isStartMenuClean = $true }
}
$dnsProfile = $null
$primaryNic = @(Get-UltixActiveNetworkAdapters) | Select-Object -First 1
if ($null -ne $primaryNic -and $primaryNic.ProviderName -notin @("Default (DHCP)", "Custom")) {
$dnsProfile = [ordered]@{
Provider   = $primaryNic.ProviderName
EnableDoH  = [bool]$primaryNic.IsDohActive
EnableIPv6 = (-not [string]::IsNullOrWhiteSpace($primaryNic.StaticNameServerV6))
}
}
$snapshot = [ordered]@{
SchemaVersion           = "WinUltix_Snapshot_v1"
AppVersion              = $AppVersion
ExportTimestamp         = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
SourceMachine           = $env:COMPUTERNAME
Win32PrioritySeparation = $exactQuantum
StartMenuClean          = $isStartMenuClean
DnsProfile              = $dnsProfile
RegistryTweaks          = @($activeRegTweaks)
PowerDisplayTweaks      = @($activePowerDisplay)
UsbSecurityLocks        = @($activeUsbLayers)
CustomSrpRoster         = $customSrpMap
ActiveSrpLocks          = @($activeSrpLocks)
DisabledServices        = @($activeServices)
DisabledTasks           = @($activeTasks)
AffinityLasso           = @($hwSnapshot.AffinityLasso)
HardwareLocks           = [ordered]@{
CPPCUnhidden  = @($hwSnapshot.CPPCUnhidden)
TimerTweaks   = @($hwSnapshot.TimerTweaks)
NVMeTweaks    = @($hwSnapshot.NVMeTweaks)
GlobalNetwork = @($hwSnapshot.GlobalNetwork)
}
}
Invoke-UltixStep -Command "Export-WinUltixProfile -Path '$OutFile'" -Action {
$snapshot | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $OutFile -Encoding UTF8 -Force -ErrorAction Stop
} -SuccessOutput "Snapshot written ($($activeRegTweaks.Count) Reg, $($activePowerDisplay.Count) Pwr, $($activeUsbLayers.Count) USB, $($activeServices.Count) Svc)" -Module "PROFILE"
$UltixSync.Progress = 100
$hwCount = @($hwSnapshot.TimerTweaks).Count + @($hwSnapshot.NVMeTweaks).Count + @($hwSnapshot.CPPCUnhidden).Count + @($hwSnapshot.GlobalNetwork).Count
return [PSCustomObject]@{
FilePath  = $OutFile
RegCount  = $activeRegTweaks.Count
PwrCount  = $activePowerDisplay.Count
UsbCount  = $activeUsbLayers.Count
SvcCount  = $activeServices.Count
AffCount  = @($hwSnapshot.AffinityLasso).Count
HwCount   = $hwCount
}
} -OnComplete ({
param($res)
Update-Progress 0
if ($null -ne $res) {
Write-GUI " -> [OK] Profile exported ($($res.RegCount) Reg, $($res.PwrCount) Power, $($res.UsbCount) USB, $($res.SvcCount) Svc, $($res.AffCount) Affinity, $($res.HwCount) HW Locks): $($res.FilePath)`n"
}
}.GetNewClosure())
}
function Show-WinUltixProfileImportModal {
param([Parameter(Mandatory=$true)]$ProfileData)
$categories = [System.Collections.Generic.List[PSCustomObject]]::new()
$regList = @($ProfileData.RegistryTweaks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($regList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "RegistryTweaks"
Title   = "Registry Tweaks (Shell, Privacy, Gaming)"
Count   = "$($regList.Count) rules"
Details = ($regList | ForEach-Object { " - $_" }) -join "`r`n"
})
}
if ($ProfileData.PSObject.Properties.Match("Win32PrioritySeparation").Count -gt 0 -and $null -ne $ProfileData.Win32PrioritySeparation) {
$qVal = [int]$ProfileData.Win32PrioritySeparation
$qHex = ("0x{0:X2}" -f $qVal)
$categories.Add([PSCustomObject]@{
Key     = "QuantumScheduler"
Title   = "Quantum Scheduler (Win32PrioritySeparation)"
Count   = $qHex
Details = "Target value: Win32PrioritySeparation = $qHex ($qVal dec)`r`nRegistry path: HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
})
}
$pwrList = if ($ProfileData.PSObject.Properties.Match("PowerDisplayTweaks").Count -gt 0) { @($ProfileData.PowerDisplayTweaks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) } else { @() }
if ($pwrList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "PowerDisplay"
Title   = "Power & Display Optimizations"
Count   = "$($pwrList.Count) rules"
Details = ($pwrList | ForEach-Object { " - $_" }) -join "`r`n"
})
}
$usbList = if ($ProfileData.PSObject.Properties.Match("UsbSecurityLocks").Count -gt 0) { @($ProfileData.UsbSecurityLocks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) } else { @() }
if ($usbList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "UsbSecurity"
Title   = "USB & BadUSB Perimeter Locks"
Count   = "$($usbList.Count) layers"
Details = ($usbList | ForEach-Object { " - Layer: $_" }) -join "`r`n"
})
}
$srpList = @($ProfileData.ActiveSrpLocks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$customSrpLines = [System.Collections.Generic.List[string]]::new()
if ($null -ne $ProfileData.CustomSrpRoster) {
foreach ($prop in $ProfileData.CustomSrpRoster.PSObject.Properties) {
$customSrpLines.Add(" - [Custom] $($prop.Name) => $($prop.Value)")
}
}
if ($srpList.Count -gt 0 -or $customSrpLines.Count -gt 0) {
$srpDetail = [System.Collections.Generic.List[string]]::new()
foreach ($s in $srpList) { $srpDetail.Add(" - $s") }
foreach ($c in $customSrpLines) { $srpDetail.Add($c) }
$categories.Add([PSCustomObject]@{
Key     = "SrpLocks"
Title   = "SRP + IFEO Execution Locks"
Count   = "$($srpList.Count) active"
Details = $srpDetail -join "`r`n"
})
}
$svcList = @($ProfileData.DisabledServices | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($svcList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "Services"
Title   = "Disabled System Services"
Count   = "$($svcList.Count) svcs"
Details = ($svcList | Sort-Object | ForEach-Object { " - $_" }) -join "`r`n"
})
}
$tskList = if ($ProfileData.PSObject.Properties.Match("DisabledTasks").Count -gt 0) { @($ProfileData.DisabledTasks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) } else { @() }
if ($tskList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "Tasks"
Title   = "Disabled Telemetry Scheduled Tasks"
Count   = "$($tskList.Count) groups"
Details = ($tskList | ForEach-Object { " - $_" }) -join "`r`n"
})
}
if ($ProfileData.PSObject.Properties.Match("StartMenuClean").Count -gt 0 -and $ProfileData.StartMenuClean -eq $true) {
$categories.Add([PSCustomObject]@{
Key     = "StartMenu"
Title   = "Start Menu 3-Icon Clean Layout"
Count   = "Enabled"
Details = "Compiles native 3-icon start2.bin layout (Edge, Settings, Explorer), sets AllAppsViewMode=2, and archives start2_backup.bin."
})
}
if ($ProfileData.PSObject.Properties.Match("DnsProfile").Count -gt 0 -and $null -ne $ProfileData.DnsProfile -and -not [string]::IsNullOrWhiteSpace($ProfileData.DnsProfile.Provider)) {
$dp = $ProfileData.DnsProfile
$dnsInfo = "Provider    : $($dp.Provider)`r`nNative DoH  : $(if($dp.EnableDoH){'Enabled'}else{'Disabled'})`r`nIPv6 DNS    : $(if($dp.EnableIPv6){'Enabled'}else{'Disabled'})"
$categories.Add([PSCustomObject]@{
Key     = "DnsProfile"
Title   = "DNS & Native DoH Profile"
Count   = ($dp.Provider -replace '\s*\([^)]*\)$', '')
Details = $dnsInfo
})
}
$affList = @($ProfileData.AffinityLasso | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($affList.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "AffinityLasso"
Title   = "CPU Affinity Lasso Roster"
Count   = "$($affList.Count) apps"
Details = ($affList | Sort-Object | ForEach-Object { " - $_" }) -join "`r`n"
})
}
$hwDetail = [System.Collections.Generic.List[string]]::new()
if ($ProfileData.PSObject.Properties.Match("HardwareLocks").Count -gt 0 -and $null -ne $ProfileData.HardwareLocks) {
$hl = $ProfileData.HardwareLocks
foreach ($x in @($hl.CPPCUnhidden))  { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [CPPC] Unhide: $x") } }
foreach ($x in @($hl.TimerTweaks))   { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [Timer] $x") } }
foreach ($x in @($hl.NVMeTweaks))    { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [NVMe/IO] $x") } }
foreach ($x in @($hl.GlobalNetwork)) { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [TCP] $x") } }
}
if ($hwDetail.Count -gt 0) {
$categories.Add([PSCustomObject]@{
Key     = "HardwareLocks"
Title   = "Hardware Locks (CPPC / Timer / NVMe / TCP)"
Count   = "$($hwDetail.Count) locks"
Details = $hwDetail -join "`r`n"
})
}
$modal = New-Object System.Windows.Forms.Form
$modal.Text = "WinUltix - Inspect & Select Profile Categories to Import"
$modal.Size = New-Object System.Drawing.Size(860, 620)
$modal.MinimumSize = New-Object System.Drawing.Size(820, 520)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "Sizable"
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$srcMachine = if ($ProfileData.SourceMachine) { [string]$ProfileData.SourceMachine } else { "Unknown" }
$srcVer     = if ($ProfileData.AppVersion) { [string]$ProfileData.AppVersion } else { "Unknown" }
$srcTs      = if ($ProfileData.ExportTimestamp) { [string]$ProfileData.ExportTimestamp } else { "Unknown" }
$lblMeta = New-Object System.Windows.Forms.Label
$lblMeta.Text = "Snapshot: $srcMachine  |  App: $srcVer  |  Exported: $srcTs`r`nZero Black Boxes: Click any category on the left to inspect its exact items, and uncheck anything you want to skip."
$lblMeta.UseMnemonic = $false
$lblMeta.Location = New-Object System.Drawing.Point(15, 10)
$lblMeta.Size = New-Object System.Drawing.Size(815, 38)
$lblMeta.Font = Get-UltixFont -Role "ModalDesc"
$lblMeta.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
$lblMeta.Anchor = 'Top, Left, Right'
$btnSelAll = New-Object System.Windows.Forms.Button
$btnSelAll.Text = "Select All"
$btnSelAll.UseMnemonic = $false
$btnSelAll.Location = New-Object System.Drawing.Point(15, 54)
$btnSelAll.Size = New-Object System.Drawing.Size(110, 28)
$btnSelAll.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelAll.ForeColor = [System.Drawing.Color]::White
$btnSelAll.FlatStyle = "Flat"
$btnSelAll.Font = Get-UltixFittedFont -Control $btnSelAll -Role "ToolbarButton"
$btnSelAll.Enabled = ($categories.Count -gt 0)
$btnSelNone = New-Object System.Windows.Forms.Button
$btnSelNone.Text = "Deselect All"
$btnSelNone.UseMnemonic = $false
$btnSelNone.Location = New-Object System.Drawing.Point(132, 54)
$btnSelNone.Size = New-Object System.Drawing.Size(115, 28)
$btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelNone.ForeColor = [System.Drawing.Color]::White
$btnSelNone.FlatStyle = "Flat"
$btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
$btnSelNone.Enabled = ($categories.Count -gt 0)
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntPreviewHdr = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fntPreviewTxt = New-Object System.Drawing.Font("Consolas", 9.0)
$localFonts.AddRange([System.Drawing.Font[]]@($fntPreviewHdr, $fntPreviewTxt))
$lblPreviewHdr = New-Object System.Windows.Forms.Label
$lblPreviewHdr.Text = "Category Contents Preview:"
$lblPreviewHdr.UseMnemonic = $false
$lblPreviewHdr.Location = New-Object System.Drawing.Point(415, 59)
$lblPreviewHdr.Size = New-Object System.Drawing.Size(415, 20)
$lblPreviewHdr.Font = $fntPreviewHdr
$lblPreviewHdr.ForeColor = [System.Drawing.Color]::LightSkyBlue
$lblPreviewHdr.Anchor = 'Top, Left, Right'
$lvCats = New-Object System.Windows.Forms.ListView
$lvCats.Location = New-Object System.Drawing.Point(15, 88)
$lvCats.Size = New-Object System.Drawing.Size(390, 428)
$lvCats.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$lvCats.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$lvCats.BorderStyle = "FixedSingle"
$lvCats.Font = Get-UltixFont -Role "GridText"
$lvCats.View = [System.Windows.Forms.View]::Details
$lvCats.CheckBoxes = $true
$lvCats.FullRowSelect = $true
$lvCats.GridLines = $false
$lvCats.Anchor = 'Top, Bottom, Left'
Enable-UltixDoubleBuffer -Control $lvCats
[void]$lvCats.Columns.Add("Category", 275)
[void]$lvCats.Columns.Add("Scope", 92)
$txtPreview = New-Object System.Windows.Forms.TextBox
$txtPreview.Location = New-Object System.Drawing.Point(415, 88)
$txtPreview.Size = New-Object System.Drawing.Size(415, 428)
$txtPreview.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$txtPreview.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 222, 235)
$txtPreview.BorderStyle = "FixedSingle"
$txtPreview.Multiline = $true
$txtPreview.ReadOnly = $true
$txtPreview.WordWrap = $false
$txtPreview.ScrollBars = "Both"
$txtPreview.Font = $fntPreviewTxt
$txtPreview.Anchor = 'Top, Bottom, Left, Right'
$bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
for ($i = 0; $i -lt $categories.Count; $i++) {
$cat = $categories[$i]
$it = New-Object System.Windows.Forms.ListViewItem($cat.Title)
[void]$it.SubItems.Add($cat.Count)
$it.Tag = $cat
$it.Checked = $true
$it.BackColor = if (($i % 2) -eq 0) { $bgEven } else { $bgOdd }
[void]$lvCats.Items.Add($it)
}
if ($lvCats.Items.Count -gt 0) {
$lvCats.Items[0].Selected = $true
$lblPreviewHdr.Text = "Contents: $($categories[0].Title) ($($categories[0].Count))"
$txtPreview.Text = $categories[0].Details
} else {
$txtPreview.Text = "This JSON snapshot contains zero active settings to import."
}
$lvCats.Add_SelectedIndexChanged({
if ($lvCats.SelectedItems.Count -gt 0 -and $null -ne $lvCats.SelectedItems[0].Tag) {
$cObj = $lvCats.SelectedItems[0].Tag
$lblPreviewHdr.Text = "Contents: $($cObj.Title) ($($cObj.Count))"
$txtPreview.Text = $cObj.Details
}
}.GetNewClosure())
$btnSelAll.Add_Click({
$lvCats.BeginUpdate()
foreach ($it in $lvCats.Items) { $it.Checked = $true }
$lvCats.EndUpdate()
}.GetNewClosure())
$btnSelNone.Add_Click({
$lvCats.BeginUpdate()
foreach ($it in $lvCats.Items) { $it.Checked = $false }
$lvCats.EndUpdate()
}.GetNewClosure())
$btnImport = New-Object System.Windows.Forms.Button
$btnImport.Text = "Import Selected Categories"
$btnImport.UseMnemonic = $false
$btnImport.Location = New-Object System.Drawing.Point(15, 530)
$btnImport.Size = New-Object System.Drawing.Size(390, 38)
$btnImport.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
$btnImport.ForeColor = [System.Drawing.Color]::White
$btnImport.FlatStyle = "Flat"
$btnImport.Font = Get-UltixFittedFont -Control $btnImport -Role "ModalAction"
$btnImport.DialogResult = [System.Windows.Forms.DialogResult]::OK
$btnImport.Enabled = ($categories.Count -gt 0)
$btnImport.Anchor = 'Bottom, Left'
$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "Cancel"
$btnCancel.UseMnemonic = $false
$btnCancel.Location = New-Object System.Drawing.Point(415, 530)
$btnCancel.Size = New-Object System.Drawing.Size(415, 38)
$btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
$btnCancel.ForeColor = [System.Drawing.Color]::White
$btnCancel.FlatStyle = "Flat"
$btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
$btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$btnCancel.Anchor = 'Bottom, Left, Right'
$modal.Controls.AddRange(@($lblMeta, $btnSelAll, $btnSelNone, $lblPreviewHdr, $lvCats, $txtPreview, $btnImport, $btnCancel))
$modal.CancelButton = $btnCancel
try {
$useOwner = ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired)
$dlgRes   = if ($useOwner) { $modal.ShowDialog($global:form) } else { $modal.ShowDialog() }
if ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK) {
$chosen = [System.Collections.Generic.List[string]]::new()
foreach ($it in $lvCats.Items) {
if ($it.Checked -and $null -ne $it.Tag) {
$chosen.Add([string]$it.Tag.Key)
}
}
return @($chosen)
}
return $null
} finally {
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
function Import-WinUltixProfile {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
$ofd = New-Object System.Windows.Forms.OpenFileDialog
$ofd.Filter = "WinUltix Profile (*.json)|*.json"
$ofd.Title = "Import WinUltix Configuration Snapshot"
$ofd.InitialDirectory = [Environment]::GetFolderPath("Desktop")
try {
if ($ofd.ShowDialog($global:form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
$sourceFile = $ofd.FileName
} finally {
$ofd.Dispose()
}
try {
$rawJson = Get-Content -LiteralPath $sourceFile -Raw -Encoding UTF8 -ErrorAction Stop
$profileData = $rawJson | ConvertFrom-Json -ErrorAction Stop
if ($profileData.SchemaVersion -ne "WinUltix_Snapshot_v1") {
throw "Unsupported or corrupted WinUltix profile schema."
}
} catch {
Write-GUI " -> [!] Profile import failed: $($_.Exception.Message)`n"
return
}
$selectedCats = Show-WinUltixProfileImportModal -ProfileData $profileData
if ($null -eq $selectedCats -or $selectedCats.Count -eq 0) {
Write-GUI " -> Profile import cancelled.`n"
return
}
Write-GUI "=== IMPORTING $($selectedCats.Count) CATEGORY(IES) FROM $($profileData.SourceMachine) (Background Thread) ==="
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($profileData, @($selectedCats)) -ScriptBlock {
param($Snapshot, [string[]]$SelectedCategories)
$UltixSync.TrackFailureLogs = $true
$catSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($ck in $SelectedCategories) { [void]$catSet.Add($ck) }
$importCtx = @{
ModifiedRegItems  = @()
DidClearStartMenu = $false
CategoryErrors    = 0
FailedCategories  = [System.Collections.Generic.List[string]]::new()
}
$UltixSync.Progress = 10
$invokeCategory = {
param([string]$CategoryLabel, [scriptblock]$Action)
$savedProg = $UltixSync.Progress
$UltixSync.LockProgress = $true
$hadCatErr = $false
try {
& $Action
} catch {
$hadCatErr = $true
$importCtx.CategoryErrors++
$errDetail = $_.Exception.Message
if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
$errDetail = $_.Exception.InnerException.Message
}
$UltixSync.Logs.Enqueue("  [ERROR] Category '$CategoryLabel' failed: $errDetail")
Write-UltixExpertResult -OutputText "Category '$CategoryLabel' failed: $errDetail" -ExitCode 1 -Module "PROFILE"
} finally {
$UltixSync.Progress     = $savedProg
$UltixSync.LockProgress = $false
}
if ($null -ne $UltixSync.NestedErrors) {
$nestedErr = $null
while ($UltixSync.NestedErrors.TryDequeue([ref]$nestedErr)) {
$hadCatErr = $true
$importCtx.CategoryErrors++
}
}
if ($hadCatErr -and -not $importCtx.FailedCategories.Contains($CategoryLabel)) {
$importCtx.FailedCategories.Add($CategoryLabel)
}
}
if ($catSet.Contains("SrpLocks") -and $null -ne $Snapshot.CustomSrpRoster) {
& $invokeCategory "SrpLocks (Custom Roster)" {
$customSrpKey = "HKLM:\SOFTWARE\WinUltix\SRP"
foreach ($prop in $Snapshot.CustomSrpRoster.PSObject.Properties) {
Set-UltixRegValue -Path $customSrpKey -Name $prop.Name -Value $prop.Value -Type String -Module "PROFILE"
}
}
}
if ($catSet.Contains("RegistryTweaks") -and @($Snapshot.RegistryTweaks).Count -gt 0) {
& $invokeCategory "RegistryTweaks" {
$targetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($t in $Snapshot.RegistryTweaks) { [void]$targetSet.Add([string]$t) }
$allRegStates = [System.Collections.Generic.List[object]]::new()
foreach ($fn in @("Get-RegState_Taskbar", "Get-RegState_Explorer", "Get-RegState_Annoyances", "Get-RegState_Privacy", "Get-RegState_SystemBoot", "Get-RegState_Mouse", "Get-RegState_Gaming")) {
if (Get-Command $fn -ErrorAction SilentlyContinue) {
foreach ($st in (& $fn)) { $allRegStates.Add($st) }
}
}
$toApplyReg = @($allRegStates | Where-Object {
$targetSet.Contains($_.UIDisplayName) -and $_.IsDetected -and $_.ActionData.Name -ne "Win32PrioritySeparation"
})
if ($toApplyReg.Count -gt 0) {
Invoke-ApplyRegistry -SelectedItems $toApplyReg -CategoryName "Imported Profile" -Operation "Apply"
$importCtx.ModifiedRegItems = $toApplyReg
}
}
}
if ($catSet.Contains("QuantumScheduler") -and $Snapshot.PSObject.Properties.Match("Win32PrioritySeparation").Count -gt 0 -and $null -ne $Snapshot.Win32PrioritySeparation) {
& $invokeCategory "QuantumScheduler" {
$savedQuantum = [int]$Snapshot.Win32PrioritySeparation
$prioKey = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
Set-UltixRegValue -Path $prioKey -Name "Win32PrioritySeparation" -Value $savedQuantum -Type DWord -Module "PROFILE"
$UltixSync.Logs.Enqueue((" -> Restored Quantum Scheduler (Win32PrioritySeparation = 0x{0:X2} / {0} dec)." -f $savedQuantum))
}
}
$UltixSync.Progress = 35
if ($catSet.Contains("PowerDisplay") -and $Snapshot.PSObject.Properties.Match("PowerDisplayTweaks").Count -gt 0 -and @($Snapshot.PowerDisplayTweaks).Count -gt 0 -and (Get-Command Get-PowerDisplayState -ErrorAction SilentlyContinue)) {
& $invokeCategory "PowerDisplay" {
$pwrSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in $Snapshot.PowerDisplayTweaks) {
[void]$pwrSet.Add((([string]$p) -replace '\s*\(Current[^)]*\)\s*$', '').Trim())
}
$toApplyPwr = @(Get-PowerDisplayState | Where-Object {
$cleanName = ($_.UIDisplayName -replace '\s*\(Current[^)]*\)\s*$', '').Trim()
$pwrSet.Contains($cleanName) -and $_.IsDetected
})
if ($toApplyPwr.Count -gt 0) {
Invoke-ApplyPowerDisplay -SelectedItems $toApplyPwr -Operation "Apply"
}
}
}
$UltixSync.Progress = 50
if ($catSet.Contains("UsbSecurity") -and $Snapshot.PSObject.Properties.Match("UsbSecurityLocks").Count -gt 0 -and @($Snapshot.UsbSecurityLocks).Count -gt 0 -and (Get-Command Get-UsbSecurityState -ErrorAction SilentlyContinue)) {
& $invokeCategory "UsbSecurity" {
$usbSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($u in $Snapshot.UsbSecurityLocks) { [void]$usbSet.Add([string]$u) }
$toApplyUsb = @(Get-UsbSecurityState | Where-Object {
($usbSet.Contains($_.ActionData.Layer) -or $usbSet.Contains($_.UIDisplayName)) -and $_.IsDetected
})
if ($toApplyUsb.Count -gt 0) {
Invoke-ApplyUsbSecurity -SelectedItems $toApplyUsb -Operation "Apply"
}
}
}
$UltixSync.Progress = 65
if ($catSet.Contains("SrpLocks") -and @($Snapshot.ActiveSrpLocks).Count -gt 0 -and (Get-Command Get-RegState_SRP -ErrorAction SilentlyContinue)) {
& $invokeCategory "SrpLocks" {
$srpSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($s in $Snapshot.ActiveSrpLocks) { [void]$srpSet.Add([string]$s) }
$toApplySrp = @(Get-RegState_SRP | Where-Object { $srpSet.Contains($_.UIDisplayName) -and $_.IsDetected })
if ($toApplySrp.Count -gt 0) {
Invoke-ApplySRP -SelectedItems $toApplySrp -Operation "Apply"
}
}
}
$UltixSync.Progress = 80
if ($catSet.Contains("Services") -and @($Snapshot.DisabledServices).Count -gt 0) {
& $invokeCategory "Services" {
$svcTargetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($sv in $Snapshot.DisabledServices) { [void]$svcTargetSet.Add([string]$sv) }
$mergedSvcCatalog = [System.Collections.Generic.List[object]]::new()
$seenSvcNames     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($svcFn in @("Get-ServicesState_Light", "Get-ServicesState_Heavy")) {
if (Get-Command $svcFn -ErrorAction SilentlyContinue) {
foreach ($sObj in (& $svcFn)) {
if ($seenSvcNames.Add([string]$sObj.ActionData.Name)) {
$mergedSvcCatalog.Add($sObj)
}
}
}
}
$toApplySvc = @($mergedSvcCatalog | Where-Object { $svcTargetSet.Contains($_.ActionData.Name) -and $_.IsDetected })
if ($toApplySvc.Count -gt 0) {
Invoke-ApplyServices -SelectedItems $toApplySvc -ProfileName "Imported Profile" -Operation "Apply"
}
}
}
if ($catSet.Contains("Tasks") -and @($Snapshot.DisabledTasks).Count -gt 0 -and (Get-Command Get-TelemetryTasksState -ErrorAction SilentlyContinue)) {
& $invokeCategory "Tasks" {
$taskSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($tk in $Snapshot.DisabledTasks) { [void]$taskSet.Add([string]$tk) }
$toApplyTasks = @(Get-TelemetryTasksState | Where-Object { $taskSet.Contains($_.UIDisplayName) -and $_.IsDetected })
if ($toApplyTasks.Count -gt 0) {
Invoke-ApplyTasks -SelectedItems $toApplyTasks -Operation "Apply"
}
}
}
$UltixSync.Progress = 90
if ($catSet.Contains("StartMenu") -and $Snapshot.PSObject.Properties.Match("StartMenuClean").Count -gt 0 -and $Snapshot.StartMenuClean -eq $true -and (Get-Command Clear-StartMenu -ErrorAction SilentlyContinue)) {
& $invokeCategory "StartMenu" {
$smCur = @(Get-StartMenuState) | Select-Object -First 1
if ($null -ne $smCur -and $smCur.IsDetected) {
[void](Clear-StartMenu -Operation "Apply")
if ($null -eq $UltixSync.NestedErrors -or $UltixSync.NestedErrors.Count -eq 0) {
$importCtx.DidClearStartMenu = $true
}
}
}
}
if ($catSet.Contains("DnsProfile") -and $Snapshot.PSObject.Properties.Match("DnsProfile").Count -gt 0 -and $null -ne $Snapshot.DnsProfile -and -not [string]::IsNullOrWhiteSpace($Snapshot.DnsProfile.Provider) -and (Get-Command Set-CustomDNS -ErrorAction SilentlyContinue)) {
& $invokeCategory "DnsProfile" {
Set-CustomDNS -Provider ([string]$Snapshot.DnsProfile.Provider) -EnableDoH ([bool]$Snapshot.DnsProfile.EnableDoH) -EnableIPv6 ([bool]$Snapshot.DnsProfile.EnableIPv6)
}
}
$wantAff = $catSet.Contains("AffinityLasso")
$wantHw  = $catSet.Contains("HardwareLocks")
if ($wantAff -or $wantHw) {
& $invokeCategory "Hardware & Affinity" {
$filteredHwSnapshot = [PSCustomObject]@{
AffinityLasso = if ($wantAff) { @($Snapshot.AffinityLasso) } else { @() }
HardwareLocks = if ($wantHw)  { $Snapshot.HardwareLocks }      else { $null }
}
if (Get-Command Import-UltixHardwareSnapshot -ErrorAction SilentlyContinue) {
Import-UltixHardwareSnapshot -ProfileData $filteredHwSnapshot
} elseif ($wantAff -and @($Snapshot.AffinityLasso).Count -gt 0) {
$affPath = "HKCU:\Software\WinUltix\AffinityLasso"
foreach ($exe in $Snapshot.AffinityLasso) {
Set-UltixRegValue -Path $affPath -Name $exe -Value 1 -Type DWord -Module "PROFILE"
}
$UltixSync.Logs.Enqueue(" -> Restored $(@($Snapshot.AffinityLasso).Count) process(es) to Affinity Lasso roster.")
}
}
}
$UltixSync.Progress = 100
return [PSCustomObject]@{
UltixImportResult  = $true
ModifiedRegItems   = @($importCtx.ModifiedRegItems)
DidClearStartMenu  = [bool]$importCtx.DidClearStartMenu
CategoryErrors     = [int]$importCtx.CategoryErrors
FailedCategories   = @($importCtx.FailedCategories)
SyncRef            = $UltixSync
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$resObj = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixImportResult").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $resObj -and @($resObj.ModifiedRegItems).Count -gt 0) {
if ($resObj.DidClearStartMenu) {
try {
[void](Invoke-UltixStep -Command "[WinUltix.ShellInterop]::BroadcastShellRefresh()" -Action {
[WinUltix.ShellInterop]::BroadcastShellRefresh()
} -SuccessOutput "Broadcasted WM_SETTINGCHANGE & SHChangeNotify" -Module "PROFILE")
} catch {
Write-GUI "    [!] Shell broadcast refresh failed: $($_.Exception.Message)"
}
$needsSearch = @($resObj.ModifiedRegItems | Where-Object { $null -ne $_.ActionData -and $_.ActionData.RestartSearch -eq $true }).Count -gt 0
if ($needsSearch) { [void](Stop-UltixProcess -Name "SearchHost" -Module "PROFILE") }
} else {
Update-ShellEnvironment -ModifiedItems $resObj.ModifiedRegItems -Module "PROFILE"
}
}
Update-DNSLabel
$catErrs  = if ($null -ne $resObj) { [int]$resObj.CategoryErrors } else { 0 }
$itemErrs = if ($null -ne $resObj -and $null -ne $resObj.SyncRef) { [int]$resObj.SyncRef.TrackedFailures } else { 0 }
if (($catErrs + $itemErrs) -gt 0) {
if ($null -ne $resObj -and @($resObj.FailedCategories).Count -gt 0) {
Write-GUI "  [!] Categories with fatal errors: $(@($resObj.FailedCategories) -join ', ')"
}
Write-GUI "=== PROFILE IMPORT COMPLETED WITH WARNINGS/ERRORS (Category errors: $catErrs | Item/Stream errors: $itemErrs) ===`n"
} else {
Write-GUI "=== PROFILE IMPORT COMPLETED (ALL CATEGORIES SUCCEEDED) ===`n"
}
}.GetNewClosure())
}
function Get-CleanupState {
param([string]$Category)
$rules   = [System.Collections.Generic.List[hashtable]]::new()
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
if ($Category -eq "WU") {
$rules.Add(@{
UIDisplayName = "Windows Update Download Cache"
Path          = "$env:windir\SoftwareDistribution\Download"
Paths         = @("$env:windir\SoftwareDistribution\Download")
Type          = "Files"
ServiceGroup  = "WU"
})
$rules.Add(@{
UIDisplayName = "Delivery Optimization Cache"
Path          = "$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"
Paths         = @(
"$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache",
"$env:windir\SoftwareDistribution\DeliveryOptimization"
)
Type          = "Files"
ServiceGroup  = "WU"
})
$rules.Add(@{
UIDisplayName = "Windows Update ETW Logs"
Path          = "$env:windir\Logs\WindowsUpdate"
Paths         = @("$env:windir\Logs\WindowsUpdate")
Type          = "Files"
ServiceGroup  = "WU"
})
$rules.Add(@{
UIDisplayName = "CBS Servicing Logs (Logs\CBS)"
Path          = "$env:windir\Logs\CBS"
Paths         = @("$env:windir\Logs\CBS")
Type          = "Files"
ServiceGroup  = "CBS"
})
}
if ($Category -eq "Temp") {
$rules.Add(@{ UIDisplayName = "Windows System Temp"; Path = "$env:windir\Temp"; Paths = @("$env:windir\Temp"); Type = "Files" })
$rules.Add(@{ UIDisplayName = "Windows Prefetch"; Path = "$env:windir\Prefetch"; Paths = @("$env:windir\Prefetch"); Type = "Files" })
$rules.Add(@{ UIDisplayName = "WER Report Archive (Global)"; Path = "$env:ProgramData\Microsoft\Windows\WER\ReportArchive"; Paths = @("$env:ProgramData\Microsoft\Windows\WER\ReportArchive"); Type = "Files" })
$rules.Add(@{ UIDisplayName = "WER Report Queue (Global)"; Path = "$env:ProgramData\Microsoft\Windows\WER\ReportQueue"; Paths = @("$env:ProgramData\Microsoft\Windows\WER\ReportQueue"); Type = "Files" })
if ([System.IO.File]::Exists("$env:windir\MEMORY.DMP")) {
$rules.Add(@{ UIDisplayName = "System Memory Dump"; Path = "$env:windir\MEMORY.DMP"; Paths = @("$env:windir\MEMORY.DMP"); Type = "Files" })
}
if ([System.IO.Directory]::Exists("$env:windir\Minidump")) {
$rules.Add(@{ UIDisplayName = "Minidump Files"; Path = "$env:windir\Minidump"; Paths = @("$env:windir\Minidump"); Type = "Files" })
}
$userProfiles    = @(Get-UltixUserProfiles)
$profileTempDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($prof in $userProfiles) {
$userName = $prof.UserName
$base     = $prof.LocalPath
$uTemp    = "$base\AppData\Local\Temp"
try {
[void]$profileTempDirs.Add([System.IO.Path]::GetFullPath($uTemp).TrimEnd('\'))
} catch {
[void]$profileTempDirs.Add($uTemp.TrimEnd('\'))
}
$rules.Add(@{ UIDisplayName = "User Temp ($userName)"; Path = $uTemp; Paths = @($uTemp); Type = "Files" })
$userWerPaths = @(
"$base\AppData\Local\Microsoft\Windows\WER\ReportArchive",
"$base\AppData\Local\Microsoft\Windows\WER\ReportQueue"
)
if ([System.IO.Directory]::Exists($userWerPaths[0]) -or [System.IO.Directory]::Exists($userWerPaths[1])) {
$rules.Add(@{ UIDisplayName = "User WER Reports ($userName)"; Path = $userWerPaths[0]; Paths = $userWerPaths; Type = "Files" })
}
}
if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) {
$envTempNorm = try { [System.IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') } catch { $env:TEMP.TrimEnd('\') }
if (-not $profileTempDirs.Contains($envTempNorm) -and [System.IO.Directory]::Exists($envTempNorm)) {
$rules.Add(@{ UIDisplayName = "Custom Environment Temp ($envTempNorm)"; Path = $envTempNorm; Paths = @($envTempNorm); Type = "Files" })
}
}
}
if ($Category -eq "EventLogs") {
$rules.Add(@{ UIDisplayName = "Windows Event Logs"; Path = "$env:windir\System32\winevt\Logs"; Paths = @("$env:windir\System32\winevt\Logs"); Type = "EventLogs" })
}
if ($Category -eq "ThirdParty") {
$chromiumBrowsers = @(
@{ Name = "Chrome";  RelUserData = "AppData\Local\Google\Chrome\User Data" }
@{ Name = "Edge";    RelUserData = "AppData\Local\Microsoft\Edge\User Data" }
@{ Name = "Brave";   RelUserData = "AppData\Local\BraveSoftware\Brave-Browser\User Data" }
@{ Name = "Vivaldi"; RelUserData = "AppData\Local\Vivaldi\User Data" }
)
$userCaches = @(
@{
Name      = "Opera Cache"
DetectDir = "AppData\Local\Opera Software\Opera Stable"
RelPaths  = @(
"AppData\Local\Opera Software\Opera Stable\Cache",
"AppData\Local\Opera Software\Opera Stable\Cache\Cache_Data",
"AppData\Local\Opera Software\Opera Stable\Network\Cache",
"AppData\Local\Opera Software\Opera Stable\Code Cache",
"AppData\Local\Opera Software\Opera Stable\GPUCache"
)
}
@{
Name      = "Opera GX Cache"
DetectDir = "AppData\Local\Opera Software\Opera GX Stable"
RelPaths  = @(
"AppData\Local\Opera Software\Opera GX Stable\Cache",
"AppData\Local\Opera Software\Opera GX Stable\Cache\Cache_Data",
"AppData\Local\Opera Software\Opera GX Stable\Network\Cache",
"AppData\Local\Opera Software\Opera GX Stable\Code Cache",
"AppData\Local\Opera Software\Opera GX Stable\GPUCache"
)
}
@{
Name      = "Discord Cache"
DetectDir = "AppData\Roaming\discord"
RelPaths  = @(
"AppData\Roaming\discord\Cache",
"AppData\Roaming\discord\Cache\Cache_Data",
"AppData\Roaming\discord\Code Cache",
"AppData\Roaming\discord\GPUCache"
)
}
@{
Name      = "Steam HTML Cache"
DetectDir = "AppData\Local\Steam"
RelPaths  = @("AppData\Local\Steam\htmlcache")
}
@{
Name      = "Epic Games Cache"
DetectDir = "AppData\Local\EpicGamesLauncher"
RelPaths  = @(
"AppData\Local\EpicGamesLauncher\Saved\webcache",
"AppData\Local\EpicGamesLauncher\Saved\webcache_4430",
"AppData\Local\EpicGamesLauncher\Saved\HttpCache"
)
}
@{
Name      = "Spotify Cache"
DetectDir = "AppData\Local\Spotify"
RelPaths  = @(
"AppData\Local\Spotify\Data",
"AppData\Local\Spotify\Browser\Cache"
)
}
@{
Name      = "Deezer Cache"
DetectDir = "AppData\Roaming\deezer-desktop"
RelPaths  = @("AppData\Roaming\deezer-desktop\Cache")
}
@{
Name      = "VLC Art Cache"
DetectDir = "AppData\Roaming\vlc"
RelPaths  = @("AppData\Roaming\vlc\art")
}
@{
Name      = "DirectX D3DSCache"
DetectDir = "AppData\Local\D3DSCache"
RelPaths  = @("AppData\Local\D3DSCache")
}
@{
Name      = "NVIDIA DX & GL Shader Cache"
DetectDir = "AppData\Local\NVIDIA"
RelPaths  = @(
"AppData\Local\NVIDIA\DXCache",
"AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache",
"AppData\Local\NVIDIA\GLCache",
"AppData\Roaming\NVIDIA\ComputeCache"
)
}
@{
Name      = "AMD DX & Vulkan Shader Cache"
DetectDir = "AppData\Local\AMD"
RelPaths  = @(
"AppData\Local\AMD\DxCache",
"AppData\Local\AMD\DxcCache",
"AppData\Local\AMD\VkCache",
"AppData\Local\AMD\GLCache"
)
}
)
$globalCaches = @(
@{ Name = "Battle.net"; DetectDir = "$env:ProgramData\Battle.net";     Path = "$env:ProgramData\Battle.net\Cache" }
@{ Name = "GOG Galaxy"; DetectDir = "$env:ProgramData\GOG.com\Galaxy"; Path = "$env:ProgramData\GOG.com\Galaxy\webcache" }
)
foreach ($prof in (Get-UltixUserProfiles)) {
$usr  = $prof.UserName
$base = $prof.LocalPath
foreach ($browser in $chromiumBrowsers) {
$userDataDir = Join-Path -Path $base -ChildPath $browser.RelUserData
if (-not [System.IO.Directory]::Exists($userDataDir)) { continue }
$profDirs = @(Get-ChildItem -LiteralPath $userDataDir -Directory -Force -ErrorAction SilentlyContinue |
Where-Object { $_.Name -eq "Default" -or $_.Name -like "Profile *" })
if ($profDirs.Count -gt 0) {
$isFirstProf = $true
foreach ($profDir in $profDirs) {
$pName = $profDir.Name
$pFull = $profDir.FullName
$cPaths = [System.Collections.Generic.List[string]]::new()
foreach ($relSub in @("Cache", "Network\Cache", "Code Cache", "GPUCache", "Service Worker\CacheStorage", "Service Worker\ScriptCache")) {
$cPaths.Add("$pFull\$relSub")
}
if ($isFirstProf) {
$cPaths.Add("$userDataDir\ShaderCache")
$cPaths.Add("$userDataDir\GrShaderCache")
$isFirstProf = $false
}
$rules.Add(@{
UIDisplayName = "$($browser.Name) Cache ($usr - $pName)"
Path          = "$pFull\Cache"
Paths         = @($cPaths)
Type          = "Files"
})
}
}
}
foreach ($app in $userCaches) {
$detectFull = Join-Path -Path $base -ChildPath $app.DetectDir
$fullPaths  = @($app.RelPaths | ForEach-Object { Join-Path -Path $base -ChildPath $_ })
$isInstalled = [System.IO.Directory]::Exists($detectFull)
if (-not $isInstalled) {
foreach ($fp in $fullPaths) {
if ([System.IO.Directory]::Exists($fp)) { $isInstalled = $true; break }
}
}
if ($isInstalled) {
$rules.Add(@{
UIDisplayName = "$($app.Name) ($usr)"
Path          = $fullPaths[0]
Paths         = $fullPaths
Type          = "Files"
})
}
}
$ffProfilesPath = "$base\AppData\Local\Mozilla\Firefox\Profiles"
if ([System.IO.Directory]::Exists($ffProfilesPath)) {
$ffFolders = @(Get-ChildItem -LiteralPath $ffProfilesPath -Directory -Force -ErrorAction SilentlyContinue)
foreach ($ff in $ffFolders) {
$ffPaths = @(
"$($ff.FullName)\cache2",
"$($ff.FullName)\startupCache",
"$($ff.FullName)\jumpListCache"
)
$rules.Add(@{
UIDisplayName = "Firefox Cache ($usr - $($ff.Name))"
Path          = $ffPaths[0]
Paths         = $ffPaths
Type          = "Files"
})
}
}
}
foreach ($app in $globalCaches) {
if ([System.IO.Directory]::Exists($app.DetectDir) -or [System.IO.Directory]::Exists($app.Path)) {
$rules.Add(@{ UIDisplayName = "$($app.Name) Cache (Global)"; Path = $app.Path; Paths = @($app.Path); Type = "Files" })
}
}
}
if ($Category -eq "RecycleBin") {
foreach ($drive in (Get-PSDrive -PSProvider FileSystem)) {
$binPath = "$($drive.Root)`$Recycle.Bin"
$rules.Add(@{ UIDisplayName = "Recycle Bin ($($drive.Name):)"; Path = $binPath; Paths = @($binPath); Type = "RecycleBin" })
}
}
$totalRules = $rules.Count
$currentIdx = 0
foreach ($rule in $rules) {
$currentIdx++
if ($null -ne $UltixSync -and $totalRules -gt 0) {
$UltixSync.Progress = [int](($currentIdx / $totalRules) * 100)
}
$isDetected = $false
$sizeMB = 0
$targetList = if ($rule.ContainsKey("Paths") -and $null -ne $rule.Paths) { [string[]]$rule.Paths } else { [string[]]@($rule.Path) }
$bytes = Get-UltixFastSize -TargetPaths $targetList
if ($bytes -gt 0) {
$sizeMB = [math]::Round(($bytes / 1MB), 2)
}
if ($sizeMB -ge 1) {
$isDetected = $true
$displayName = "$($rule.UIDisplayName) [ $sizeMB MB ]"
} else {
$displayName = "$($rule.UIDisplayName) [ Clean ]"
}
$results.Add([PSCustomObject]@{
UIDisplayName = $displayName
IsDetected    = $isDetected
ActionData    = $rule
})
}
return $results
}
function Invoke-InteractiveCleanup {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { return }
Write-GUI " -> Dispatching cleanup worker to background Runspace..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
$purgeDirectory = {
param([string]$RootPath, [hashtable]$Stats)
$walkStack  = [System.Collections.Generic.Stack[string]]::new()
$dirsToTrim = [System.Collections.Generic.Stack[string]]::new()
$walkStack.Push($RootPath)
while ($walkStack.Count -gt 0) {
$curDir = $walkStack.Pop()
try {
foreach ($fPath in [System.IO.Directory]::EnumerateFiles($curDir)) {
try {
$fAttr = [System.IO.File]::GetAttributes($fPath)
if (($fAttr -band ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) -ne 0) {
[System.IO.File]::SetAttributes($fPath, [System.IO.FileAttributes]::Normal)
}
} catch { }
try {
[System.IO.File]::Delete($fPath)
$Stats.Deleted++
} catch {
$Stats.Skipped++
if ([string]::IsNullOrEmpty($Stats.FirstError)) {
$Stats.FirstError = $_.Exception.Message
}
}
}
} catch {
$Stats.Skipped++
if ([string]::IsNullOrEmpty($Stats.FirstError)) {
$Stats.FirstError = $_.Exception.Message
}
}
try {
foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($curDir)) {
$isReparse = $false
try {
$dAttr = [System.IO.File]::GetAttributes($subDir)
$isReparse = (($dAttr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
} catch { }
if ($isReparse) {
try {
[System.IO.Directory]::Delete($subDir, $false)
$Stats.Deleted++
} catch {
$Stats.Skipped++
if ([string]::IsNullOrEmpty($Stats.FirstError)) {
$Stats.FirstError = $_.Exception.Message
}
}
} else {
$walkStack.Push($subDir)
$dirsToTrim.Push($subDir)
}
}
} catch {
$Stats.Skipped++
if ([string]::IsNullOrEmpty($Stats.FirstError)) {
$Stats.FirstError = $_.Exception.Message
}
}
}
while ($dirsToTrim.Count -gt 0) {
$dirPath = $dirsToTrim.Pop()
try {
$dAttr = [System.IO.File]::GetAttributes($dirPath)
$stripMask = ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)
if (($dAttr -band $stripMask) -ne 0) {
$cleanAttr = ($dAttr -band (-bnot $stripMask))
if ($cleanAttr -eq 0) { $cleanAttr = [System.IO.FileAttributes]::Directory }
[System.IO.File]::SetAttributes($dirPath, $cleanAttr)
}
} catch { }
try {
[System.IO.Directory]::Delete($dirPath, $false)
$Stats.Deleted++
} catch {
$stillHasEntries = $false
try {
$enum = [System.IO.Directory]::EnumerateFileSystemEntries($dirPath).GetEnumerator()
try { $stillHasEntries = $enum.MoveNext() } finally { $enum.Dispose() }
} catch {
$stillHasEntries = $false
}
if (-not $stillHasEntries) {
$Stats.Skipped++
if ([string]::IsNullOrEmpty($Stats.FirstError)) {
$Stats.FirstError = $_.Exception.Message
}
}
}
}
}
$total            = $Items.Count
$current          = 0
$totalLockedItems = 0
$totalWarnings    = 0
$servicesToManage = [System.Collections.Generic.List[string]]::new()
$seenSvcNames     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$needCbsTiKill    = $false
foreach ($preItem in $Items) {
$preRule = $preItem.ActionData
if ($null -eq $preRule -or $preRule.Type -ne "Files") { continue }
$grp = if ($preRule.ContainsKey("ServiceGroup")) {
[string]$preRule.ServiceGroup
} elseif ($preRule.UIDisplayName -match "Windows Update|Delivery Optimization") {
"WU"
} else {
"None"
}
if ($grp -eq "WU") {
foreach ($sn in @("dosvc", "bits", "wuauserv")) {
if ($seenSvcNames.Add($sn)) { $servicesToManage.Add($sn) }
}
} elseif ($grp -eq "CBS") {
if ($seenSvcNames.Add("TrustedInstaller")) { $servicesToManage.Add("TrustedInstaller") }
$needCbsTiKill = $true
}
}
$stoppedServices = [System.Collections.Generic.List[string]]::new()
try {
foreach ($svcName in $servicesToManage) {
$svcObj = Get-Service -Name $svcName -ErrorAction SilentlyContinue
if ($null -ne $svcObj) {
$isSvcRunning = ($svcObj.Status -eq 'Running' -or $svcObj.Status -eq 'StartPending')
$svcObj.Dispose()
if ($isSvcRunning) {
$svcStopped = Stop-UltixService -ServiceName $svcName -Module "Z1_Cleanup" -PassThru
if ($svcStopped) {
$stoppedServices.Add($svcName)
} else {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Service '$svcName' did not stop cleanly; held files may be skipped.")
}
}
}
}
}
if ($needCbsTiKill) {
$tiRes = Stop-UltixProcess -Name @("TiWorker") -Module "Z1_Cleanup" -PassThru
if ($tiRes.Found -gt 0) {
if (-not $tiRes.AllTerminated) {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to terminate $($tiRes.Failed)/$($tiRes.Found) TiWorker.exe instance(s); CBS.log may remain locked.")
}
} elseif ($tiRes.Killed -gt 0) {
Start-Sleep -Milliseconds 300
}
}
}
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
}
$rule = $item.ActionData
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue(" -> Purging: $($rule.UIDisplayName)...")
}
try {
if ($rule.Type -eq "EventLogs") {
$channels = @(& wevtutil.exe el 2>$null | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$elExit   = $LASTEXITCODE
$totalCh  = $channels.Count
if ($elExit -ne 0 -or $totalCh -eq 0) {
$totalWarnings++
Write-UltixExpertCommand -CommandText "wevtutil.exe el" -Module "Z1_Cleanup"
Write-UltixExpertResult -OutputText "Failed to enumerate Event Viewer channels (exit code: $elExit)" -ExitCode $(if ($elExit -ne 0) { $elExit } else { 1 }) -Module "Z1_Cleanup"
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to enumerate Event Viewer channels (wevtutil exit code: $elExit).")
}
continue
}
$evStats = @{ Cleared = 0; Rejected = 0 }
try {
[void](Invoke-UltixStep -Command "wevtutil.exe el | ForEach-Object { wevtutil.exe cl `"`$_`" } # Target: $totalCh channels" -Action {
$chIdx = 0
foreach ($ch in $channels) {
$chIdx++
if ($null -ne $UltixSync -and $totalCh -gt 0 -and ($chIdx % 20 -eq 0)) {
$UltixSync.Progress = [int](($chIdx / $totalCh) * 100)
}
$null = & wevtutil.exe cl "$ch" 2>$null
if ($LASTEXITCODE -eq 0) {
$evStats.Cleared++
} else {
$evStats.Rejected++
}
}
if ($evStats.Cleared -eq 0 -and $evStats.Rejected -gt 0) {
throw "Cleared 0/$totalCh channel(s) ($($evStats.Rejected) rejected/protected by OS)"
}
if ($evStats.Rejected -gt 0) {
"Cleared $($evStats.Cleared)/$totalCh channel(s) ($($evStats.Rejected) protected/rejected)"
} else {
"Cleared $($evStats.Cleared)/$totalCh Event Viewer channel(s)"
}
} -Module "Z1_Cleanup")
if ($null -ne $UltixSync) {
if ($evStats.Rejected -gt 0) {
$UltixSync.Logs.Enqueue("    [OK] Cleared $($evStats.Cleared)/$totalCh Event Viewer channel(s) ($($evStats.Rejected) protected/rejected by OS).")
} else {
$UltixSync.Logs.Enqueue("    [OK] Cleared $($evStats.Cleared) Event Viewer channel(s).")
}
}
} catch {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Event Viewer cleanup failed: $($_.Exception.Message)")
}
}
}
elseif ($rule.Type -eq "RecycleBin") {
$path = $rule.Path
if (Test-Path -LiteralPath $path) {
$hasBinEntries = $false
try {
$binEnum = [System.IO.Directory]::EnumerateFileSystemEntries($path).GetEnumerator()
try { $hasBinEntries = $binEnum.MoveNext() } finally { $binEnum.Dispose() }
} catch {
$hasBinEntries = $true
}
if (-not $hasBinEntries) {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] $path is already empty.")
}
continue
}
$aclOk = Grant-UltixDirectoryAdminAccess -TargetPath "$path\*" -Module "Z1_Cleanup" -PassThru
if (-not $aclOk) {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Partial ACL escalation on $path (icacls returned non-zero); proceeding with purge...")
}
}
$dirStats = @{ Deleted = 0; Skipped = 0; FirstError = "" }
try {
[void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$path\*' -Recurse -Force" -Action {
& $purgeDirectory $path $dirStats
if ($dirStats.Skipped -gt 0) {
throw "Partial purge ($path): deleted $($dirStats.Deleted), locked/skipped $($dirStats.Skipped) ($($dirStats.FirstError))"
}
if ($dirStats.Deleted -gt 0) {
"Purged $($dirStats.Deleted) item(s) from NTFS Recycle Bin: $path"
} else {
"NTFS Recycle Bin already empty: $path"
}
} -Module "Z1_Cleanup")
if ($null -ne $UltixSync) {
if ($dirStats.Deleted -gt 0) {
$UltixSync.Logs.Enqueue("    [OK] Purged $($dirStats.Deleted) item(s) from $path.")
} else {
$UltixSync.Logs.Enqueue("    [OK] $path is already empty.")
}
}
} catch {
$totalLockedItems += $dirStats.Skipped
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Partial purge on ${path}: deleted $($dirStats.Deleted), locked/skipped $($dirStats.Skipped) ($($dirStats.FirstError)).")
}
}
}
}
elseif ($rule.Type -eq "Files") {
$targetPaths  = if ($rule.ContainsKey("Paths") -and $null -ne $rule.Paths) { $rule.Paths } else { @($rule.Path) }
$ruleDeleted  = 0
$ruleSkipped  = 0
$ruleFirstErr = ""
foreach ($tPath in $targetPaths) {
if ([string]::IsNullOrWhiteSpace($tPath) -or -not (Test-Path -LiteralPath $tPath)) { continue }
if (Test-Path -LiteralPath $tPath -PathType Leaf) {
try {
[void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$tPath' -Force" -Action {
try { [System.IO.File]::SetAttributes($tPath, [System.IO.FileAttributes]::Normal) } catch { }
Remove-Item -LiteralPath $tPath -Force -ErrorAction Stop
} -SuccessOutput "Deleted file: $tPath" -Module "Z1_Cleanup")
$ruleDeleted++
} catch {
$ruleSkipped++
if ([string]::IsNullOrEmpty($ruleFirstErr)) { $ruleFirstErr = $_.Exception.Message }
}
} else {
$dirStats = @{ Deleted = 0; Skipped = 0; FirstError = "" }
try {
[void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$tPath\*' -Recurse -Force" -Action {
& $purgeDirectory $tPath $dirStats
if ($dirStats.Skipped -gt 0) {
throw "Partial purge ($tPath): deleted $($dirStats.Deleted), locked/skipped $($dirStats.Skipped) ($($dirStats.FirstError))"
}
if ($dirStats.Deleted -gt 0) {
"Emptied directory ($($dirStats.Deleted) item(s)): $tPath"
} else {
"Directory already empty: $tPath"
}
} -Module "Z1_Cleanup")
$ruleDeleted += $dirStats.Deleted
} catch {
$ruleDeleted += $dirStats.Deleted
$ruleSkipped += $dirStats.Skipped
if ([string]::IsNullOrEmpty($ruleFirstErr)) { $ruleFirstErr = $dirStats.FirstError }
}
}
}
if ($ruleSkipped -gt 0) {
$totalLockedItems += $ruleSkipped
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Partial cleanup on $($rule.UIDisplayName): deleted $ruleDeleted, locked/skipped $ruleSkipped ($ruleFirstErr).")
}
} elseif ($null -ne $UltixSync) {
if ($ruleDeleted -gt 0) {
$UltixSync.Logs.Enqueue("    [OK] Purged $ruleDeleted item(s) from $($rule.UIDisplayName).")
} else {
$UltixSync.Logs.Enqueue("    [OK] $($rule.UIDisplayName) is already clean.")
}
}
}
} catch {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Partial lock on $($rule.UIDisplayName): $($_.Exception.Message)")
}
}
}
} finally {
foreach ($svcName in $stoppedServices) {
if ($svcName -ne "TrustedInstaller") {
try {
[void](Invoke-UltixStep -Command "Start-Service -Name '$svcName'" -Action {
Start-Service -Name $svcName -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "Service '$svcName' restored" -Module "Z1_Cleanup")
} catch {
$totalWarnings++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to restore service '$svcName': $($_.Exception.Message)")
}
}
}
}
}
return [PSCustomObject]@{
LockedItems = $totalLockedItems
Warnings    = $totalWarnings
}
} -OnComplete {
param($resObj)
Update-Progress 0
if ($null -ne $resObj -and ($resObj.LockedItems -gt 0 -or $resObj.Warnings -gt 0)) {
Write-GUI " -> Cleanup completed with warnings ($($resObj.LockedItems) locked/skipped item(s), $($resObj.Warnings) warning(s)).`n"
} else {
Write-GUI " -> Cleanup operation completed.`n"
}
}
}
function Get-DriverStoreOrphans_Worker {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$activeOemInfs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$devDrvOut = (pnputil.exe /enum-devices /drivers 2>$null) -join "`n"
if (-not [string]::IsNullOrWhiteSpace($devDrvOut)) {
foreach ($m in [regex]::Matches($devDrvOut, '(?i)\b(oem\d+\.inf)\b')) {
[void]$activeOemInfs.Add($m.Groups[1].Value.ToLowerInvariant())
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }
$boundDeviceIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$enumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
if ($null -ne $enumRoot) {
try {
foreach ($busName in $enumRoot.GetSubKeyNames()) {
$busKey = $enumRoot.OpenSubKey($busName, $false)
if ($null -eq $busKey) { continue }
try {
foreach ($devName in $busKey.GetSubKeyNames()) {
$devKey = $busKey.OpenSubKey($devName, $false)
if ($null -eq $devKey) { continue }
try {
foreach ($instName in $devKey.GetSubKeyNames()) {
$instKey = $devKey.OpenSubKey($instName, $false)
if ($null -eq $instKey) { continue }
try {
$drvLink = [string]$instKey.GetValue("Driver", "")
if (-not [string]::IsNullOrWhiteSpace($drvLink)) {
[void]$boundDeviceIds.Add($drvLink)
}
} finally {
$instKey.Dispose()
}
}
} finally {
$devKey.Dispose()
}
}
} finally {
$busKey.Dispose()
}
}
} finally {
$enumRoot.Dispose()
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 45 }
$alwaysLockClasses = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
[void]$alwaysLockClasses.Add("{e2f84ce7-8efa-411c-aa69-97454ca4cb57}")
[void]$alwaysLockClasses.Add("{5c4c3332-344d-483c-8739-259e934c9cc8}")
$classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class", $false)
if ($null -ne $classRoot) {
try {
foreach ($clsGuid in $classRoot.GetSubKeyNames()) {
$clsKey = $classRoot.OpenSubKey($clsGuid, $false)
if ($null -eq $clsKey) { continue }
try {
$isAlwaysLockedClass = $alwaysLockClasses.Contains($clsGuid)
foreach ($subName in $clsKey.GetSubKeyNames()) {
if ($subName -notmatch '^\d{4}$') { continue }
$subKey = $clsKey.OpenSubKey($subName, $false)
if ($null -eq $subKey) { continue }
try {
$infPath = [string]$subKey.GetValue("InfPath", "")
if ($infPath -match '^(?i)(oem\d+\.inf)$') {
$relDrv = "$clsGuid\$subName"
if ($isAlwaysLockedClass -or $boundDeviceIds.Contains($relDrv)) {
[void]$activeOemInfs.Add($matches[1].ToLowerInvariant())
}
}
} finally {
$subKey.Dispose()
}
}
} finally {
$clsKey.Dispose()
}
}
} finally {
$classRoot.Dispose()
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 55 }
$activePrintFolders = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$printEnvRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Print\Environments", $false)
if ($null -ne $printEnvRoot) {
try {
foreach ($archName in $printEnvRoot.GetSubKeyNames()) {
$driversRoot = $printEnvRoot.OpenSubKey("$archName\Drivers", $false)
if ($null -eq $driversRoot) { continue }
try {
foreach ($verName in $driversRoot.GetSubKeyNames()) {
$verKey = $driversRoot.OpenSubKey($verName, $false)
if ($null -eq $verKey) { continue }
try {
foreach ($prnDrvName in $verKey.GetSubKeyNames()) {
$prnKey = $verKey.OpenSubKey($prnDrvName, $false)
if ($null -eq $prnKey) { continue }
try {
$pInf = [string]$prnKey.GetValue("InfPath", "")
if ($pInf -match '(?i)\b(oem\d+\.inf)\b') {
[void]$activeOemInfs.Add($matches[1].ToLowerInvariant())
} elseif ($pInf -match '(?i)\\DriverStore\\FileRepository\\([^\\]+)') {
[void]$activePrintFolders.Add($matches[1])
}
} finally {
$prnKey.Dispose()
}
}
} finally {
$verKey.Dispose()
}
}
} finally {
$driversRoot.Dispose()
}
}
} finally {
$printEnvRoot.Dispose()
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 65 }
$repoBase  = "$env:SystemRoot\System32\DriverStore\FileRepository"
$oemToRepo = @{}
$drvInfRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\DriverDatabase\DriverInfFiles", $false)
if ($null -ne $drvInfRoot) {
try {
foreach ($infKeyName in $drvInfRoot.GetSubKeyNames()) {
if ($infKeyName -notmatch '^(?i)(oem\d+\.inf)$') { continue }
$infKey = $drvInfRoot.OpenSubKey($infKeyName, $false)
if ($null -eq $infKey) { continue }
try {
$pkgFolder = [string]$infKey.GetValue("", "")
if (-not [string]::IsNullOrWhiteSpace($pkgFolder)) {
$oemKey = $matches[1].ToLowerInvariant()
$oemToRepo[$oemKey] = Join-Path $repoBase $pkgFolder.Trim()
if ($activePrintFolders.Contains($pkgFolder.Trim())) {
[void]$activeOemInfs.Add($oemKey)
}
}
} finally {
$infKey.Dispose()
}
}
} finally {
$drvInfRoot.Dispose()
}
}
$drvDbRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\DriverDatabase\DriverPackages", $false)
if ($null -ne $drvDbRoot) {
try {
foreach ($pkgName in $drvDbRoot.GetSubKeyNames()) {
$pkgKey = $drvDbRoot.OpenSubKey($pkgName, $false)
if ($null -eq $pkgKey) { continue }
try {
$oemVal = [string]$pkgKey.GetValue("", "")
if ($oemVal -match '^(?i)(oem\d+\.inf)$') {
$oemKey = $matches[1].ToLowerInvariant()
if (-not $oemToRepo.ContainsKey($oemKey)) {
$oemToRepo[$oemKey] = Join-Path $repoBase $pkgName
}
if ($activePrintFolders.Contains($pkgName)) {
[void]$activeOemInfs.Add($oemKey)
}
}
} catch {
} finally {
$pkgKey.Dispose()
}
}
} finally {
$drvDbRoot.Dispose()
}
}
$rawPnp = (pnputil.exe /enum-drivers 2>$null) -join "`n"
$blocks = $rawPnp -split "(?:\r?\n){2,}"
$parsedDrivers = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($blk in $blocks) {
if ($blk -notmatch '(?im)^\s*[^:]+:\s*(oem\d+\.inf)\s*$') { continue }
$oemInf = $matches[1].ToLowerInvariant()
$lines = @($blk -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match ':' })
$origInf   = "Unknown.inf"
$provider  = ""
$className = ""
$verDate   = "N/A"
foreach ($ln in $lines) {
$val = ($ln -split ':\s*', 2)[1].Trim()
if ([string]::IsNullOrWhiteSpace($val) -or $val -eq $oemInf) { continue }
elseif ($val -match '^\{[0-9a-fA-F\-]{36}\}$') { continue }
elseif ($origInf -eq "Unknown.inf" -and $val -match '(?i)^[^\\/:*?"<>|]+\.inf$') { $origInf = $val }
elseif ($val -match '^\d{1,4}[/\.\-\s]+\d{1,2}[/\.\-\s]+\d{1,4}\.?\s+[\d\.]+$') { $verDate = $val }
elseif ([string]::IsNullOrEmpty($provider))  { $provider  = $val }
elseif ([string]::IsNullOrEmpty($className)) { $className = $val }
}
$repoDir = $oemToRepo[$oemInf]
if ($origInf -eq "Unknown.inf" -and -not [string]::IsNullOrWhiteSpace($repoDir)) {
$folderLeaf = [System.IO.Path]::GetFileName($repoDir)
if ($folderLeaf -match '(?i)^(.+?\.inf)_[^_]+_[0-9a-f]{16}$') {
$origInf = $matches[1]
}
}
if ([string]::IsNullOrEmpty($provider))  { $provider  = "Unknown" }
if ([string]::IsNullOrEmpty($className)) { $className = "System" }
$bytes  = if (-not [string]::IsNullOrWhiteSpace($repoDir) -and [System.IO.Directory]::Exists($repoDir)) { Get-UltixFastSize -TargetPaths @($repoDir) } else { 0 }
$sizeMB = [math]::Round($bytes / 1MB, 2)
$isActive  = $activeOemInfs.Contains($oemInf)
$statusStr = if ($isActive) { "[ACTIVE - LOCKED]" } else { "[ORPHAN / OLD]" }
$parsedDrivers.Add([PSCustomObject]@{
OemInf        = $oemInf
OriginalInf   = $origInf
Provider      = $provider
DriverClass   = $className
VersionDate   = $verDate
SizeMB        = $sizeMB
SizeDisplay = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0,7:0.00} MB", $sizeMB)
Status        = $statusStr
IsLocked      = $isActive
IsDetected    = (-not $isActive)
UIDisplayName = "$oemInf ($origInf | $provider | $verDate) [ $sizeMB MB ]"
})
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($parsedDrivers | Sort-Object IsLocked, @{Expression="SizeMB"; Descending=$true}, OriginalInf)
}
function Show-DriverStoreSweeper {
param(
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$AuditOnly
)
if ($AuditOnly) {
Write-GUI "--- AUDIT: DriverStore FileRepository (Background Thread) ---"
} else {
Write-GUI " -> Scanning DriverStore FileRepository & PnP bindings (Background Thread)..."
}
Update-Progress 10
$sb = (Get-Command -Name Get-DriverStoreOrphans_Worker).ScriptBlock
$isAudit = $AuditOnly.IsPresent
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$allDrv = @($output | Where-Object { $null -ne $_ })
$orphans = @($allDrv | Where-Object { -not $_.IsLocked })
$totalOrphanMB = [math]::Round((($orphans | Measure-Object -Property SizeMB -Sum).Sum), 2)
if ($isAudit) {
if ($orphans.Count -gt 0) {
foreach ($o in $orphans) {
Write-GUI "  [!] Orphaned Package: $($o.UIDisplayName)"
}
Write-GUI "-> STATUS: $($orphans.Count) orphaned/superseded driver package(s) found (Reclaimable: $totalOrphanMB MB).`n"
} else {
Write-GUI "  [OK] DriverStore is completely clean. Zero orphaned driver packages found.`n"
}
return
}
if ($allDrv.Count -eq 0) {
Write-GUI "  [OK] No third-party OEM driver packages found in DriverStore.`n"
return
}
$cols = @(
@{ Header = "OEM INF";      Property = "OemInf";      Width = 95  }
@{ Header = "Status";       Property = "Status";      Width = 145 }
@{ Header = "Size";         Property = "SizeDisplay"; Width = 95  }
@{ Header = "Original INF"; Property = "OriginalInf"; Width = 145 }
@{ Header = "Provider";     Property = "Provider";    Width = 150 }
@{ Header = "Class";        Property = "DriverClass"; Width = 120 }
@{ Header = "Date & Ver";   Property = "VersionDate"; Width = 165 }
)
$res = Show-UltixGridModal -Title "WinUltix - DriverStore Orphan Sweeper (Reclaimable: $totalOrphanMB MB)" `
-Description "Active drivers bound to hardware are locked in RED. Select orphaned/superseded OEM packages to purge from FileRepository." `
-Data $allDrv -Columns $cols -PrimaryButtonText "Delete Selected Orphans (pnputil)"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> DriverStore cleanup cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
param([array]$Selected)
$total          = $Selected.Count
$cur            = 0
[double]$freedMB = 0
$removedCount   = 0
$rebootCount    = 0
$skippedCount   = 0
foreach ($drv in $Selected) {
$cur++
if ($null -ne $UltixSync) { $UltixSync.Progress = [int](($cur / $total) * 100) }
if ($drv.IsLocked) { continue }
$UltixSync.Logs.Enqueue(" -> Deleting DriverStore package: $($drv.OemInf) ($($drv.OriginalInf) - $($drv.SizeDisplay.Trim()))...")
try {
$pnpExit = Invoke-UltixExe -FilePath "pnputil.exe" -Arguments @("/delete-driver", $drv.OemInf) -Module "Z1_Cleanup"
if ($pnpExit -eq 0) {
$freedMB += $drv.SizeMB
$removedCount++
$UltixSync.Logs.Enqueue("    [OK] Purged $($drv.OemInf) from DriverStore.")
} elseif ($pnpExit -eq 3010) {
$freedMB += $drv.SizeMB
$removedCount++
$rebootCount++
Set-UltixRebootRequired -Reason "DriverStore Cleanup"
$UltixSync.Logs.Enqueue("    [OK] Purged $($drv.OemInf) from DriverStore (Exit 3010: Reboot required to finalize removal).")
} else {
$skippedCount++
$UltixSync.Logs.Enqueue("    [!] OS protected / failed to remove $($drv.OemInf) (pnputil exit code: $pnpExit). Skipped.")
}
} catch {
$skippedCount++
$UltixSync.Logs.Enqueue("    [!] Failed to invoke pnputil for $($drv.OemInf): $($_.Exception.Message)")
}
}
return [PSCustomObject]@{
ReclaimedMB = [math]::Round($freedMB, 2)
Removed     = $removedCount
RebootReq   = $rebootCount
Skipped     = $skippedCount
}
} -OnComplete ({
param($resObj)
Update-Progress 0
if ($null -eq $resObj) {
Write-GUI " -> DriverStore sweep completed.`n"
return
}
$rbNote = if ($resObj.RebootReq -gt 0) { " | Reboot required for $($resObj.RebootReq) package(s)" } else { "" }
$skNote = if ($resObj.Skipped -gt 0) { " | Skipped: $($resObj.Skipped)" } else { "" }
Write-GUI " -> DriverStore sweep completed. Purged: $($resObj.Removed) ($($resObj.ReclaimedMB) MB reclaimed$skNote$rbNote).`n"
}.GetNewClosure())
}.GetNewClosure())
}
function Get-InstallerOrphans_Worker {
if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }
$installerDir = "$env:windir\Installer"
if (-not [System.IO.Directory]::Exists($installerDir)) { return @() }
$activePackages = @{}
$patchLookup    = @{}
$activePatchIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$userDataRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\UserData", $false)
if ($null -ne $userDataRoot) {
try {
foreach ($sidName in $userDataRoot.GetSubKeyNames()) {
$sidKey = $userDataRoot.OpenSubKey($sidName, $false)
if ($null -eq $sidKey) { continue }
try {
$patchesKey = $sidKey.OpenSubKey("Patches", $false)
if ($null -ne $patchesKey) {
try {
foreach ($patchId in $patchesKey.GetSubKeyNames()) {
$pKey = $patchesKey.OpenSubKey($patchId, $false)
if ($null -eq $pKey) { continue }
try {
$lp = [string]$pKey.GetValue("LocalPackage", "")
if (-not [string]::IsNullOrWhiteSpace($lp)) {
$dn = [string]$pKey.GetValue("DisplayName", "")
$patchLookup[$patchId] = [PSCustomObject]@{
Path = $lp.Trim()
Name = if (-not [string]::IsNullOrWhiteSpace($dn)) { $dn } else { "Registered OS/App Patch" }
}
}
} finally {
$pKey.Dispose()
}
}
} finally {
$patchesKey.Dispose()
}
}
$prodsKey = $sidKey.OpenSubKey("Products", $false)
if ($null -ne $prodsKey) {
try {
foreach ($prodGuid in $prodsKey.GetSubKeyNames()) {
$prodKey = $prodsKey.OpenSubKey($prodGuid, $false)
if ($null -eq $prodKey) { continue }
try {
$instPropKey = $prodKey.OpenSubKey("InstallProperties", $false)
if ($null -ne $instPropKey) {
try {
$lp = [string]$instPropKey.GetValue("LocalPackage", "")
if (-not [string]::IsNullOrWhiteSpace($lp)) {
$dn   = [string]$instPropKey.GetValue("DisplayName", "")
$pub  = [string]$instPropKey.GetValue("Publisher", "")
$leaf = [System.IO.Path]::GetFileName($lp.Trim()).ToLowerInvariant()
$activePackages[$leaf] = [PSCustomObject]@{
ProductName = if (-not [string]::IsNullOrWhiteSpace($dn))  { $dn }  else { "Installed MSI Product" }
Publisher   = if (-not [string]::IsNullOrWhiteSpace($pub)) { $pub } else { "Microsoft / OEM" }
}
}
} finally {
$instPropKey.Dispose()
}
}
$prodPatchesKey = $prodKey.OpenSubKey("Patches", $false)
if ($null -ne $prodPatchesKey) {
try {
foreach ($boundPatchId in $prodPatchesKey.GetSubKeyNames()) {
[void]$activePatchIds.Add($boundPatchId)
}
} finally {
$prodPatchesKey.Dispose()
}
}
} finally {
$prodKey.Dispose()
}
}
} finally {
$prodsKey.Dispose()
}
}
} finally {
$sidKey.Dispose()
}
}
} finally {
$userDataRoot.Dispose()
}
}
foreach ($patchId in $activePatchIds) {
if ($patchLookup.ContainsKey($patchId)) {
$pInfo = $patchLookup[$patchId]
$leaf  = [System.IO.Path]::GetFileName($pInfo.Path).ToLowerInvariant()
if (-not $activePackages.ContainsKey($leaf)) {
$activePackages[$leaf] = [PSCustomObject]@{
ProductName = $pInfo.Name
Publisher   = "Active MSP Patch"
}
}
}
}
foreach ($uninstSubPath in @("SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall", "SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")) {
$uninstRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($uninstSubPath, $false)
if ($null -eq $uninstRoot) { continue }
try {
foreach ($uName in $uninstRoot.GetSubKeyNames()) {
$uKey = $uninstRoot.OpenSubKey($uName, $false)
if ($null -eq $uKey) { continue }
try {
$lp = [string]$uKey.GetValue("LocalPackage", "")
if (-not [string]::IsNullOrWhiteSpace($lp)) {
$leaf = [System.IO.Path]::GetFileName($lp.Trim()).ToLowerInvariant()
if (-not $activePackages.ContainsKey($leaf)) {
$dn  = [string]$uKey.GetValue("DisplayName", "")
$pub = [string]$uKey.GetValue("Publisher", "")
$activePackages[$leaf] = [PSCustomObject]@{
ProductName = if (-not [string]::IsNullOrWhiteSpace($dn))  { $dn }  else { $uName }
Publisher   = if (-not [string]::IsNullOrWhiteSpace($pub)) { $pub } else { "Installed App" }
}
}
}
} finally {
$uKey.Dispose()
}
}
} finally {
$uninstRoot.Dispose()
}
}
foreach ($prof in (Get-UltixUserProfiles)) {
if (-not $prof.IsHiveLoaded -or $prof.SID -notmatch '^S-1-5-21-') { continue }
foreach ($uRel in @("Software\Microsoft\Windows\CurrentVersion\Uninstall", "Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")) {
$uUserRoot = [Microsoft.Win32.Registry]::Users.OpenSubKey("$($prof.SID)\$uRel", $false)
if ($null -eq $uUserRoot) { continue }
try {
foreach ($uName in $uUserRoot.GetSubKeyNames()) {
$uKey = $uUserRoot.OpenSubKey($uName, $false)
if ($null -eq $uKey) { continue }
try {
$lp = [string]$uKey.GetValue("LocalPackage", "")
if (-not [string]::IsNullOrWhiteSpace($lp)) {
$leaf = [System.IO.Path]::GetFileName($lp.Trim()).ToLowerInvariant()
if (-not $activePackages.ContainsKey($leaf)) {
$dn  = [string]$uKey.GetValue("DisplayName", "")
$pub = [string]$uKey.GetValue("Publisher", "")
$activePackages[$leaf] = [PSCustomObject]@{
ProductName = if (-not [string]::IsNullOrWhiteSpace($dn))  { $dn }  else { $uName }
Publisher   = if (-not [string]::IsNullOrWhiteSpace($pub)) { $pub } else { "Installed User App" }
}
}
}
} finally {
$uKey.Dispose()
}
}
} finally {
$uUserRoot.Dispose()
}
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 40 }
$files = @(Get-ChildItem -LiteralPath $installerDir -File -Force -ErrorAction SilentlyContinue |
Where-Object { $_.Extension -match '^\.(?i)(msi|msp)$' })
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$wiCom = $null
try {
try { $wiCom = New-Object -ComObject WindowsInstaller.Installer -ErrorAction SilentlyContinue } catch { }
$totalFiles = [math]::Max(1, $files.Count)
$idx = 0
foreach ($file in $files) {
$idx++
if ($null -ne $UltixSync -and ($idx % 15 -eq 0 -or $idx -eq $totalFiles)) {
$UltixSync.Progress = 40 + [int](($idx / $totalFiles) * 55)
}
$leafLower = $file.Name.ToLowerInvariant()
$sizeMB    = [math]::Round($file.Length / 1MB, 2)
if ($sizeMB -lt 0.05) { continue }
$isActive = $activePackages.ContainsKey($leafLower)
$prodName = "Orphaned Installer Package"
$pubName  = "Unknown Vendor"
if ($isActive) {
$prodName = $activePackages[$leafLower].ProductName
$pubName  = $activePackages[$leafLower].Publisher
} elseif ($null -ne $wiCom) {
$sumInfo = $null
try {
$sumInfo = $wiCom.SummaryInformation($file.FullName, 0)
$subj = [string]$sumInfo.Property(3)
$auth = [string]$sumInfo.Property(4)
if (-not [string]::IsNullOrWhiteSpace($subj)) { $prodName = $subj.Trim() }
if (-not [string]::IsNullOrWhiteSpace($auth)) { $pubName  = $auth.Trim() }
} catch {
} finally {
if ($null -ne $sumInfo) {
[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($sumInfo)
}
}
}
$statusTag = if ($isActive) { "[ACTIVE - LOCKED]" } else { "[ORPHAN / SAFE]" }
$results.Add([PSCustomObject]@{
FileName      = $file.Name
Status        = $statusTag
SizeMB        = $sizeMB
SizeDisplay = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0,7:0.00} MB", $sizeMB)
ProductName   = $prodName
Publisher     = $pubName
FullPath      = $file.FullName
IsDirectory   = $false
IsLocked      = $isActive
IsDetected    = (-not $isActive)
UIDisplayName = "$($file.Name) ($prodName | $pubName) [ $sizeMB MB ]"
})
}
} finally {
if ($null -ne $wiCom) {
[void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($wiCom)
}
}
$patchCacheDir = "$installerDir\`$PatchCache`$\Managed"
if ([System.IO.Directory]::Exists($patchCacheDir)) {
$pcBytes = Get-UltixFastSize -TargetPaths @($patchCacheDir)
$pcMB    = [math]::Round($pcBytes / 1MB, 2)
if ($pcMB -ge 1.0) {
$results.Add([PSCustomObject]@{
FileName      = "`$PatchCache`$"
Status        = "[ORPHAN / CACHE]"
SizeMB        = $pcMB
SizeDisplay   = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0,7:0.00} MB", $pcMB)
ProductName   = "Windows Installer Baseline RTM Patch Cache (Safe to empty)"
Publisher     = "Microsoft Corporation"
FullPath      = $patchCacheDir
IsDirectory   = $true
IsLocked      = $false
IsDetected    = $true
UIDisplayName = "`$PatchCache`$\Managed (Baseline RTM Cache) [ $pcMB MB ]"
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($results | Sort-Object IsLocked, @{Expression="SizeMB"; Descending=$true}, ProductName)
}
function Show-InstallerSweeper {
param(
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$AuditOnly
)
if ($AuditOnly) {
Write-GUI "--- AUDIT: Windows Installer (C:\Windows\Installer) Orphans ---"
} else {
Write-GUI " -> Auditing C:\Windows\Installer packages & UserData bindings (Background Thread)..."
}
Update-Progress 10
$sb = (Get-Command -Name Get-InstallerOrphans_Worker).ScriptBlock
$isAudit = $AuditOnly.IsPresent
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$allItems = @($output | Where-Object { $null -ne $_ })
$orphans = @($allItems | Where-Object { -not $_.IsLocked })
$totalOrphanMB = [math]::Round((($orphans | Measure-Object -Property SizeMB -Sum).Sum), 2)
if ($isAudit) {
if ($orphans.Count -gt 0) {
foreach ($o in $orphans) {
Write-GUI "  [!] Orphaned MSI/MSP: $($o.UIDisplayName)"
}
Write-GUI "-> STATUS: $($orphans.Count) orphaned installer package(s) found (Reclaimable: $totalOrphanMB MB).`n"
} else {
Write-GUI "  [OK] C:\Windows\Installer has zero orphaned packages.`n"
}
return
}
if ($allItems.Count -eq 0) {
Write-GUI "  [OK] No MSI/MSP packages found in C:\Windows\Installer.`n"
return
}
$cols = @(
@{ Header = "Package";      Property = "FileName";    Width = 110 }
@{ Header = "Status";       Property = "Status";      Width = 145 }
@{ Header = "Size";         Property = "SizeDisplay"; Width = 95  }
@{ Header = "Product Name"; Property = "ProductName"; Width = 335 }
@{ Header = "Publisher";    Property = "Publisher";   Width = 175 }
)
$res = Show-UltixGridModal -Title "WinUltix - Windows Installer (MSI/MSP) Orphan Sweeper (Reclaimable: $totalOrphanMB MB)" `
-Description "Active MSI/MSP packages required for app uninstallation are locked in RED. Select orphaned packages to permanently delete." `
-Data $allItems -Columns $cols -PrimaryButtonText "Purge Selected Orphans"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Windows Installer cleanup cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
param([array]$Selected)
$total           = $Selected.Count
$cur             = 0
[double]$freedMB = 0
$failedItems     = 0
foreach ($pkg in $Selected) {
$cur++
if ($null -ne $UltixSync) { $UltixSync.Progress = [int](($cur / $total) * 100) }
if ($pkg.IsLocked) { continue }
$cmdLogged = $false
$cmdClosed = $false
try {
if ($pkg.IsDirectory) {
Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$($pkg.FullPath)\*' -Recurse -Force" -Module "Z1_Cleanup"
$cmdLogged = $true
$pcDeleted    = 0
$pcSkipped    = 0
[int64]$pcBytes = 0
$pcFirstErr   = ""
$walkStack  = [System.Collections.Generic.Stack[string]]::new()
$dirsToTrim = [System.Collections.Generic.Stack[string]]::new()
$walkStack.Push($pkg.FullPath)
while ($walkStack.Count -gt 0) {
$curDir = $walkStack.Pop()
try {
foreach ($fPath in [System.IO.Directory]::EnumerateFiles($curDir)) {
$fLen = [int64]0
try { $fLen = ([System.IO.FileInfo]::new($fPath)).Length } catch { }
try { [System.IO.File]::SetAttributes($fPath, [System.IO.FileAttributes]::Normal) } catch { }
try {
[System.IO.File]::Delete($fPath)
$pcDeleted++
$pcBytes += $fLen
} catch {
$pcSkipped++
if ([string]::IsNullOrEmpty($pcFirstErr)) { $pcFirstErr = $_.Exception.Message }
}
}
} catch {
$pcSkipped++
if ([string]::IsNullOrEmpty($pcFirstErr)) { $pcFirstErr = $_.Exception.Message }
}
try {
foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($curDir)) {
$isReparse = $false
try {
$isReparse = (([System.IO.File]::GetAttributes($subDir) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
} catch { }
if ($isReparse) {
try {
[System.IO.Directory]::Delete($subDir, $false)
$pcDeleted++
} catch {
$pcSkipped++
if ([string]::IsNullOrEmpty($pcFirstErr)) { $pcFirstErr = $_.Exception.Message }
}
} else {
$walkStack.Push($subDir)
$dirsToTrim.Push($subDir)
}
}
} catch {
$pcSkipped++
if ([string]::IsNullOrEmpty($pcFirstErr)) { $pcFirstErr = $_.Exception.Message }
}
}
while ($dirsToTrim.Count -gt 0) {
$dPath = $dirsToTrim.Pop()
try {
$dAttr = [System.IO.File]::GetAttributes($dPath)
if (($dAttr -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
$cleanAttr = ($dAttr -band (-bnot [System.IO.FileAttributes]::ReadOnly))
if ($cleanAttr -eq 0) { $cleanAttr = [System.IO.FileAttributes]::Directory }
[System.IO.File]::SetAttributes($dPath, $cleanAttr)
}
} catch { }
try {
[System.IO.Directory]::Delete($dPath, $false)
$pcDeleted++
} catch {
$stillHasEntries = $false
try {
$enum = [System.IO.Directory]::EnumerateFileSystemEntries($dPath).GetEnumerator()
try { $stillHasEntries = $enum.MoveNext() } finally { $enum.Dispose() }
} catch {
$stillHasEntries = $false
}
if (-not $stillHasEntries) {
$pcSkipped++
if ([string]::IsNullOrEmpty($pcFirstErr)) { $pcFirstErr = $_.Exception.Message }
}
}
}
$actualMB = [math]::Round($pcBytes / 1MB, 2)
$freedMB += $actualMB
if ($pcSkipped -gt 0) {
$failedItems++
Write-UltixExpertResult -OutputText "Partial purge ($($pkg.FullPath)): deleted $pcDeleted ($actualMB MB), locked/skipped $pcSkipped ($pcFirstErr)" -ExitCode 1 -Module "Z1_Cleanup"
$cmdClosed = $true
$UltixSync.Logs.Enqueue("    [!] Partial purge on Windows Installer `$PatchCache`$: deleted $pcDeleted item(s) ($actualMB MB), locked/skipped $pcSkipped ($pcFirstErr).")
} else {
Write-UltixExpertResult -OutputText "Purged $($pkg.FullPath) ($pcDeleted item(s), $actualMB MB)" -ExitCode 0 -Module "Z1_Cleanup"
$cmdClosed = $true
$UltixSync.Logs.Enqueue("    [OK] Purged Windows Installer `$PatchCache`$ ($pcDeleted item(s), $actualMB MB reclaimed).")
}
} elseif (Test-Path -LiteralPath $pkg.FullPath -PathType Leaf) {
Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$($pkg.FullPath)' -Force" -Module "Z1_Cleanup"
$cmdLogged = $true
try { [System.IO.File]::SetAttributes($pkg.FullPath, [System.IO.FileAttributes]::Normal) } catch { }
Remove-Item -LiteralPath $pkg.FullPath -Force -ErrorAction Stop
Write-UltixExpertResult -OutputText "Deleted $($pkg.FileName) ($($pkg.SizeDisplay.Trim()))" -ExitCode 0 -Module "Z1_Cleanup"
$cmdClosed = $true
$freedMB += $pkg.SizeMB
$UltixSync.Logs.Enqueue("    [OK] Deleted orphaned $($pkg.FileName) ($($pkg.ProductName) - $($pkg.SizeDisplay.Trim())).")
}
} catch {
$failedItems++
if ($cmdLogged -and -not $cmdClosed) {
Write-UltixExpertResult -OutputText "Locked/Skipped $($pkg.FileName): $($_.Exception.Message)" -ExitCode 1 -Module "Z1_Cleanup"
}
$UltixSync.Logs.Enqueue("    [!] Locked/Skipped $($pkg.FileName): $($_.Exception.Message)")
}
}
return [PSCustomObject]@{
ReclaimedMB = [math]::Round($freedMB, 2)
FailedItems = $failedItems
}
} -OnComplete ({
param($resObj)
Update-Progress 0
if ($null -eq $resObj) {
Write-GUI " -> Windows Installer sweep completed.`n"
return
}
if ($resObj.FailedItems -gt 0) {
Write-GUI " -> Windows Installer sweep completed with warnings. Reclaimed: $($resObj.ReclaimedMB) MB ($($resObj.FailedItems) item(s) locked/partial).`n"
} else {
Write-GUI " -> Windows Installer sweep completed. Reclaimed: $($resObj.ReclaimedMB) MB.`n"
}
}.GetNewClosure())
}.GetNewClosure())
}
function Get-RegistryOrphans_Worker {
if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }
$orphans = [System.Collections.Generic.List[PSCustomObject]]::new()
$readyDrives = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($drv in ([System.IO.DriveInfo]::GetDrives())) {
if ($drv.IsReady) { [void]$readyDrives.Add($drv.Name.Substring(0, 1)) }
}
function Test-IsOrphanedDiskPath {
param([string]$RawPath, [switch]$IsDirectory)
if ([string]::IsNullOrWhiteSpace($RawPath)) { return $false }
$clean = [System.Environment]::ExpandEnvironmentVariables($RawPath.Trim().Trim('"')).Trim()
$clean = $clean -replace '^(\\\\\?\\|\\\?\?\\)', ''
if ($clean -notmatch '^([a-zA-Z]):\\') { return $false }
$driveLetter = $matches[1]
if (-not $readyDrives.Contains($driveLetter)) { return $false }
if ($clean -match '(?i)^[a-z]:\\Windows(\\|$)' -or $clean -match '(?i)\\WindowsApps\\') { return $false }
if ($IsDirectory) {
return (-not [System.IO.Directory]::Exists($clean))
} else {
return (-not [System.IO.File]::Exists($clean))
}
}
$fwPath = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules"
if (Test-Path -LiteralPath $fwPath) {
$fwKey = Get-Item -LiteralPath $fwPath -ErrorAction SilentlyContinue
if ($null -ne $fwKey) {
try {
foreach ($valName in $fwKey.Property) {
$ruleStr = [string]$fwKey.GetValue($valName)
if ($ruleStr -match '\|App=([^|]+)\|') {
$appPath = $matches[1]
if (Test-IsOrphanedDiskPath -RawPath $appPath) {
$ruleTitle = if ($ruleStr -match '\|Name=([^|]+)\|') { $matches[1] } else { $valName }
$orphans.Add([PSCustomObject]@{
Category      = "[Firewall Rule]"
TargetName    = $ruleTitle
MissingPath   = $appPath
RegPath       = $fwPath
ValueName     = $valName
RawValueData  = $ruleStr
ValueKind     = "String"
EntryType     = "Value"
IsDetected    = $true
UIDisplayName = "[Firewall Rule] $ruleTitle -> $appPath"
})
}
}
}
} finally { $fwKey.Dispose() }
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }
$compatKeys = @(
"HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Compatibility Assistant\Store",
"HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers",
"HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers"
)
foreach ($cPath in $compatKeys) {
if (-not (Test-Path -LiteralPath $cPath)) { continue }
$cKey = Get-Item -LiteralPath $cPath -ErrorAction SilentlyContinue
if ($null -ne $cKey) {
try {
foreach ($valName in $cKey.Property) {
if (Test-IsOrphanedDiskPath -RawPath $valName) {
$leaf   = [System.IO.Path]::GetFileName($valName)
$rawObj = $cKey.GetValue($valName)
$vKind  = if ($rawObj -is [byte[]]) { "Binary" } else { "String" }
$vData  = if ($rawObj -is [byte[]]) { [Convert]::ToBase64String($rawObj) } else { [string]$rawObj }
$orphans.Add([PSCustomObject]@{
Category      = "[AppCompat Cache]"
TargetName    = $leaf
MissingPath   = $valName
RegPath       = $cPath
ValueName     = $valName
RawValueData  = $vData
ValueKind     = $vKind
EntryType     = "Value"
IsDetected    = $true
UIDisplayName = "[AppCompat Cache] $leaf -> $valName"
})
}
}
} finally { $cKey.Dispose() }
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 55 }
$dxPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
if (Test-Path -LiteralPath $dxPath) {
$dxKey = Get-Item -LiteralPath $dxPath -ErrorAction SilentlyContinue
if ($null -ne $dxKey) {
try {
foreach ($valName in $dxKey.Property) {
if ($valName -eq "DirectXUserGlobalSettings") { continue }
if (Test-IsOrphanedDiskPath -RawPath $valName) {
$leaf = [System.IO.Path]::GetFileName($valName)
$orphans.Add([PSCustomObject]@{
Category      = "[GPU Preference]"
TargetName    = $leaf
MissingPath   = $valName
RegPath       = $dxPath
ValueName     = $valName
RawValueData  = [string]$dxKey.GetValue($valName)
ValueKind     = "String"
EntryType     = "Value"
IsDetected    = $true
UIDisplayName = "[GPU Preference] $leaf -> $valName"
})
}
}
} finally { $dxKey.Dispose() }
}
}
$sharedDllPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\SharedDlls"
if (Test-Path -LiteralPath $sharedDllPath) {
$sdKey = Get-Item -LiteralPath $sharedDllPath -ErrorAction SilentlyContinue
if ($null -ne $sdKey) {
try {
foreach ($valName in $sdKey.Property) {
if (Test-IsOrphanedDiskPath -RawPath $valName) {
$leaf = [System.IO.Path]::GetFileName($valName)
$orphans.Add([PSCustomObject]@{
Category      = "[SharedDLLs]"
TargetName    = $leaf
MissingPath   = $valName
RegPath       = $sharedDllPath
ValueName     = $valName
RawValueData  = [string]$sdKey.GetValue($valName)
ValueKind     = "DWord"
EntryType     = "Value"
IsDetected    = $true
UIDisplayName = "[SharedDLLs] $leaf -> $valName"
})
}
}
} finally { $sdKey.Dispose() }
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 80 }
$msiFoldersPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer\Folders"
if (Test-Path -LiteralPath $msiFoldersPath) {
$mfKey = Get-Item -LiteralPath $msiFoldersPath -ErrorAction SilentlyContinue
if ($null -ne $mfKey) {
try {
foreach ($valName in $mfKey.Property) {
if ($valName -match '(?i)\\Microsoft\\|\\Common Files\\|\\Windows\\') { continue }
if (Test-IsOrphanedDiskPath -RawPath $valName -IsDirectory) {
$dirName = [System.IO.Path]::GetFileName($valName.TrimEnd('\'))
$orphans.Add([PSCustomObject]@{
Category      = "[MSI Folder Ref]"
TargetName    = $dirName
MissingPath   = $valName
RegPath       = $msiFoldersPath
ValueName     = $valName
RawValueData  = [string]$mfKey.GetValue($valName)
ValueKind     = "String"
EntryType     = "Value"
IsDetected    = $true
UIDisplayName = "[MSI Folder Ref] $dirName -> $valName"
})
}
}
} finally { $mfKey.Dispose() }
}
}
foreach ($apRoot in @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths", "HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths")) {
if (-not (Test-Path -LiteralPath $apRoot)) { continue }
foreach ($sub in (Get-ChildItem -LiteralPath $apRoot -ErrorAction SilentlyContinue)) {
try {
$defVal = [string]$sub.GetValue("")
if ([string]::IsNullOrWhiteSpace($defVal)) { continue }
$exePath = [System.Environment]::ExpandEnvironmentVariables($defVal.Trim()).Trim()
if ($exePath -match '^"([^"]+)"') {
$exePath = $matches[1]
} elseif ($exePath -match '(?i)^(.+?\.(?:exe|com|bat|cmd|msc))(?:$|\s)') {
$exePath = $matches[1]
} else {
$exePath = $exePath.Trim('"')
}
if (Test-IsOrphanedDiskPath -RawPath $exePath) {
$extraProps = @{}
foreach ($pName in $sub.Property) {
if (-not [string]::IsNullOrEmpty($pName) -and $pName -ne "(Default)") {
$extraProps[$pName] = [string]$sub.GetValue($pName)
}
}
$cleanRegPath = $sub.PSPath -replace '^Microsoft\.PowerShell\.Core\\', ''
$orphans.Add([PSCustomObject]@{
Category      = "[App Paths]"
TargetName    = $sub.PSChildName
MissingPath   = $exePath
RegPath       = $cleanRegPath
ValueName     = "(Default)"
RawValueData  = $defVal
SubValues     = $extraProps
ValueKind     = "String"
EntryType     = "SubKey"
IsDetected    = $true
UIDisplayName = "[App Paths] $($sub.PSChildName) -> $exePath"
})
}
} catch {
} finally {
$sub.Dispose()
}
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($orphans | Sort-Object Category, TargetName)
}
function Show-RegistryOrphanSweeper {
param(
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$AuditOnly
)
if ($AuditOnly) {
Write-GUI "--- AUDIT: Surgical Registry Orphan Sweeper (Background Thread) ---"
} else {
Write-GUI " -> Scanning Firewall, AppCompat, DirectX GPU, SharedDLLs & AppPaths for dead file paths..."
}
Update-Progress 10
$sb = (Get-Command -Name Get-RegistryOrphans_Worker).ScriptBlock
$isAudit = $AuditOnly.IsPresent
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$orphans = @($output | Where-Object { $null -ne $_ })
if ($isAudit) {
if ($orphans.Count -gt 0) {
$grouped = $orphans | Group-Object Category
foreach ($g in $grouped) {
Write-GUI "  [!] $($g.Name): $($g.Count) orphaned registry reference(s)"
}
Write-GUI "-> STATUS: $($orphans.Count) total orphaned registry path reference(s) detected.`n"
} else {
Write-GUI "  [OK] Zero orphaned path references found in registry.`n"
}
return
}
$cols = @(
@{ Header = "Category";            Property = "Category";    Width = 145 }
@{ Header = "Application / Entry"; Property = "TargetName";  Width = 210 }
@{ Header = "Missing Disk Path";   Property = "MissingPath"; Width = 500 }
)
$res = Show-UltixGridModal -Title "WinUltix - Surgical Registry Orphan Sweeper ($($orphans.Count) Orphans)" `
-Description "100% path-verified registry orphans left behind by uninstalled apps/games. You will choose where to save the JSON backup before purging, or click 'Restore Backup (JSON)...' to import an existing backup." `
-Data $orphans -Columns $cols -PrimaryButtonText "Purge Selected Orphans..." -SecondaryButtonText "Restore Backup (JSON)..." -SecondaryAlwaysEnabled
if ($null -eq $res) {
Write-GUI " -> Registry orphan sweep cancelled.`n"
return
}
if ($res.Action -eq "Secondary") {
$ofd = New-Object System.Windows.Forms.OpenFileDialog
$ofd.Filter = "WinUltix Registry Backup (*.json)|*.json"
$ofd.Title = "Select Registry Orphans JSON Backup to Restore"
$ofd.InitialDirectory = [Environment]::GetFolderPath("Desktop")
$selectedBackup = $null
try {
if ($ofd.ShowDialog($global:form) -eq [System.Windows.Forms.DialogResult]::OK) {
$selectedBackup = $ofd.FileName
}
} finally {
$ofd.Dispose()
}
if ([string]::IsNullOrWhiteSpace($selectedBackup) -or -not (Test-Path -LiteralPath $selectedBackup)) {
Write-GUI " -> Registry backup restore cancelled.`n"
return
}
Write-GUI " -> Restoring registry backup in background thread: $selectedBackup..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($selectedBackup) -ScriptBlock {
param([string]$BackupFile)
$bData    = @(Get-Content -LiteralPath $BackupFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
$total    = [math]::Max(1, $bData.Count)
$cur      = 0
$restored = 0
$skipped  = 0
foreach ($entry in $bData) {
$cur++
if ($null -ne $UltixSync -and ($cur % 10 -eq 0 -or $cur -eq $total)) {
$UltixSync.Progress = [int](($cur / $total) * 100)
}
if ($null -eq $entry -or [string]::IsNullOrWhiteSpace($entry.RegPath)) { continue }
$expertReported = $false
$entryLabel     = if ($entry.PSObject.Properties.Match("TargetName").Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($entry.TargetName)) {
[string]$entry.TargetName
} else {
[string]$entry.RegPath
}
try {
if ($entry.EntryType -eq "SubKey") {
$expertReported = $true
try {
Set-UltixRegValue -Path $entry.RegPath -Name "(Default)" -Value ([string]$entry.RawValueData) -Type String -Module "Z1_Cleanup"
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
Grant-UltixRegistryKeyAccess -RegistryPath $entry.RegPath
Set-UltixRegValue -Path $entry.RegPath -Name "(Default)" -Value ([string]$entry.RawValueData) -Type String -Module "Z1_Cleanup"
}
if ($entry.PSObject.Properties.Match("SubValues").Count -gt 0 -and $null -ne $entry.SubValues) {
foreach ($sp in $entry.SubValues.PSObject.Properties) {
if ([string]::IsNullOrEmpty($sp.Name) -or $sp.Name -eq "(Default)") { continue }
Set-UltixRegValue -Path $entry.RegPath -Name $sp.Name -Value ([string]$sp.Value) -Type String -Module "Z1_Cleanup"
}
}
$restored++
} else {
if (-not (Test-Path -LiteralPath $entry.RegPath)) {
$expertReported = $true
[void](Invoke-UltixStep -Command "New-Item -Path '$($entry.RegPath)' -Force" -Action {
New-Item -Path $entry.RegPath -Force -ErrorAction Stop | Out-Null
} -SuccessOutput "Created key: $($entry.RegPath)" -Module "Z1_Cleanup")
$expertReported = $false
}
$kind    = if ($entry.PSObject.Properties.Match("ValueKind").Count -gt 0 -and $entry.ValueKind) { [string]$entry.ValueKind } else { "String" }
$regItem = $null
$wKey    = $null
try {
$regItem = Get-Item -LiteralPath $entry.RegPath -ErrorAction Stop
$wKey    = $regItem.OpenSubKey("", $true)
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
if ($null -ne $regItem) { $regItem.Dispose(); $regItem = $null }
Grant-UltixRegistryKeyAccess -RegistryPath $entry.RegPath
$regItem = Get-Item -LiteralPath $entry.RegPath -ErrorAction Stop
$wKey    = $regItem.OpenSubKey("", $true)
} finally {
if ($null -ne $regItem) { $regItem.Dispose() }
}
if ($null -eq $wKey) {
throw [System.IO.IOException]::new("Unable to open writable registry handle for '$($entry.RegPath)'.")
}
try {
if ($kind -eq "Binary" -and -not [string]::IsNullOrWhiteSpace($entry.RawValueData)) {
[byte[]]$bytes = [Convert]::FromBase64String([string]$entry.RawValueData)
$expertReported = $true
[void](Invoke-UltixStep -Command "Set-ItemProperty -LiteralPath '$($entry.RegPath)' -Name '$($entry.ValueName)' -Type Binary -Force" -Action {
$wKey.SetValue([string]$entry.ValueName, $bytes, [Microsoft.Win32.RegistryValueKind]::Binary)
} -SuccessOutput "Restored Binary value '$($entry.ValueName)'" -Module "Z1_Cleanup")
} elseif ($kind -eq "DWord") {
$dw = 1
if ($entry.RawValueData -match '^-?\d+$') {
$parsed64 = [int64]$entry.RawValueData
$dw = if ($parsed64 -gt [int]::MaxValue) {
[BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$parsed64), 0)
} else {
[int]$parsed64
}
}
$expertReported = $true
[void](Invoke-UltixStep -Command "Set-ItemProperty -LiteralPath '$($entry.RegPath)' -Name '$($entry.ValueName)' -Value $dw -Type DWord -Force" -Action {
$wKey.SetValue([string]$entry.ValueName, $dw, [Microsoft.Win32.RegistryValueKind]::DWord)
} -SuccessOutput "Restored DWord value '$($entry.ValueName)' = $dw" -Module "Z1_Cleanup")
} else {
$expertReported = $true
[void](Invoke-UltixStep -Command "Set-ItemProperty -LiteralPath '$($entry.RegPath)' -Name '$($entry.ValueName)' -Type String -Force" -Action {
$wKey.SetValue([string]$entry.ValueName, [string]$entry.RawValueData, [Microsoft.Win32.RegistryValueKind]::String)
} -SuccessOutput "Restored String value '$($entry.ValueName)'" -Module "Z1_Cleanup")
}
$restored++
} finally {
$wKey.Dispose()
}
}
} catch {
$skipped++
if (-not $expertReported) {
Write-UltixExpertCommand -CommandText "Restore-RegistryEntry -LiteralPath '$($entry.RegPath)' -Name '$($entry.ValueName)'" -Module "Z1_Cleanup"
Write-UltixExpertResult -OutputText "Restore skipped: $($_.Exception.Message)" -ExitCode 1 -Module "Z1_Cleanup"
}
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Skipped restore ($entryLabel): $($_.Exception.Message)")
}
}
}
return [PSCustomObject]@{
RestoredCount = $restored
SkippedCount  = $skipped
BackupPath    = $BackupFile
}
} -OnComplete ({
param($resObj)
Update-Progress 0
if ($null -eq $resObj) { return }
if ($resObj.SkippedCount -gt 0) {
Write-GUI " -> [!] Partial restore: restored $($resObj.RestoredCount) entry(s), skipped $($resObj.SkippedCount) locked/invalid entry(s) from: $($resObj.BackupPath)`n"
} else {
Write-GUI " -> [OK] Restored $($resObj.RestoredCount) registry entry(s) from: $($resObj.BackupPath)`n"
}
}.GetNewClosure())
return
}
if ($res.Items.Count -eq 0) { return }
$sfd = New-Object System.Windows.Forms.SaveFileDialog
$sfd.Filter = "WinUltix Registry Backup (*.json)|*.json"
$sfd.Title = "Save Registry Orphans Backup Before Purging"
$sfd.FileName = "WinUltix_RegOrphans_$($env:COMPUTERNAME)_$(Get-Date -Format 'yyyyMMdd_HHmmss').json"
$sfd.InitialDirectory = [Environment]::GetFolderPath("Desktop")
$targetBackupFile = $null
try {
if ($sfd.ShowDialog($global:form) -eq [System.Windows.Forms.DialogResult]::OK) {
$targetBackupFile = $sfd.FileName
}
} finally {
$sfd.Dispose()
}
if ([string]::IsNullOrWhiteSpace($targetBackupFile)) {
Write-GUI " -> Registry orphan purge cancelled (No backup file selected).`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $targetBackupFile) -ScriptBlock {
param([array]$Selected, [string]$BackupPath)
$parentDir = Split-Path -Path $BackupPath -Parent
if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
New-Item -Path $parentDir -ItemType Directory -Force | Out-Null
}
$jsonPayload = @($Selected) | ConvertTo-Json -Depth 4
$jsonPayload | Set-Content -LiteralPath $BackupPath -Encoding UTF8 -Force -ErrorAction Stop
$shadowDir = "$env:LOCALAPPDATA\WinUltix"
if (-not (Test-Path -LiteralPath $shadowDir)) { New-Item -Path $shadowDir -ItemType Directory -Force | Out-Null }
$jsonPayload | Set-Content -LiteralPath "$shadowDir\RegOrphans_LastBackup.json" -Encoding UTF8 -Force -ErrorAction SilentlyContinue
$total   = $Selected.Count
$cur     = 0
$removed = 0
$skipped = 0
foreach ($item in $Selected) {
$cur++
if ($null -ne $UltixSync -and ($cur % 10 -eq 0 -or $cur -eq $total)) {
$UltixSync.Progress = [int](($cur / $total) * 100)
}
$expertReported = $false
try {
if ($item.EntryType -eq "SubKey") {
if (Test-Path -LiteralPath $item.RegPath) {
$expertReported = $true
try {
Remove-UltixRegItem -Path $item.RegPath -Module "Z1_Cleanup"
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
Grant-UltixRegistryKeyAccess -RegistryPath $item.RegPath
Remove-UltixRegItem -Path $item.RegPath -Module "Z1_Cleanup"
}
$removed++
}
} else {
$regItem = $null
$wKey    = $null
try {
$regItem = Get-Item -LiteralPath $item.RegPath -ErrorAction Stop
$wKey    = $regItem.OpenSubKey("", $true)
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
if ($null -ne $regItem) { $regItem.Dispose(); $regItem = $null }
Grant-UltixRegistryKeyAccess -RegistryPath $item.RegPath
$regItem = Get-Item -LiteralPath $item.RegPath -ErrorAction Stop
$wKey    = $regItem.OpenSubKey("", $true)
} finally {
if ($null -ne $regItem) { $regItem.Dispose() }
}
if ($null -eq $wKey) {
throw [System.IO.IOException]::new("Unable to open writable registry handle for '$($item.RegPath)'.")
}
try {
$expertReported = $true
[void](Invoke-UltixStep -Command "Remove-ItemProperty -LiteralPath '$($item.RegPath)' -Name '$($item.ValueName)' -Force" -Action {
$wKey.DeleteValue([string]$item.ValueName, $true)
} -SuccessOutput "Deleted value '$($item.ValueName)'" -Module "Z1_Cleanup")
$removed++
} finally {
$wKey.Dispose()
}
}
} catch {
$skipped++
if (-not $expertReported) {
Write-UltixExpertCommand -CommandText "Remove-ItemProperty -LiteralPath '$($item.RegPath)' -Name '$($item.ValueName)' -Force" -Module "Z1_Cleanup"
Write-UltixExpertResult -OutputText "Purge skipped: $($_.Exception.Message)" -ExitCode 1 -Module "Z1_Cleanup"
}
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Access denied / skipped ($($item.TargetName)): $($_.Exception.Message)")
}
}
}
return [PSCustomObject]@{
RemovedCount = $removed
SkippedCount = $skipped
SavedPath    = $BackupPath
}
} -OnComplete ({
param($resObj)
Update-Progress 0
if ($null -ne $resObj) {
if ($resObj.SkippedCount -gt 0) {
Write-GUI " -> [!] Partial purge: removed $($resObj.RemovedCount) orphaned reference(s), skipped $($resObj.SkippedCount) locked entry(s). Backup saved to: $($resObj.SavedPath)`n"
} else {
Write-GUI " -> [OK] Purged $($resObj.RemovedCount) orphaned registry reference(s). Backup saved to: $($resObj.SavedPath)`n"
}
}
}.GetNewClosure())
}.GetNewClosure())
}
function Get-GhostServicesState {
Add-Type -AssemblyName System.ServiceProcess -ErrorAction SilentlyContinue
$ghosts = [System.Collections.Generic.List[PSCustomObject]]::new()
$readyDrives = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($drv in ([System.IO.DriveInfo]::GetDrives())) {
if ($drv.IsReady) { [void]$readyDrives.Add($drv.Name.Substring(0, 1)) }
}
$runningNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$allSvcs = @([System.ServiceProcess.ServiceController]::GetServices())
try {
foreach ($sc in $allSvcs) {
if ($sc.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running) {
[void]$runningNames.Add($sc.ServiceName)
}
}
} finally {
foreach ($sc in $allSvcs) { if ($null -ne $sc) { $sc.Dispose() } }
}
$allDevs = @([System.ServiceProcess.ServiceController]::GetDevices())
try {
foreach ($dv in $allDevs) {
if ($dv.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running) {
[void]$runningNames.Add($dv.ServiceName)
}
}
} finally {
foreach ($dv in $allDevs) { if ($null -ne $dv) { $dv.Dispose() } }
}
$svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
if ($null -eq $svcRoot) { return $ghosts }
try {
$svcNames = $svcRoot.GetSubKeyNames()
$total    = $svcNames.Count
$current  = 0
foreach ($svcName in $svcNames) {
$current++
if ($null -ne $UltixSync -and ($current % 25 -eq 0 -or $current -eq $total)) {
$UltixSync.Progress = [int](($current / $total) * 100)
}
if ($runningNames.Contains($svcName)) { continue }
$svcKey = $null
try {
$svcKey = $svcRoot.OpenSubKey($svcName, $true)
} catch {
continue
}
if ($null -eq $svcKey) { continue }
try {
$svcType = $svcKey.GetValue("Type", $null)
if ($null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0)) { continue }
$delFlag = $svcKey.GetValue("DeleteFlag", $null)
if ($null -ne $delFlag -and [int]$delFlag -eq 1) { continue }
$imagePath = [string]$svcKey.GetValue("ImagePath", "")
} finally {
$svcKey.Dispose()
}
if ([string]::IsNullOrWhiteSpace($imagePath)) { continue }
if ($imagePath -match '(?i)^\\(?:Driver|FileSystem|KernelObjects)\\') { continue }
$rawPath = $imagePath.Trim()
$rawPath = $rawPath -replace '^\\+?\?\?\\+', ''
$rawPath = $rawPath -replace '(?i)^\\?SystemRoot\\', "$env:windir\"
$rawPath = $rawPath -replace '(?i)^\\?System32\\', "$env:windir\System32\"
$rawPath = $rawPath -replace '(?i)^\\?SysWOW64\\', "$env:windir\SysWOW64\"
$rawPath = [System.Environment]::ExpandEnvironmentVariables($rawPath).Trim()
if ($rawPath -match '^"([^"]+)"') {
$rawPath = $matches[1]
} elseif ($rawPath -match '(?i)^(.+?\.(?:exe|sys|dll))(?:$|\s)') {
$rawPath = $matches[1]
} else {
$rawPath = $rawPath.Split(' ')[0]
}
if (-not [System.IO.Path]::IsPathRooted($rawPath)) {
$candidateWinDir = Join-Path -Path $env:windir -ChildPath $rawPath
$candidateSys32  = Join-Path -Path "$env:windir\System32" -ChildPath $rawPath
$candidateDrv    = Join-Path -Path "$env:windir\System32\drivers" -ChildPath $rawPath
if ([System.IO.File]::Exists($candidateWinDir))    { $rawPath = $candidateWinDir }
elseif ([System.IO.File]::Exists($candidateSys32)) { $rawPath = $candidateSys32 }
elseif ([System.IO.File]::Exists($candidateDrv))   { $rawPath = $candidateDrv }
else { $rawPath = $candidateWinDir }
}
if ($rawPath -match '^([a-zA-Z]):\\') {
if (-not $readyDrives.Contains($matches[1])) { continue }
}
if ($rawPath -match '(?i)^[a-z]:\\Windows\\(System32|SysWOW64)\\[^\\]+\.(exe|dll)$') {
continue
}
if (-not [System.IO.File]::Exists($rawPath)) {
$ghosts.Add([PSCustomObject]@{
Name          = $svcName
Path          = $rawPath
UIDisplayName = "Ghost: $svcName (Missing: $rawPath)"
IsDetected    = $true
})
}
}
} finally {
$svcRoot.Dispose()
}
return $ghosts
}
function Remove-GhostServices {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { return }
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
$total       = $Items.Count
$current     = 0
$removed     = 0
$pendingBoot = 0
$failed      = 0
$hasDelSvc   = ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("DeleteServiceLive")))
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Removing Ghost Service: $($item.Name)")
}
$svcRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$($item.Name)"
if (-not (Test-Path -LiteralPath $svcRegPath)) {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] Already absent: $($item.Name)")
}
continue
}
$handledByScm = $false
if ($hasDelSvc) {
Write-UltixExpertCommand -CommandText "[WinUltix.PrivilegeEnabler]::DeleteServiceLive('$($item.Name)')" -Module "Z1_Cleanup"
$scmEc = [WinUltix.PrivilegeEnabler]::DeleteServiceLive([string]$item.Name)
if ($scmEc -eq 0) {
if (-not (Test-Path -LiteralPath $svcRegPath)) {
Write-UltixExpertResult -OutputText "Deleted service '$($item.Name)' via live SCM" -ExitCode 0 -Module "Z1_Cleanup"
$removed++
$handledByScm = $true
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] Purged via SCM: $($item.Name)")
}
} else {
$delFlagVal = (Get-ItemProperty -LiteralPath $svcRegPath -Name "DeleteFlag" -ErrorAction SilentlyContinue).DeleteFlag
if ($null -ne $delFlagVal -and [int]$delFlagVal -eq 1) {
Write-UltixExpertResult -OutputText "Marked '$($item.Name)' for deletion on next reboot (DeleteFlag=1)" -ExitCode 0 -Module "Z1_Cleanup"
$removed++
$pendingBoot++
$handledByScm = $true
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] Marked for deletion by SCM (will purge on reboot): $($item.Name)")
}
} else {
Write-UltixExpertResult -OutputText "SCM returned 0 but key remains without DeleteFlag; falling back to registry purge" -ExitCode 0 -Module "Z1_Cleanup"
}
}
} elseif ($scmEc -eq 1072) {
Write-UltixExpertResult -OutputText "Service '$($item.Name)' already marked for deletion by SCM (Win32: 1072)" -ExitCode 0 -Module "Z1_Cleanup"
$removed++
$pendingBoot++
$handledByScm = $true
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] Already marked for deletion by SCM (reboot required): $($item.Name)")
}
} elseif ($scmEc -eq 1060) {
Write-UltixExpertResult -OutputText "Not registered in live SCM (Win32: 1060); falling back to direct registry purge" -ExitCode 0 -Module "Z1_Cleanup"
} else {
Write-UltixExpertResult -OutputText "SCM DeleteService failed (Win32: $scmEc); falling back to direct registry purge" -ExitCode 1 -Module "Z1_Cleanup"
}
}
if ($handledByScm) { continue }
try {
try {
Remove-UltixRegItem -Path $svcRegPath -IgnoreMissing -Module "Z1_Cleanup"
} catch {
$aclGranted = Grant-UltixRegistryKeyAccess -RegistryPath $svcRegPath -Recursive -PassThru
if (-not $aclGranted) {
throw [System.UnauthorizedAccessException]::new("Recursive ACL escalation failed on '$svcRegPath' (initial error: $($_.Exception.Message)).")
}
Remove-UltixRegItem -Path $svcRegPath -IgnoreMissing -Module "Z1_Cleanup"
}
if (-not (Test-Path -LiteralPath $svcRegPath)) {
$removed++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [OK] Purged registry key: $($item.Name)")
}
} else {
$failed++
Write-UltixExpertResult -OutputText "Registry key still present after delete: $svcRegPath" -ExitCode 1 -Module "Z1_Cleanup"
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Registry key still present after deletion attempt: $($item.Name)")
}
}
} catch {
$failed++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to remove Ghost Service '$($item.Name)': $($_.Exception.Message)")
}
}
}
if ($removed -gt 0) {
Set-UltixRebootRequired -Reason "Ghost Services"
}
return [PSCustomObject]@{
Removed     = $removed
PendingBoot = $pendingBoot
Failed      = $failed
}
} -OnComplete ({
param($resObj)
Update-Progress 0
if ($null -eq $resObj) {
Write-GUI " -> Ghost services sweep completed.`n"
return
}
$pendNote = if ($resObj.PendingBoot -gt 0) { " ($($resObj.PendingBoot) queued by SCM for next reboot)" } else { "" }
if ($resObj.Removed -gt 0 -and $resObj.Failed -eq 0) {
Write-GUI " -> [OK] Purged $($resObj.Removed) ghost service key(s)$pendNote. Reboot recommended to flush SCM cache.`n"
} elseif ($resObj.Removed -gt 0 -and $resObj.Failed -gt 0) {
Write-GUI " -> [!] Partial purge: removed $($resObj.Removed) ghost service key(s)$pendNote, $($resObj.Failed) failed/locked. Reboot recommended to flush SCM cache.`n"
} elseif ($resObj.Failed -gt 0) {
Write-GUI " -> [!] Failed to remove $($resObj.Failed) ghost service key(s) (locked by OS/ACL).`n"
} else {
Write-GUI " -> No ghost service keys were modified.`n"
}
}.GetNewClosure())
}
function Initialize-Z1UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabClean = New-Object System.Windows.Forms.TabPage
$tabClean.Text = "Cleanup"
$tabClean.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$invokeCategory = ({
param([string]$Cat, [switch]$Audit)
Invoke-UltixAuditFlow `
-ScannerFunction "Get-CleanupState" `
-ScannerArguments @($Cat) `
-AuditLabel $Cat `
-ModalTitle "WinUltix - $Cat Purge" `
-ModalDescription "Select items to empty." `
-ExecutorFunction "Invoke-InteractiveCleanup" `
-ControlsToDisable $allTabButtons.ToArray() `
-AuditOnly:$Audit.IsPresent
}.GetNewClosure())
$rowWU = New-UltixActionRow -Parent $tabClean -Y 20 -MainRGB @(55, 58, 64) `
-Text "Clean Windows Update & CBS Cache" `
-Description "Analyzes and interactively purges Windows Update (SoftwareDistribution), Delivery Optimization, and CBS Servicing logs safely." `
-AuditDescription "AUDIT: Calculates the exact megabyte footprint of Windows Update, Delivery Optimization, and CBS log files." `
-OnClick ({ & $invokeCategory "WU" }.GetNewClosure()) `
-OnAudit ({ & $invokeCategory "WU" -Audit }.GetNewClosure())
$rowTemp = New-UltixActionRow -Parent $tabClean -Y 70 -MainRGB @(55, 58, 64) `
-Text "Clean Temp, Prefetch & Dumps" `
-Description "Scans and weighs System Temp, Prefetch, Windows Error Reporting (WER), Crash Dumps, and local Temp directories across all user profiles." `
-AuditDescription "AUDIT: Weighs orphaned temporary files, WER reports, crash dumps, and prefetch data globally." `
-OnClick ({ & $invokeCategory "Temp" }.GetNewClosure()) `
-OnAudit ({ & $invokeCategory "Temp" -Audit }.GetNewClosure())
$rowThirdParty = New-UltixActionRow -Parent $tabClean -Y 120 -MainRGB @(55, 58, 64) `
-Text "Clean 3rd-Party & Shader Cache" `
-Description "Locates bloated application and shader caches (Multi-profile Chrome/Edge/Brave/Vivaldi/Firefox, Discord, D3DSCache, NVIDIA/AMD DxCache) across all user profiles." `
-AuditDescription "AUDIT: Aggregates the storage space wasted by third-party browser, launcher, and GPU shader caches." `
-OnClick ({ & $invokeCategory "ThirdParty" }.GetNewClosure()) `
-OnAudit ({ & $invokeCategory "ThirdParty" -Audit }.GetNewClosure())
$rowLogs = New-UltixActionRow -Parent $tabClean -Y 170 -MainRGB @(55, 58, 64) `
-Text "Clear Event Viewer Logs (wevtutil)" `
-Description "Calculates the size of Event Logs (.evtx) and asynchronously clears diagnostic history using the native wevtutil engine." `
-AuditDescription "AUDIT: Checks the current disk space consumed by Windows Event Logs." `
-OnClick ({ & $invokeCategory "EventLogs" }.GetNewClosure()) `
-OnAudit ({ & $invokeCategory "EventLogs" -Audit }.GetNewClosure())
$rowDrvStore = New-UltixActionRow -Parent $tabClean -Y 220 -MainRGB @(45, 85, 125) `
-Text "DriverStore Orphan Sweeper (OEM INF)" `
-Description "Scans C:\Windows\System32\DriverStore\FileRepository for superseded/orphaned OEM driver packages (NVIDIA, AMD, Intel, Realtek) while locking active hardware drivers." `
-AuditDescription "AUDIT: Calculates total gigabytes/megabytes wasted by old, superseded driver packages in DriverStore." `
-OnClick ({ Show-DriverStoreSweeper -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({ Show-DriverStoreSweeper -ControlsToDisable $allTabButtons.ToArray() -AuditOnly }.GetNewClosure())
$rowMsiStore = New-UltixActionRow -Parent $tabClean -Y 270 -MainRGB @(45, 85, 125) `
-Text "Windows Installer Orphan Sweeper (MSI)" `
-Description "Cross-references C:\Windows\Installer (.msi / .msp / `$PatchCache`$) against active UserData registrations. Locks active uninstallers and purges orphaned packages." `
-AuditDescription "AUDIT: Calculates disk space wasted by orphaned .msi/.msp packages in C:\Windows\Installer." `
-OnClick ({ Show-InstallerSweeper -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({ Show-InstallerSweeper -ControlsToDisable $allTabButtons.ToArray() -AuditOnly }.GetNewClosure())
$rowRegOrphans = New-UltixActionRow -Parent $tabClean -Y 320 -MainRGB @(45, 85, 125) `
-Text "Surgical Registry Orphan Sweeper" `
-Description "Scans Firewall Rules, AppCompat Store/Layers, DirectX GPU Preferences, SharedDLLs, MSI Folders, and App Paths for dead file paths with JSON backup." `
-AuditDescription "AUDIT: Counts dead file/folder references left behind in the registry by uninstalled applications and games." `
-OnClick ({ Show-RegistryOrphanSweeper -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({ Show-RegistryOrphanSweeper -ControlsToDisable $allTabButtons.ToArray() -AuditOnly }.GetNewClosure())
$rowGhostSvc = New-UltixActionRow -Parent $tabClean -Y 370 -MainRGB @(55, 58, 64) `
-Text "Cleanup Ghost Services & Drivers" `
-Description "Scans HKLM\...\Services for orphaned service and driver keys pointing to non-existent binaries (.exe/.sys) and removes them." `
-AuditDescription "AUDIT: Detects orphaned service and kernel driver registrations pointing to missing disk files." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-GhostServicesState" -AuditLabel "Ghost Services & Drivers" -ModalTitle "WinUltix - Ghost Services Cleanup" -ModalDescription "Select orphaned service/driver keys to remove." -ExecutorFunction "Remove-GhostServices" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-GhostServicesState" -AuditLabel "Ghost Services & Drivers" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Found"
}.GetNewClosure())
$rowRecycle = New-UltixActionRow -Parent $tabClean -Y 420 -MainRGB @(135, 50, 50) `
-Text "Hard Empty Recycle Bin (NTFS)" `
-Description "Scans all logical partitions for Recycle Bin contents and forcefully purges them in a background thread, bypassing standard file locks." `
-AuditDescription "AUDIT: Reports the total size of deleted files waiting in the Recycle Bins across all partitions." `
-OnClick ({ & $invokeCategory "RecycleBin" }.GetNewClosure()) `
-OnAudit ({ & $invokeCategory "RecycleBin" -Audit }.GetNewClosure())
foreach ($row in @($rowWU, $rowTemp, $rowThirdParty, $rowLogs, $rowDrvStore, $rowMsiStore, $rowRegOrphans, $rowGhostSvc, $rowRecycle)) {
$allTabButtons.AddRange($row.Controls)
}
$TabControl.Controls.Add($tabClean)
}
function Get-UltixProtectedAppxRegex {
$protectedPatterns = @(
'Microsoft\.Windows\.ShellExperienceHost$'
'Microsoft\.Windows\.StartMenuExperienceHost$'
'Microsoft\.Windows\.PeopleExperienceHost$'
'Microsoft\.Windows\.Search$'
'Microsoft\.Windows\.CloudExperienceHost$'
'Microsoft\.Windows\.AssignedAccessLockApp$'
'Microsoft\.Windows\.CapturePicker$'
'Microsoft\.Windows\.XGpuEjectDialog$'
'Microsoft\.Windows\.PinningConfirmationDialog$'
'Microsoft\.Windows\.OOBENetworkCaptivePortal$'
'Microsoft\.Windows\.OOBENetworkConnectionFlow$'
'Microsoft\.Windows\.Apprep\.ChxApp$'
'Microsoft\.Windows\.AugLoop'
'MicrosoftWindows\.Client\.(?!WebExperience(?:$|\.))'
'MicrosoftWindows\.UndockedDevKit$'
'windows\.immersivecontrolpanel$'
'Windows\.CBSPreview$'
'Windows\.PrintDialog$'
'Microsoft\.LanguageExperiencePack'
'Microsoft\.AAD\.BrokerPlugin$'
'Microsoft\.AccountsControl$'
'Microsoft\.AsyncTextService$'
'Microsoft\.BioEnrollment$'
'Microsoft\.CredDialogHost$'
'Microsoft\.ECApp$'
'Microsoft\.LockApp$'
'Microsoft\.Win32WebViewHost$'
'Microsoft\.(?:Windows\.)?SecHealthUI$'
'Microsoft\.WindowsDefender'
'Microsoft\.WindowsStore$'
'Microsoft\.StorePurchaseApp$'
'Microsoft\.DesktopAppInstaller$'
'Microsoft\.Winget\.'
'Microsoft\.WindowsPackageManager'
'Microsoft\.Services\.Store\.'
'Microsoft\.GamingServices$'
'Microsoft\.XboxGameCallableUI$'
'Microsoft\.XboxIdentityProvider$'
'Microsoft\.XboxGameOverlay$'
'Microsoft\.DirectX'
'Microsoft\.D3DMappingLayers$'
'Microsoft\.VCLibs\.'
'Microsoft\.NET\.'
'Microsoft\.UI\.Xaml'
'Microsoft\.WinJS\.'
'Microsoft\.Win(?:dows)?\.?AppRuntime'
'Microsoft\.WindowsAppSDK'
'Microsoft\.Graphics\.Canvas'
'Microsoft\.AIFabric'
'Microsoft\.ApplicationCompatibilityEnhancements$'
'Microsoft\.WindowsCalculator$'
'Microsoft\.WindowsNotepad$'
'Microsoft\.Paint$'
'Microsoft\.WindowsTerminal(?:Preview)?$'
'Microsoft\.ScreenSketch$'
'Microsoft\.MicrosoftEdge\.Stable$'
'Microsoft\.(?:HEIFImageExtension|HEVCVideoExtension|VP9VideoExtensions|WebMediaExtensions|WebpImageExtension|RawImageExtension|AV1VideoExtension|AVCEncoderVideoExtension|MPEG2VideoExtension|JPEG-XLImageExtension)'
)
return '^(?i)(?:' + ($protectedPatterns -join '|') + ')'
}
function Resolve-UltixPackageFamilyName {
param([AllowEmptyString()][string]$PackageName)
if ([string]::IsNullOrWhiteSpace($PackageName)) { return "" }
$pkgParts = $PackageName -split '_'
if ($pkgParts.Count -ge 5 -and -not [string]::IsNullOrWhiteSpace($pkgParts[0]) -and -not [string]::IsNullOrWhiteSpace($pkgParts[-1])) {
$baseName = ($pkgParts[0..($pkgParts.Count - 5)] -join '_')
return "${baseName}_$($pkgParts[-1])"
}
return ""
}
function Set-UltixAppxDeprovisionedLock {
param(
[Parameter(Mandatory=$true)][string]$PackageFamilyName,
[string]$Module = "Z2_Bloatware"
)
if ([string]::IsNullOrWhiteSpace($PackageFamilyName)) { return $false }
$deprovRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned"
$deprovPath = "$deprovRoot\$PackageFamilyName"
if (Test-Path -LiteralPath $deprovPath) { return $true }
Write-UltixExpertCommand -CommandText "New-Item -Path '$deprovPath' -Force" -Module $Module
try {
New-Item -Path $deprovPath -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "Locked Deprovisioned store: $PackageFamilyName" -ExitCode 0 -Module $Module
return $true
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
try {
if (Test-Path -LiteralPath $deprovRoot) {
Grant-UltixRegistryKeyAccess -RegistryPath $deprovRoot
} else {
Grant-UltixRegistryKeyAccess -RegistryPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore"
}
New-Item -Path $deprovPath -Force -ErrorAction Stop | Out-Null
Write-UltixExpertResult -OutputText "Locked Deprovisioned store: $PackageFamilyName (ACL Escalated)" -ExitCode 0 -Module $Module
return $true
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to lock Deprovisioned key for ${PackageFamilyName}: $($_.Exception.Message)")
}
return $false
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to lock Deprovisioned key for ${PackageFamilyName}: $($_.Exception.Message)")
}
return $false
}
}
function Get-UltixInboxNicFodStatus {
$usingInboxWifi = $false
$usingInboxEth  = $false
$classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}", $false)
if ($null -eq $classRoot) {
return [PSCustomObject]@{ InboxWifiActive = $false; InboxEthActive = $false }
}
try {
foreach ($subName in $classRoot.GetSubKeyNames()) {
if ($subName -notmatch '^\d{4}$') { continue }
$drvKey = $classRoot.OpenSubKey($subName, $false)
if ($null -eq $drvKey) { continue }
try {
$infPath = [string]$drvKey.GetValue("InfPath", "")
if ([string]::IsNullOrWhiteSpace($infPath) -or $infPath -match '^(?i)oem\d+\.inf$') { continue }
$drvDesc = [string]$drvKey.GetValue("DriverDesc", "")
$isActiveHw = $false
$devInstId  = [string]$drvKey.GetValue("DeviceInstanceID", "")
if ($devInstId -match '^(?i)(PCI|USB|ACPI|SD)\\' -and [WinUltix.PnpTree]::GetDeviceConfigStatus($devInstId) -eq 0) {
$isActiveHw = $true
}
if (-not $isActiveHw) {
$linkKey = $drvKey.OpenSubKey("Linkage", $false)
if ($null -ne $linkKey) {
try {
[string[]]$rootDev = $linkKey.GetValue("RootDevice", @())
foreach ($pnpId in $rootDev) {
if ($pnpId -match '^(?i)(PCI|USB|ACPI|SD)\\' -and [WinUltix.PnpTree]::GetDeviceConfigStatus($pnpId) -eq 0) {
$isActiveHw = $true
break
}
}
} finally {
$linkKey.Dispose()
}
}
}
if ($isActiveHw) {
$ifType    = $drvKey.GetValue("*IfType", 0)
$physMedia = $drvKey.GetValue("*PhysicalMediaType", 0)
$isWlan    = ($ifType -eq 71 -or $physMedia -eq 9 -or $infPath -match '(?i)(wlan|wifi|netwtw|netrtwl|netr28|netathr|netbc6)' -or $drvDesc -match '(?i)(Wi-Fi|WiFi|Wireless|802\.11|WLAN)')
if ($isWlan) {
$usingInboxWifi = $true
} else {
$usingInboxEth = $true
}
}
} finally {
$drvKey.Dispose()
}
}
} finally {
$classRoot.Dispose()
}
return [PSCustomObject]@{
InboxWifiActive = $usingInboxWifi
InboxEthActive  = $usingInboxEth
}
}
function Get-OneDriveState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$userProfiles = @(Get-UltixUserProfiles)
$loadedHives  = @($userProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })
if ($loadedHives.Count -eq 0) {
$loadedHives = @(
[PSCustomObject]@{
SID          = "CurrentUser"
UserName     = $env:USERNAME
LocalPath    = $env:USERPROFILE
HiveRoot     = "HKCU:"
IsHiveLoaded = $true
}
)
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }
$exeCandidates = @(
"$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe",
"$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe",
"${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe"
)
foreach ($prof in $userProfiles) {
if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
$exeCandidates += (Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive\OneDrive.exe")
}
}
$hasBinary = $false
foreach ($exePath in ($exeCandidates | Select-Object -Unique)) {
if ([System.IO.File]::Exists($exePath)) {
$hasBinary = $true
break
}
}
$liveProcs = @(Get-Process -Name "OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth" -ErrorAction SilentlyContinue)
$hasLiveProc = ($liveProcs.Count -gt 0)
foreach ($lp in $liveProcs) { if ($null -ne $lp) { $lp.Dispose() } }
$odTasks   = @(Get-ScheduledTask -TaskName "*OneDrive*" -ErrorAction SilentlyContinue)
$hasRunKey = $false
$runRoots = [System.Collections.Generic.List[string]]::new()
$runRoots.Add("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")
$runRoots.Add("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
foreach ($hive in $loadedHives) {
$runRoots.Add("$($hive.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Run")
$runRoots.Add("$($hive.HiveRoot)\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
}
foreach ($runPath in ($runRoots | Select-Object -Unique)) {
if (Test-Path -LiteralPath $runPath) {
$runProps = Get-ItemProperty -LiteralPath $runPath -ErrorAction SilentlyContinue
if ($null -ne $runProps -and ($runProps.PSObject.Properties.Match("OneDrive*").Count -gt 0)) {
$hasRunKey = $true
break
}
}
}
$isCoreDetected = ($hasBinary -or $hasRunKey -or $hasLiveProc -or ($odTasks.Count -gt 0))
$results.Add([PSCustomObject]@{
UIDisplayName = "Core: OneDrive Setup and Startup Routine"
IsDetected    = $isCoreDetected
ActionData    = @{ Type = "Core" }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 55 }
$zombieSubKeys = @("SyncEngine", "Client_Policy", "Accounts")
$knownNsGuids  = @("{018D5C66-4533-4307-9B53-224DE2ED1FE6}", "{04271989-C4D2-430F-9D0E-2A48B44B1A5C}")
foreach ($hive in $loadedHives) {
foreach ($subKey in $zombieSubKeys) {
$fullRegPath   = "$($hive.HiveRoot)\Software\Microsoft\OneDrive\$subKey"
$isKeyDetected = (Test-Path -LiteralPath $fullRegPath)
if ($isKeyDetected -and $subKey -eq "Accounts") {
$accKey = Get-Item -LiteralPath $fullRegPath -ErrorAction SilentlyContinue
if ($null -ne $accKey) {
try {
$realVals = @($accKey.GetValueNames() | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne "LastUpdate" })
if ($accKey.SubKeyCount -eq 0 -and $realVals.Count -eq 0) {
$isKeyDetected = $false
}
} finally {
$accKey.Dispose()
}
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = "Registry ($($hive.UserName)): $subKey"
IsDetected    = $isKeyDetected
ActionData    = @{ Type = "Registry"; Path = $fullRegPath }
})
}
$nsRoot = "$($hive.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace"
$foundNsKeys = [System.Collections.Generic.List[string]]::new()
if (Test-Path -LiteralPath $nsRoot) {
foreach ($nsSub in (Get-ChildItem -LiteralPath $nsRoot -ErrorAction SilentlyContinue)) {
try {
$childName = $nsSub.PSChildName
$defVal    = [string]$nsSub.GetValue("", "")
if ($childName -in $knownNsGuids -or $defVal -match '(?i)OneDrive') {
$foundNsKeys.Add($childName)
}
} catch {
} finally {
$nsSub.Dispose()
}
}
}
if ($foundNsKeys.Count -gt 0) {
foreach ($nsGuid in $foundNsKeys) {
$results.Add([PSCustomObject]@{
UIDisplayName = "Shell NameSpace ($($hive.UserName)): $nsGuid"
IsDetected    = $true
ActionData    = @{ Type = "Registry"; Path = "$nsRoot\$nsGuid" }
})
}
} else {
$results.Add([PSCustomObject]@{
UIDisplayName = "Shell NameSpace ($($hive.UserName)): {018D5C66-4533-4307-9B53-224DE2ED1FE6}"
IsDetected    = $false
ActionData    = @{ Type = "Registry"; Path = "$nsRoot\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" }
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }
$staticFolders = @(
"$env:ProgramFiles\Microsoft OneDrive",
"${env:ProgramFiles(x86)}\Microsoft OneDrive",
"$env:PROGRAMDATA\Microsoft OneDrive",
"$env:SystemDrive\OneDriveTemp"
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
foreach ($folder in $staticFolders) {
$results.Add([PSCustomObject]@{
UIDisplayName = "Folder: $folder"
IsDetected    = (Test-Path -LiteralPath $folder)
ActionData    = @{ Type = "Folder"; Path = $folder }
})
}
foreach ($prof in $userProfiles) {
$userPath = Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive"
$results.Add([PSCustomObject]@{
UIDisplayName = "User Data: $($prof.UserName)"
IsDetected    = (Test-Path -LiteralPath $userPath)
ActionData    = @{ Type = "Folder"; Path = $userPath }
})
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Get-CapabilitiesState {
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }
$capsCatalog = @(
@{ Label = "FOD: Print.Fax.Scan (Windows Fax & Scan)";                       Pattern = "Print.Fax.Scan~*";                        OptIn = $false }
@{ Label = "FOD: App.StepsRecorder (Legacy PSR - Deprecated)";               Pattern = "App.StepsRecorder~*";                     OptIn = $false }
@{ Label = "FOD: Media.WindowsMediaPlayer (Legacy WMP32)";                   Pattern = "Media.WindowsMediaPlayer~*";              OptIn = $false }
@{ Label = "FOD: MathRecognizer (Math Input Panel)";                         Pattern = "MathRecognizer~*";                        OptIn = $false }
@{ Label = "FOD: App.Support.QuickAssist (Legacy FOD)";                      Pattern = "App.Support.QuickAssist~*";               OptIn = $false }
@{ Label = "FOD: Microsoft.Windows.WordPad (Win10 / 23H2 Legacy)";           Pattern = "Microsoft.Windows.WordPad~*";             OptIn = $false }
@{ Label = "FOD: OneCoreUAP.OneSync (Legacy UWP Mail/Calendar Sync)";        Pattern = "OneCoreUAP.OneSync~*";                    OptIn = $false }
@{ Label = "FOD: Microsoft.Wallpapers.Extended (Extra Theme Content)";       Pattern = "Microsoft.Wallpapers.Extended~*";         OptIn = $false }
@{ Label = "FOD: XPS.Viewer (Legacy Document Viewer)";                       Pattern = "XPS.Viewer~*";                            OptIn = $false }
@{ Label = "FOD: App.WirelessDisplay.Connect (Miracast Receiver)";           Pattern = "App.WirelessDisplay.Connect~*";           OptIn = $true  }
@{ Label = "FOD: Browser.InternetExplorer (Edge IE Mode Engine)";            Pattern = "Browser.InternetExplorer~*";              OptIn = $true  }
@{ Label = "FOD: Print.Management.Console (printmanagement.msc)";            Pattern = "Print.Management.Console~*";              OptIn = $true  }
@{ Label = "FOD: Microsoft.Windows.PowerShell.ISE (Legacy PS 5.1 Editor)";   Pattern = "Microsoft.Windows.PowerShell.ISE~*";      OptIn = $true  }
@{ Label = "FOD: WMIC (Legacy WMI CLI - Removed Post-Aug 2026)";             Pattern = "WMIC~*";                                  OptIn = $true  }
@{ Label = "FOD: Hello.Face (Windows Hello Facial Recognition)";             Pattern = "Hello.Face.*";                            OptIn = $true  }
@{ Label = "FOD: Language.Handwriting (Pen / Ink Recognition)";              Pattern = "Language.Handwriting~*";                  OptIn = $true  }
@{ Label = "FOD: Language.Speech (Offline Voice Recognition)";               Pattern = "Language.Speech~*";                       OptIn = $true  }
@{ Label = "FOD: Language.TextToSpeech (Offline TTS / Narrator Voices)";     Pattern = "Language.TextToSpeech~*";                 OptIn = $true  }
@{ Label = "FOD: Ethernet.Client";                                           Pattern = "Microsoft.Windows.Ethernet.Client.*";     OptIn = $true; NicGuard = "Eth"  }
@{ Label = "FOD: Wifi.Client";                                               Pattern = "Microsoft.Windows.Wifi.Client.*";         OptIn = $true; NicGuard = "Wifi" }
)
$nicFodStatus  = Get-UltixInboxNicFodStatus
$installedCaps = @(Get-WindowsCapability -Online -ErrorAction SilentlyContinue | Where-Object { $_.State -eq 'Installed' })
if ($null -ne $UltixSync) { $UltixSync.Progress = 65 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$total   = $capsCatalog.Count
$idx     = 0
foreach ($entry in $capsCatalog) {
$idx++
if ($null -ne $UltixSync) {
$UltixSync.Progress = 65 + [int](($idx / $total) * 35)
}
$found      = @($installedCaps | Where-Object { $_.Name -like $entry.Pattern })
$isDetected = ($found.Count -gt 0)
$dispLabel  = $entry.Label
if ($entry.NicGuard -eq "Eth") {
if ($isDetected -and $nicFodStatus.InboxEthActive) {
$isDetected = $false
$found      = @()
$dispLabel  = "FOD: Ethernet.Client [LOCKED - Active NIC is using MS Inbox Driver; install OEM driver first]"
} else {
$dispLabel  = "FOD: Ethernet.Client (MS Inbox LAN Drivers - Safe: OEM driver active, install OEM driver first if changing NIC)"
}
} elseif ($entry.NicGuard -eq "Wifi") {
if ($isDetected -and $nicFodStatus.InboxWifiActive) {
$isDetected = $false
$found      = @()
$dispLabel  = "FOD: Wifi.Client [LOCKED - Active Wi-Fi is using MS Inbox Driver; install OEM driver first]"
} else {
$dispLabel  = "FOD: Wifi.Client (MS Inbox WLAN Drivers - Safe: OEM driver active, install OEM driver first if changing Wi-Fi)"
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = $dispLabel
IsDetected    = $isDetected
OptIn         = [bool]$entry.OptIn
ActionData    = $found
})
}
return $results
}
function Get-GarbageCollectorState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$allPackages = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue)
if ($null -ne $UltixSync) { $UltixSync.Progress = 35 }
$critical = Get-UltixProtectedAppxRegex
$rootPackages       = @($allPackages | Where-Object { $_.IsFramework -eq $false -or $_.IsResourcePackage -eq $true -or $_.NonRemovable -eq $true -or $_.Name -match $critical })
$activeDependencies = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$installedNames     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($pkg in $allPackages) {
if (-not [string]::IsNullOrWhiteSpace($pkg.Name)) {
[void]$installedNames.Add($pkg.Name)
}
}
foreach ($app in $rootPackages) {
if ($app.Dependencies) {
foreach ($dep in $app.Dependencies) {
if (-not [string]::IsNullOrWhiteSpace($dep.PackageFullName)) {
[void]$activeDependencies.Add($dep.PackageFullName)
}
}
}
}
$allFrameworks = @($allPackages | Where-Object { $_.IsFramework -eq $true })
$addedNew = $true
while ($addedNew) {
$addedNew = $false
foreach ($fw in $allFrameworks) {
if ($activeDependencies.Contains($fw.PackageFullName) -and $fw.Dependencies) {
foreach ($nestedDep in $fw.Dependencies) {
if (-not [string]::IsNullOrWhiteSpace($nestedDep.PackageFullName)) {
if ($activeDependencies.Add($nestedDep.PackageFullName)) {
$addedNew = $true
}
}
}
}
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 65 }
$candidateFrameworks = @($allFrameworks | Where-Object {
$_.NonRemovable -eq $false -and
$_.IsResourcePackage -eq $false -and
$_.Name -notmatch $critical
})
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($fw in $candidateFrameworks) {
if (-not $activeDependencies.Contains($fw.PackageFullName)) {
$results.Add([PSCustomObject]@{
UIDisplayName = "Orphaned Framework: $($fw.Name) ($($fw.Version))"
IsDetected    = $true
ActionData    = @{ Type = "Framework"; Target = $fw.PackageFullName }
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 85 }
$provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
foreach ($prov in $provisioned) {
if ($prov.DisplayName -match $critical) { continue }
if (-not $installedNames.Contains($prov.DisplayName)) {
$results.Add([PSCustomObject]@{
UIDisplayName = "Orphaned Base: $($prov.DisplayName)"
IsDetected    = $true
ActionData    = @{ Type = "Provisioned"; Target = $prov.PackageName }
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Get-BloatwareState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }
$appCatalog = @(
@{ Label = "Windows Recall & AI Snapshots (24H2/25H2/26H2)"; Pattern = "*Recall*|*AIDataAnalysis*"; IsRecall = $true }
@{ Label = "Windows Copilot & AI Assistant";              Pattern = "Microsoft.Copilot*|Microsoft.Windows.Ai.Copilot*|Microsoft.Windows.Copilot*" }
@{ Label = "Microsoft Bing Search (BingSearch)";          Pattern = "Microsoft.BingSearch*" }
@{ Label = "Microsoft News (BingNews)";                   Pattern = "Microsoft.BingNews*" }
@{ Label = "Microsoft Weather (BingWeather)";             Pattern = "Microsoft.BingWeather*" }
@{ Label = "Microsoft Finance / Sports / Food (Bing)";    Pattern = "Microsoft.BingFinance|Microsoft.BingSports|Microsoft.BingFoodAndDrink|Microsoft.BingTravel|Microsoft.BingHealthAndFitness|Microsoft.BingTranslator" }
@{ Label = "Microsoft To Do (Todos)";                     Pattern = "Microsoft.Todos" }
@{ Label = "Microsoft Sticky Notes (StickyNotes)";        Pattern = "Microsoft.MicrosoftStickyNotes" }
@{ Label = "Microsoft Teams Personal / Work (MSTeams)";   Pattern = "MSTeams|MicrosoftTeams" }
@{ Label = "New Outlook for Windows (OutlookForWindows)"; Pattern = "Microsoft.OutlookForWindows" }
@{ Label = "Mail & Calendar (CommunicationsApps)";        Pattern = "microsoft.windowscommunicationsapps" }
@{ Label = "Microsoft 365 / Copilot Hub (OfficeHub)";     Pattern = "Microsoft.MicrosoftOfficeHub" }
@{ Label = "Microsoft OneNote (Legacy UWP)";              Pattern = "Microsoft.Office.OneNote" }
@{ Label = "Microsoft Family Safety";                     Pattern = "MicrosoftCorporationII.MicrosoftFamily|Microsoft.ParentalControls*" }
@{ Label = "Microsoft Clipchamp Video Editor";            Pattern = "Clipchamp.Clipchamp" }
@{ Label = "Windows Dev Home (DevHome)";                  Pattern = "Microsoft.Windows.DevHome*|Microsoft.DevHome*" }
@{ Label = "Power Automate Desktop";                      Pattern = "Microsoft.PowerAutomateDesktop" }
@{ Label = "Microsoft Edge Game Assist";                  Pattern = "Microsoft.Edge.GameAssist" }
@{ Label = "Windows Widgets (Client.WebExperience)";      Pattern = "MicrosoftWindows.Client.WebExperience" }
@{ Label = "Widgets Platform Runtime";                    Pattern = "Microsoft.WidgetsPlatformRuntime" }
@{ Label = "Start Experiences App (24H2/25H2 Feed)";      Pattern = "Microsoft.StartExperiencesApp*" }
@{ Label = "Cross Device Experience Host";                Pattern = "MicrosoftWindows.CrossDevice|Microsoft.CrossDevice*" }
@{ Label = "Phone Link (YourPhone)";                      Pattern = "Microsoft.YourPhone" }
@{ Label = "Quick Assist (Remote Help)";                  Pattern = "MicrosoftCorporationII.QuickAssist" }
@{ Label = "Windows Feedback Hub";                        Pattern = "Microsoft.WindowsFeedbackHub" }
@{ Label = "Get Help (Contact Support)";                  Pattern = "Microsoft.GetHelp" }
@{ Label = "Windows Tips (GetStarted)";                   Pattern = "Microsoft.Getstarted" }
@{ Label = "Windows Maps";                                Pattern = "Microsoft.WindowsMaps" }
@{ Label = "Windows Alarms & Clock";                      Pattern = "Microsoft.WindowsAlarms" }
@{ Label = "Windows Voice Recorder (SoundRecorder)";      Pattern = "Microsoft.WindowsSoundRecorder" }
@{ Label = "Windows Camera";                              Pattern = "Microsoft.WindowsCamera"; OptIn = $true }
@{ Label = "Windows Photos";                              Pattern = "Microsoft.Windows.Photos"; OptIn = $true }
@{ Label = "Media Player / Groove Music (ZuneMusic)";     Pattern = "Microsoft.ZuneMusic" }
@{ Label = "Movies & TV (ZuneVideo)";                     Pattern = "Microsoft.ZuneVideo" }
@{ Label = "Microsoft Solitaire Collection";              Pattern = "Microsoft.MicrosoftSolitaireCollection" }
@{ Label = "Xbox App (GamingApp)";                        Pattern = "Microsoft.GamingApp|Microsoft.XboxApp"; OptIn = $true }
@{ Label = "Xbox Game Bar (XboxGamingOverlay)";           Pattern = "Microsoft.XboxGamingOverlay"; OptIn = $true }
@{ Label = "Xbox Speech To Text Overlay";                 Pattern = "Microsoft.XboxSpeechToTextOverlay"; OptIn = $true }
@{ Label = "Xbox TCUI (Live In-Game Experience)";         Pattern = "Microsoft.Xbox.TCUI"; OptIn = $true }
@{ Label = "Microsoft People";                            Pattern = "Microsoft.People" }
@{ Label = "Skype UWP";                                   Pattern = "Microsoft.SkypeApp" }
@{ Label = "Cortana (Legacy & Store)";                    Pattern = "Microsoft.549981C3F5F10*|Microsoft.Windows.Cortana*" }
@{ Label = "Mixed Reality Portal";                        Pattern = "Microsoft.MixedReality.Portal" }
@{ Label = "3D Builder & 3D Viewer";                      Pattern = "Microsoft.3DBuilder|Microsoft.Microsoft3DViewer" }
@{ Label = "OneDrive UWP Sync Client";                    Pattern = "Microsoft.OneDriveSync" }
@{ Label = "King: Candy Crush Saga";                      Pattern = "*CandyCrush*" }
@{ Label = "King: Bubble Witch Saga";                     Pattern = "*BubbleWitch*" }
@{ Label = "King: Farm Heroes Saga";                      Pattern = "*FarmHeroes*" }
@{ Label = "Gameloft: March of Empires";                  Pattern = "*MarchofEmpires*" }
@{ Label = "Playrix: Homescapes";                         Pattern = "*Homescapes*" }
@{ Label = "Playrix: Township";                           Pattern = "*Township*" }
@{ Label = "Gameloft: Disney Magic Kingdoms";             Pattern = "A278AB0D.DisneyMagicKingdoms*" }
@{ Label = "TikTok";                                      Pattern = "BytedancePte.Ltd.TikTok*" }
@{ Label = "Meta: Instagram";                             Pattern = "Facebook.Instagram*" }
@{ Label = "Meta: Facebook";                              Pattern = "Facebook.Facebook*" }
@{ Label = "Twitter / X";                                 Pattern = "9E2F88E3.Twitter*" }
@{ Label = "LinkedIn";                                    Pattern = "7EE7776C.LinkedInforWindows*|Microsoft.LinkedIn*" }
@{ Label = "Disney+ Streaming";                           Pattern = "Disney.37853FC22B2CE*" }
@{ Label = "Netflix";                                     Pattern = "4DF9E0F8.Netflix*" }
@{ Label = "Spotify Music";                               Pattern = "SpotifyAB.SpotifyMusic*" }
@{ Label = "Amazon (Prime Video / Shopping / Appstore)";  Pattern = "AmazonVideo.PrimeVideo*|Amazon.com.Amazon*|AmazonMobileLLC.AmazonAppstore*|AmazonMobileLLC.AmazonMusic*" }
@{ Label = "McAfee Security (Store Companion / Stub)";    Pattern = "5A894077.McAfee*|McAfeeWPSSubscription*|McAfee.*" }
@{ Label = "Norton Security (Store Companion / Stub)";    Pattern = "SymantecCorporation.Norton*|NortonLifeLock.*|Norton.*" }
@{ Label = "Lenovo OEM Bloatware & Onboarding Stubs";     Pattern = "E0469640.LenovoSmartCommunication*|*LenovoID*|*LenovoWelcome*|*LenovoFirstRunExperience*|*LenovoNow*|*LenovoAppExplorer*" }
@{ Label = "Lenovo Vantage (Consumer - Battery/Thermal)"; Pattern = "E046963F.LenovoCompanion*"; OptIn = $true }
@{ Label = "Dell SupportAssist & OEM Promo Stubs";        Pattern = "DellInc.PartnerPromo*|DellInc.DellCustomerConnect*|DellInc.DellDigitalDelivery*|DellInc.DellSupportAssistforPCs*|Dell.SupportAssistforPCs*|DellInc.DellProductRegistration*|DellInc.DellCinemaGuide*|DellInc.DellHelpSupport*|ScreenovateTechnologies.DellMobileConnect*" }
@{ Label = "My Dell Hub (Consumer - Battery/Audio)";      Pattern = "DellInc.MyDell*"; OptIn = $true }
@{ Label = "HP Support Assistant & OEM Stubs";            Pattern = "*HPSupportAssistant*|*HPJumpStarts*|*HPSystemInformation*|AD2F1837.HPPrivacySettings*|AD2F1837.HPQuickDrop*|AD2F1837.HPWelcome*|AD2F1837.HPDocumentation*|AD2F1837.HPDesktopSupportUtilities*|AD2F1837.HPPCHardwareDiagnosticsWindows*|AD2F1837.HPEasyClean*|AD2F1837.HPWorkWell*|AD2F1837.HPInc.EnergyStar*|AD2F1837.HPRegistration*|AD2F1837.HPConnected*|AD2F1837.HPNotifications*" }
)
$protectedRegex = Get-UltixProtectedAppxRegex
$installedAppx = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.IsFramework -eq $false -and $_.NonRemovable -eq $false -and $_.Name -notmatch $protectedRegex })
if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
$provAppx = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -notmatch $protectedRegex })
if ($null -ne $UltixSync) { $UltixSync.Progress = 40 }
$recallFeature = Get-WindowsOptionalFeature -Online -FeatureName "Recall" -ErrorAction SilentlyContinue
$isRecallFeatEnabled = ($null -ne $recallFeature -and ($recallFeature.State -eq 'Enabled' -or $recallFeature.State -eq 'EnablePending'))
$aiPolPathLM = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI"
$aiPolPathCU = "HKCU:\Software\Policies\Microsoft\Windows\WindowsAI"
$aiPropsLM   = Get-ItemProperty -LiteralPath $aiPolPathLM -Name "DisableAIDataAnalysis", "TurnOffSavingSnapshots" -ErrorAction SilentlyContinue
$aiPropsCU   = Get-ItemProperty -LiteralPath $aiPolPathCU -Name "DisableAIDataAnalysis", "TurnOffSavingSnapshots" -ErrorAction SilentlyContinue
$isRecallPolicyLocked = (
$null -ne $aiPropsLM -and $aiPropsLM.DisableAIDataAnalysis -eq 1 -and $aiPropsLM.TurnOffSavingSnapshots -eq 1 -and
$null -ne $aiPropsCU -and $aiPropsCU.DisableAIDataAnalysis -eq 1 -and $aiPropsCU.TurnOffSavingSnapshots -eq 1
)
$seenInstalled = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$seenProv      = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$results       = [System.Collections.Generic.List[PSCustomObject]]::new()
$totalEntries = $appCatalog.Count
$entryIdx     = 0
foreach ($entry in $appCatalog) {
$entryIdx++
if ($null -ne $UltixSync) {
$UltixSync.Progress = 40 + [int](($entryIdx / $totalEntries) * 60)
}
$patterns = $entry.Pattern -split '\|'
$foundInstalled = [System.Collections.Generic.List[object]]::new()
foreach ($pkg in $installedAppx) {
if ($seenInstalled.Contains($pkg.PackageFullName)) { continue }
foreach ($pat in $patterns) {
if ($pkg.Name -like $pat) {
$foundInstalled.Add($pkg)
[void]$seenInstalled.Add($pkg.PackageFullName)
break
}
}
}
$foundProv = [System.Collections.Generic.List[object]]::new()
foreach ($prov in $provAppx) {
if ($seenProv.Contains($prov.PackageName)) { continue }
foreach ($pat in $patterns) {
if ($prov.DisplayName -like $pat) {
$foundProv.Add($prov)
[void]$seenProv.Add($prov.PackageName)
break
}
}
}
$installLocations = @($foundInstalled | ForEach-Object { $_.InstallLocation } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$totalBytes       = if ($installLocations.Count -gt 0) { Get-UltixFastSize -TargetPaths $installLocations } else { 0 }
$totalSizeMB      = if ($totalBytes -gt 0) { $totalBytes / 1MB } else { 0 }
if ($entry.IsRecall) {
$isDetected = $isRecallFeatEnabled -or (-not $isRecallPolicyLocked) -or ($foundInstalled.Count -gt 0) -or ($foundProv.Count -gt 0)
$sizeLabel  = ""
if ($isDetected) {
if ($isRecallFeatEnabled) {
$sizeLabel = " [ OptionalFeature: Enabled ]"
} elseif (-not $isRecallPolicyLocked) {
$sizeLabel = " [ AI Policy: Unlocked ]"
} elseif ($totalSizeMB -ge 0.5) {
$sizeLabel = " [ $([math]::Round($totalSizeMB, 1)) MB ]"
} else {
$sizeLabel = " [ Active Trace ]"
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = "$($entry.Label)$sizeLabel"
IsDetected    = $isDetected
ActionData    = @{
IsRecall      = $true
RecallFeature = $isRecallFeatEnabled
Installed     = @($foundInstalled)
Provisioned   = @($foundProv)
}
})
continue
}
$isDetected = ($foundInstalled.Count -gt 0) -or ($foundProv.Count -gt 0)
$sizeLabel = ""
if ($isDetected) {
if ($totalSizeMB -ge 0.5) {
$sizeLabel = " [ $([math]::Round($totalSizeMB, 1)) MB ]"
} elseif ($foundInstalled.Count -gt 0) {
$sizeLabel = " [ Installed Stub ]"
} elseif ($foundProv.Count -gt 0) {
$sizeLabel = " [ Provisioned Image ]"
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = "$($entry.Label)$sizeLabel"
IsDetected    = $isDetected
OptIn         = [bool]$entry.OptIn
ActionData    = @{
IsRecall    = $false
OptIn       = [bool]$entry.OptIn
Installed   = @($foundInstalled)
Provisioned = @($foundProv)
}
})
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Get-CapabilityStubState {
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Progress = 20 }
$nicFodStatus = Get-UltixInboxNicFodStatus
$protectedCbsStubRegex = '(?i)(FodMetadata|DirectX|Sense|Defender|Kernel|LA57|ShellComponents|UserExperience-Desktop|Client-Desktop|CoreSystem|NetFx|LanguageFeatures-Basic|LanguagePack|WinRE|Servicing|Rollup|Foundation|Edition|Package_for_|HyperV|Containers|VBSCRIPT)'
$safeKnownStubRegex    = '(?i)(WordPad|StepsRecorder|QuickAssist|Fax|MediaPlayer|MathRecognizer|OneSync|XPS|InternetExplorer|Wallpapers|Hello-Face|PowerShell-ISE|WMIC)'
$cbsStubs = @(Get-WindowsPackage -Online -ErrorAction SilentlyContinue | Where-Object {
$_.PackageState -eq "Installed" -and
$_.PackageName -match "(?i)stub" -and
$_.ReleaseType -in @("OnDemand Pack", "Feature Pack") -and
$_.PackageName -notmatch $protectedCbsStubRegex
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 80 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($stub in $cbsStubs) {
if ($nicFodStatus.InboxEthActive  -and $stub.PackageName -match '(?i)Ethernet')      { continue }
if ($nicFodStatus.InboxWifiActive -and $stub.PackageName -match '(?i)Wifi|WLAN')     { continue }
$cleanName   = ($stub.PackageName -split '~')[0]
$relType     = if (-not [string]::IsNullOrWhiteSpace($stub.ReleaseType)) { [string]$stub.ReleaseType } else { "CBS" }
$isKnownSafe = ($cleanName -match $safeKnownStubRegex)
$dispSuffix  = if ($isKnownSafe) { "" } else { " (Unverified - review before purge)" }
$results.Add([PSCustomObject]@{
UIDisplayName = "CBS Stub [$relType]: $cleanName$dispSuffix"
IsDetected    = $true
OptIn         = (-not $isKnownSafe)
ActionData    = $stub.PackageName
})
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Invoke-RemoveOneDrive {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No OneDrive components selected. Aborting."; return }
Write-GUI " -> Engaging asynchronous OneDrive amputation engine (Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
$total   = $Items.Count
$current = 0
function Remove-UltixOneDriveDirectory {
param([string]$TargetDir)
if ([string]::IsNullOrWhiteSpace($TargetDir) -or -not (Test-Path -LiteralPath $TargetDir)) { return $true }
Grant-UltixDirectoryAdminAccess -TargetPath $TargetDir -Module "Z2_Bloatware"
$binFiles = @(Get-ChildItem -LiteralPath $TargetDir -Include "*.dll", "*.exe" -Recurse -File -Force -ErrorAction SilentlyContinue)
foreach ($bin in $binFiles) {
$binPath = $bin.FullName
$binName = $bin.Name
if ([string]::IsNullOrWhiteSpace($binPath)) { continue }
try {
$bin.Attributes = 'Normal'
Remove-Item -LiteralPath $binPath -Force -ErrorAction Stop
} catch {
$trashPath = Join-Path -Path $env:TEMP -ChildPath "WinUltix_Locked_${binName}_$([guid]::NewGuid().ToString('N')).tmp"
Move-Item -LiteralPath $binPath -Destination $trashPath -Force -ErrorAction SilentlyContinue
}
}
Get-ChildItem -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
try { $_.Attributes = 'Normal' } catch {}
}
Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$TargetDir' -Recurse -Force" -Module "Z2_Bloatware"
Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue
if (-not (Test-Path -LiteralPath $TargetDir)) {
Write-UltixExpertResult -OutputText "Removed OneDrive directory: $TargetDir" -ExitCode 0 -Module "Z2_Bloatware"
return $true
}
Write-UltixExpertResult -OutputText "Directory still locked: $TargetDir -> refreshing Explorer" -ExitCode 1 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [*] Releasing Shell Extension lock via Explorer refresh...") }
[void](Stop-UltixProcess -Name @("explorer") -Module "Z2_Bloatware")
Start-Sleep -Milliseconds 600
Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$TargetDir' -Recurse -Force" -Module "Z2_Bloatware"
Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue
$removedAfterRetry = (-not (Test-Path -LiteralPath $TargetDir))
if ($removedAfterRetry) {
Write-UltixExpertResult -OutputText "Removed OneDrive directory: $TargetDir" -ExitCode 0 -Module "Z2_Bloatware"
} else {
Write-UltixExpertResult -OutputText "Directory still present (locked): $TargetDir" -ExitCode 1 -Module "Z2_Bloatware"
}
$expProcs = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
if ($expProcs.Count -eq 0) {
try {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell restarted" -Module "Z2_Bloatware")
} catch {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to restart explorer.exe: $($_.Exception.Message)") }
}
} else {
foreach ($ep in $expProcs) { if ($null -ne $ep) { $ep.Dispose() } }
}
return $removedAfterRetry
}
if ((Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware") -gt 0) {
Start-Sleep -Milliseconds 600
}
$userProfiles = @(Get-UltixUserProfiles)
$loadedHives  = @($userProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })
if ($loadedHives.Count -eq 0) {
$loadedHives = @([PSCustomObject]@{ SID = "CurrentUser"; UserName = $env:USERNAME; LocalPath = $env:USERPROFILE; HiveRoot = "HKCU:"; IsHiveLoaded = $true })
}
$registryTargetsToVerify = [System.Collections.Generic.List[string]]::new()
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 90)
$UltixSync.Logs.Enqueue(" -> Purging: $($item.UIDisplayName)")
}
$data = $item.ActionData
try {
if ($data.Type -eq "Core") {
$odTasksFound = @(Get-ScheduledTask -TaskName "*OneDrive*" -ErrorAction SilentlyContinue)
if ($odTasksFound.Count -gt 0) {
Write-UltixExpertCommand -CommandText "Get-ScheduledTask -TaskName '*OneDrive*' | Unregister-ScheduledTask -Confirm:`$false" -Module "Z2_Bloatware"
$unregOk   = 0
$unregFail = 0
foreach ($odTask in $odTasksFound) {
try {
Stop-ScheduledTask -InputObject $odTask -ErrorAction SilentlyContinue | Out-Null
Unregister-ScheduledTask -InputObject $odTask -Confirm:$false -ErrorAction Stop
$unregOk++
} catch {
$unregFail++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to unregister OneDrive task '$($odTask.TaskName)': $($_.Exception.Message)")
}
}
}
$taskExit = if ($unregFail -eq 0) { 0 } else { 1 }
Write-UltixExpertResult -OutputText "Unregistered $unregOk/$($odTasksFound.Count) OneDrive task(s)$(if($unregFail -gt 0){" | Failed: $unregFail"})" -ExitCode $taskExit -Module "Z2_Bloatware"
}
$installDirs = [System.Collections.Generic.List[string]]::new()
foreach ($d in @("$env:ProgramFiles\Microsoft OneDrive", "${env:ProgramFiles(x86)}\Microsoft OneDrive", "$env:LOCALAPPDATA\Microsoft\OneDrive")) {
if (-not [string]::IsNullOrWhiteSpace($d)) { $installDirs.Add($d) }
}
foreach ($prof in $userProfiles) {
if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
$installDirs.Add((Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive"))
}
}
$activeExeFound = $false
foreach ($dir in ($installDirs | Select-Object -Unique)) {
if ([System.IO.File]::Exists((Join-Path $dir "OneDrive.exe"))) {
$activeExeFound = $true
break
}
}
if ($activeExeFound) {
$setupCandidates = [System.Collections.Generic.List[string]]::new()
foreach ($dir in ($installDirs | Select-Object -Unique)) {
if ([System.IO.Directory]::Exists($dir)) {
Get-ChildItem -LiteralPath $dir -Filter "OneDriveSetup.exe" -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
$setupCandidates.Add($_.FullName)
}
}
}
$setupCandidates.Add("$env:SystemRoot\SysWOW64\OneDriveSetup.exe")
$setupCandidates.Add("$env:SystemRoot\System32\OneDriveSetup.exe")
foreach ($setupExe in ($setupCandidates | Select-Object -Unique)) {
if ([System.IO.File]::Exists($setupExe)) {
[void](Invoke-UltixExe -FilePath $setupExe -Arguments @("/uninstall") -Module "Z2_Bloatware")
[void](Invoke-UltixExe -FilePath $setupExe -Arguments @("/uninstall", "/allusers") -Module "Z2_Bloatware")
break
}
}
$childProcs = @(Get-Process -Name "OneDriveSetup", "OneDrive", "OneDriveStandaloneUpdater", "FileCoAuth" -ErrorAction SilentlyContinue)
if ($childProcs.Count -gt 0) {
try {
$childProcs | Wait-Process -Timeout 8 -ErrorAction SilentlyContinue
} finally {
foreach ($cp in $childProcs) { if ($null -ne $cp) { $cp.Dispose() } }
}
[void](Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware")
}
Start-Sleep -Milliseconds 500
}
foreach ($dir in ($installDirs | Select-Object -Unique)) {
if ($dir -like "$env:ProgramFiles*" -or $dir -like "${env:ProgramFiles(x86)}*") {
if (Test-Path -LiteralPath $dir) {
[void](Remove-UltixOneDriveDirectory -TargetDir $dir)
}
} elseif ([System.IO.File]::Exists((Join-Path $dir "OneDrive.exe"))) {
[void](Remove-UltixOneDriveDirectory -TargetDir $dir)
}
}
$runTargets = [System.Collections.Generic.List[string]]::new()
$runTargets.Add("HKCU:\Software\Microsoft\Windows\CurrentVersion\Run")
$runTargets.Add("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")
$runTargets.Add("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
$nsRoots = [System.Collections.Generic.List[string]]::new()
$nsRoots.Add("HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace")
foreach ($prof in $loadedHives) {
$runTargets.Add("$($prof.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Run")
$runTargets.Add("$($prof.HiveRoot)\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
$nsRoots.Add("$($prof.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace")
}
foreach ($rPath in ($runTargets | Select-Object -Unique)) {
if (Test-Path -LiteralPath $rPath) {
$rKey = Get-Item -LiteralPath $rPath -ErrorAction SilentlyContinue
if ($null -ne $rKey) {
try {
foreach ($valName in $rKey.Property) {
if ($valName -like "OneDrive*") {
Remove-UltixRegItem -Path $rPath -Name $valName -IgnoreMissing -Module "Z2_Bloatware"
}
}
} finally {
$rKey.Dispose()
}
}
}
}
$knownNsGuids = @("{018D5C66-4533-4307-9B53-224DE2ED1FE6}", "{04271989-C4D2-430F-9D0E-2A48B44B1A5C}")
foreach ($nsPath in ($nsRoots | Select-Object -Unique)) {
if (Test-Path -LiteralPath $nsPath) {
foreach ($sub in (Get-ChildItem -LiteralPath $nsPath -ErrorAction SilentlyContinue)) {
$shouldRemove = $false
$cName = ""
try {
$cName  = $sub.PSChildName
$defVal = [string]$sub.GetValue("", "")
if ($cName -in $knownNsGuids -or $defVal -match '(?i)OneDrive') {
$shouldRemove = $true
}
} catch {
} finally {
$sub.Dispose()
}
if ($shouldRemove -and -not [string]::IsNullOrWhiteSpace($cName)) {
Remove-UltixRegItem -Path "$nsPath\$cName" -IgnoreMissing -Module "Z2_Bloatware"
}
}
}
}
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [+] Core installation payloads, tasks & multi-profile Run/NameSpace hooks neutralized (SystemRoot stub preserved for SFC).")
}
}
elseif ($data.Type -eq "Registry") {
$registryTargetsToVerify.Add([string]$data.Path)
if (Test-Path -LiteralPath $data.Path) {
Remove-UltixRegItem -Path $data.Path -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Registry key removed: $($data.Path)") }
}
}
elseif ($data.Type -eq "Folder") {
$targetDir = $data.Path
if (-not [string]::IsNullOrWhiteSpace($targetDir) -and (Test-Path -LiteralPath $targetDir)) {
if (Remove-UltixOneDriveDirectory -TargetDir $targetDir) {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Folder eradicated: $targetDir") }
} else {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Folder partially locked (reboot required): $targetDir") }
}
}
}
} catch {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Error purging $($item.UIDisplayName): $($_.Exception.Message)")
}
}
}
[void](Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware")
foreach ($regPath in ($registryTargetsToVerify | Select-Object -Unique)) {
if (-not [string]::IsNullOrWhiteSpace($regPath)) {
Remove-UltixRegItem -Path $regPath -IgnoreMissing -Module "Z2_Bloatware"
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI " -> Selected OneDrive components eliminated.`n"
}
}
function Invoke-RemoveCapabilities {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No items selected. Operation aborted."; return }
Write-GUI " -> Removing selected Windows Capabilities (CBS Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$total   = $Items.Count
$current = 0
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Removing Capability: $($item.UIDisplayName)")
}
foreach ($cap in $item.ActionData) {
try {
Write-UltixExpertCommand -CommandText "Remove-WindowsCapability -Online -Name '$($cap.Name)'" -Module "Z2_Bloatware"
$capRes = Remove-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop
Write-UltixExpertResult -OutputText "Removed FOD capability: $($cap.Name)" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $capRes -and $capRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $capRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Windows Capabilities (FOD)"
}
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Removed FOD: $($cap.Name)") }
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to remove $($cap.Name): $($_.Exception.Message)") }
}
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI " -> System features (FOD) removal completed.`n"
}
}
function Invoke-GarbageCollector {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> System clean or operation aborted."; return }
Write-GUI " -> Running Appx Garbage Collector (Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$orderedItems = @($Items | Sort-Object @{ Expression = { if ($_.ActionData.Type -eq "Provisioned") { 0 } else { 1 } } })
$total   = $orderedItems.Count
$current = 0
foreach ($item in $orderedItems) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Cleaning: $($item.UIDisplayName)")
}
try {
if ($item.ActionData.Type -eq "Provisioned") {
$provPfn = Resolve-UltixPackageFamilyName -PackageName $item.ActionData.Target
try {
Write-UltixExpertCommand -CommandText "Remove-AppxProvisionedPackage -Online -PackageName '$($item.ActionData.Target)'" -Module "Z2_Bloatware"
$provRes = Remove-AppxProvisionedPackage -Online -PackageName $item.ActionData.Target -ErrorAction Stop
Write-UltixExpertResult -OutputText "Deprovisioned orphaned base: $($item.ActionData.Target)" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $provRes -and $provRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $provRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Appx Deprovision"
}
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Deprovisioned orphaned base: $($item.ActionData.Target)") }
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) {
if ($_.Exception.HResult -in @(-2147024894, -2147024893) -or $_.Exception.Message -match "(?i)0x80070002|0x80070003") {
$UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($item.ActionData.Target) (0x80070002/03) - enforcing Deprovisioned lock.")
} else {
$UltixSync.Logs.Enqueue("    [!] Error removing $($item.UIDisplayName): $($_.Exception.Message)")
}
}
} finally {
if (-not [string]::IsNullOrWhiteSpace($provPfn)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $provPfn -Module "Z2_Bloatware")
}
}
} elseif ($item.ActionData.Type -eq "Framework") {
$usedFallback = $false
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($item.ActionData.Target)' -AllUsers" -Module "Z2_Bloatware"
try {
Remove-AppxPackage -Package $item.ActionData.Target -AllUsers -ErrorAction Stop
} catch {
Write-UltixExpertResult -OutputText "AllUsers failed ($($_.Exception.Message)) -> retrying CurrentUser" -ExitCode 1 -Module "Z2_Bloatware"
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($item.ActionData.Target)'" -Module "Z2_Bloatware"
Remove-AppxPackage -Package $item.ActionData.Target -ErrorAction Stop
$usedFallback = $true
}
$scopeNote = if ($usedFallback) { "CurrentUser fallback" } else { "AllUsers" }
Write-UltixExpertResult -OutputText "Removed orphaned framework: $($item.ActionData.Target) ($scopeNote)" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) {
if ($usedFallback) {
$UltixSync.Logs.Enqueue("    [!] Removed orphaned framework (CurrentUser only - AllUsers failed): $($item.ActionData.Target)")
} else {
$UltixSync.Logs.Enqueue("    [OK] Removed orphaned framework: $($item.ActionData.Target)")
}
}
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Error removing $($item.UIDisplayName): $($_.Exception.Message)")
}
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI " -> Appx Garbage Collector finished its run.`n"
}
}
function Invoke-RemoveBloatware {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No items selected. Operation aborted."; return }
Write-GUI " -> Engaging Aggressive Bloatware & AI Removal (Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
$total   = $Items.Count
$current = 0
$procsToKill = [System.Collections.Generic.List[string]]::new()
foreach ($sel in $Items) {
if ($sel.UIDisplayName -match '(?i)Widgets')          { $procsToKill.Add("Widgets"); $procsToKill.Add("WidgetService") }
if ($sel.UIDisplayName -match '(?i)Copilot|Recall')   { $procsToKill.Add("Copilot"); $procsToKill.Add("aixhost") }
if ($sel.UIDisplayName -match '(?i)Teams')            { $procsToKill.Add("msteams") }
if ($sel.UIDisplayName -match '(?i)New Outlook')      { $procsToKill.Add("olk") }
if ($sel.UIDisplayName -match '(?i)Xbox Game Bar')    { $procsToKill.Add("GameBar") }
}
if ($procsToKill.Count -gt 0) {
[void](Stop-UltixProcess -Name @($procsToKill | Select-Object -Unique) -Module "Z2_Bloatware")
}
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$provisionedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
if (-not [string]::IsNullOrWhiteSpace($p.PackageName)) {
[void]$provisionedSet.Add($p.PackageName)
}
}
$loadedHives = @(Get-UltixUserProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Purging: $($item.UIDisplayName)")
}
if ($item.ActionData.IsRecall -eq $true -or $item.UIDisplayName -match "(?i)Recall") {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [*] Enforcing DisableAIDataAnalysis & TurnOffSavingSnapshots GPO locks...")
}
$aiPolicies = [System.Collections.Generic.List[string]]::new()
$aiPolicies.Add("HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI")
$aiPolicies.Add("HKCU:\Software\Policies\Microsoft\Windows\WindowsAI")
foreach ($h in $loadedHives) {
$aiPolicies.Add("$($h.HiveRoot)\Software\Policies\Microsoft\Windows\WindowsAI")
}
foreach ($pol in ($aiPolicies | Select-Object -Unique)) {
try {
Set-UltixRegValue -Path $pol -Name "DisableAIDataAnalysis" -Value 1 -Type DWord -Module "Z2_Bloatware"
Set-UltixRegValue -Path $pol -Name "TurnOffSavingSnapshots" -Value 1 -Type DWord -Module "Z2_Bloatware"
} catch {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to enforce Recall AI policy at ${pol}: $($_.Exception.Message)") }
}
}
if ($item.ActionData.RecallFeature -eq $true) {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [*] Stripping Windows Recall Optional Feature payload via CBS...")
}
try {
Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -Remove -NoRestart" -Module "Z2_Bloatware"
$recallRes = Disable-WindowsOptionalFeature -Online -FeatureName "Recall" -Remove -NoRestart -ErrorAction Stop
Write-UltixExpertResult -OutputText "Recall feature disabled and payload removed" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $recallRes -and $recallRes.RestartNeeded) { Set-UltixRebootRequired -Reason "Recall Feature" }
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Windows Recall feature disabled and payload removed.") }
} catch {
try {
Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart" -Module "Z2_Bloatware"
$recallRes = Disable-WindowsOptionalFeature -Online -FeatureName "Recall" -NoRestart -ErrorAction Stop
Write-UltixExpertResult -OutputText "Recall feature disabled" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $recallRes -and $recallRes.RestartNeeded) { Set-UltixRebootRequired -Reason "Recall Feature" }
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Windows Recall feature disabled.") }
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] CBS Recall feature modification skipped: $($_.Exception.Message)") }
}
}
}
}
if ($item.UIDisplayName -match "(?i)Copilot") {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [*] Applying local policy constraints for Windows Copilot...")
}
$policies = [System.Collections.Generic.List[string]]::new()
$policies.Add("HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot")
$policies.Add("HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot")
foreach ($h in $loadedHives) {
$policies.Add("$($h.HiveRoot)\Software\Policies\Microsoft\Windows\WindowsCopilot")
}
foreach ($pol in ($policies | Select-Object -Unique)) {
try {
Set-UltixRegValue -Path $pol -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Module "Z2_Bloatware"
} catch {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to enforce Copilot policy at ${pol}: $($_.Exception.Message)") }
}
}
}
foreach ($prov in $item.ActionData.Provisioned) {
if (-not $provisionedSet.Contains($prov.PackageName)) { continue }
$provPfn = Resolve-UltixPackageFamilyName -PackageName $prov.PackageName
try {
Write-UltixExpertCommand -CommandText "Remove-AppxProvisionedPackage -Online -PackageName '$($prov.PackageName)'" -Module "Z2_Bloatware"
$provRes = Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction Stop
[void]$provisionedSet.Remove($prov.PackageName)
Write-UltixExpertResult -OutputText "Deprovisioned base image: $($prov.DisplayName)" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $provRes -and $provRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $provRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Appx Deprovision"
}
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Deprovisioned base image: $($prov.DisplayName)") }
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
[void]$provisionedSet.Remove($prov.PackageName)
if ($null -ne $UltixSync) {
if ($_.Exception.HResult -in @(-2147024894, -2147024893) -or $_.Exception.Message -match "(?i)0x80070002|0x80070003") {
$UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($prov.DisplayName) (0x80070002/03) - enforcing Deprovisioned lock.")
} else {
$UltixSync.Logs.Enqueue("    [-] Error deprovisioning $($prov.DisplayName): $($_.Exception.Message)")
}
}
} finally {
if (-not [string]::IsNullOrWhiteSpace($provPfn)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $provPfn -Module "Z2_Bloatware")
}
}
}
foreach ($pkg in $item.ActionData.Installed) {
$pfn          = $pkg.PackageFamilyName
$usedFallback = $false
try {
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($pkg.PackageFullName)' -AllUsers" -Module "Z2_Bloatware"
try {
Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
} catch {
Write-UltixExpertResult -OutputText "AllUsers failed ($($_.Exception.Message)) -> retrying CurrentUser" -ExitCode 1 -Module "Z2_Bloatware"
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($pkg.PackageFullName)'" -Module "Z2_Bloatware"
Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
$usedFallback = $true
}
$scopeNote = if ($usedFallback) { "CurrentUser fallback" } else { "AllUsers" }
Write-UltixExpertResult -OutputText "Removed Appx package: $($pkg.Name) ($scopeNote)" -ExitCode 0 -Module "Z2_Bloatware"
if (-not [string]::IsNullOrWhiteSpace($pfn)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $pfn -Module "Z2_Bloatware")
}
if ($null -ne $UltixSync) {
if ($usedFallback) {
$UltixSync.Logs.Enqueue("    [!] Removed Appx (CurrentUser only - AllUsers failed): $($pkg.Name)")
} else {
$UltixSync.Logs.Enqueue("    [+] Removed Appx: $($pkg.Name)")
}
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($pkg.Name -match "(?i)Copilot|Recall") {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] API uninstallation blocked for $($pkg.Name). Relying on GPO lockdown.") }
} else {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [-] Error removing $($pkg.Name): $($_.Exception.Message)") }
}
}
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI " -> Aggressive Bloatware Removal completed.`n"
}
}
function Invoke-RemoveCapabilityStubs {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No stubs selected. Operation aborted."; return }
Write-GUI " -> Purging selected CBS Stubs (Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
param([array]$Items)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$total        = $Items.Count
$current      = 0
$removedCount = 0
$permCount    = 0
$failedCount  = 0
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Purging CBS Stub: $($item.UIDisplayName)")
}
try {
Write-UltixExpertCommand -CommandText "Remove-WindowsPackage -Online -PackageName '$($item.ActionData)' -NoRestart" -Module "Z2_Bloatware"
$stubRes = Remove-WindowsPackage -Online -PackageName $item.ActionData -NoRestart -ErrorAction Stop
Write-UltixExpertResult -OutputText "Eradicated CBS stub: $($item.ActionData)" -ExitCode 0 -Module "Z2_Bloatware"
$removedCount++
$needsReboot = ($null -ne $stubRes -and $stubRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $stubRes.RestartNeeded)
if ($needsReboot) {
Set-UltixRebootRequired -Reason "CBS Capability Stubs"
}
if ($null -ne $UltixSync) {
$rbNote = if ($needsReboot) { " (Reboot required)" } else { "" }
$UltixSync.Logs.Enqueue("    [OK] Eradicated stub package: $($item.ActionData)$rbNote")
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
$isPermanent = ($_.Exception.HResult -eq -2146498523 -or $_.Exception.Message -match '(?i)0x800f0825')
if ($isPermanent) {
$permCount++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [*] Skipped permanent/protected CBS package (0x800f0825): $($item.ActionData)")
}
} else {
$failedCount++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Error purging stub: $($_.Exception.Message)")
}
}
}
}
return [PSCustomObject]@{
Removed   = $removedCount
Permanent = $permCount
Failed    = $failedCount
}
} -OnComplete {
param($resOut)
Update-Progress 0
$stat = @($resOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("Removed").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $stat) {
Write-GUI " -> CBS stub purge finished: $($stat.Removed) removed, $($stat.Permanent) permanent/skipped, $($stat.Failed) failed.`n"
} else {
Write-GUI " -> CBS capability stub purge completed.`n"
}
}
}
function Show-AppxGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Scanning installed Appx packages (Background Thread)..."
Update-Progress 20
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$protectedPattern = Get-UltixProtectedAppxRegex
$pkgs = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
Where-Object { $_.NonRemovable -eq $false -and $_.Name -notmatch $protectedPattern } |
Select-Object Name, PackageFullName, PackageFamilyName, IsFramework, Status |
Sort-Object Name)
return $pkgs
} -OnComplete ({
param($output)
Update-Progress 0
[array]$pkgs = @($output | Where-Object { $null -ne $_ })
if ($pkgs.Count -eq 0) {
Write-GUI " -> No removable Appx packages found.`n"
return
}
$cols = @(
@{ Header = "Package Name";    Property = "Name";            Width = 310 }
@{ Header = "Framework";       Property = "IsFramework";     Width = 90  }
@{ Header = "Status";          Property = "Status";          Width = 95  }
@{ Header = "PackageFullName"; Property = "PackageFullName"; Width = 350 }
)
$res = Show-UltixGridModal -Title "WinUltix - Installed Appx Packages" `
-Description "Select Appx packages to remove across all accounts. Protected gaming/system runtimes are hidden." `
-Data $pkgs -Columns $cols -PrimaryButtonText "Remove Selected Appx"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Appx removal cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
param([array]$Selected)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$provByDisplay = @{}
foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
if ([string]::IsNullOrWhiteSpace($p.DisplayName) -or [string]::IsNullOrWhiteSpace($p.PackageName)) { continue }
$key = $p.DisplayName.ToLowerInvariant()
if (-not $provByDisplay.ContainsKey($key)) {
$provByDisplay[$key] = [System.Collections.Generic.List[string]]::new()
}
$provByDisplay[$key].Add($p.PackageName)
}
$total   = $Selected.Count
$current = 0
foreach ($app in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Removing Appx: $($app.Name)")
$dispKey = if (-not [string]::IsNullOrWhiteSpace($app.Name)) { $app.Name.ToLowerInvariant() } else { "" }
if (-not [string]::IsNullOrWhiteSpace($dispKey) -and $provByDisplay.ContainsKey($dispKey)) {
foreach ($provPkgName in $provByDisplay[$dispKey]) {
$provPfn = Resolve-UltixPackageFamilyName -PackageName $provPkgName
try {
Write-UltixExpertCommand -CommandText "Remove-AppxProvisionedPackage -Online -PackageName '$provPkgName'" -Module "Z2_Bloatware"
$provRes = Remove-AppxProvisionedPackage -Online -PackageName $provPkgName -ErrorAction Stop
Write-UltixExpertResult -OutputText "Deprovisioned base image: $($app.Name)" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $provRes -and $provRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $provRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Appx Deprovision"
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($_.Exception.HResult -in @(-2147024894, -2147024893) -or $_.Exception.Message -match "(?i)0x80070002|0x80070003") {
$UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($app.Name) (0x80070002/03) - enforcing Deprovisioned lock.")
} else {
$UltixSync.Logs.Enqueue("    [!] Error deprovisioning $($app.Name): $($_.Exception.Message)")
}
} finally {
if (-not [string]::IsNullOrWhiteSpace($provPfn)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $provPfn -Module "Z2_Bloatware")
}
}
}
$provByDisplay.Remove($dispKey)
}
$usedFallback = $false
try {
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($app.PackageFullName)' -AllUsers" -Module "Z2_Bloatware"
try {
Remove-AppxPackage -Package $app.PackageFullName -AllUsers -ErrorAction Stop
} catch {
Write-UltixExpertResult -OutputText "AllUsers failed ($($_.Exception.Message)) -> retrying CurrentUser" -ExitCode 1 -Module "Z2_Bloatware"
Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$($app.PackageFullName)'" -Module "Z2_Bloatware"
Remove-AppxPackage -Package $app.PackageFullName -ErrorAction Stop
$usedFallback = $true
}
$scopeNote = if ($usedFallback) { "CurrentUser fallback" } else { "AllUsers" }
Write-UltixExpertResult -OutputText "Removed Appx package: $($app.Name) ($scopeNote)" -ExitCode 0 -Module "Z2_Bloatware"
if (-not [string]::IsNullOrWhiteSpace($app.PackageFamilyName)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $app.PackageFamilyName -Module "Z2_Bloatware")
}
if ($usedFallback) {
$UltixSync.Logs.Enqueue("    [!] $($app.Name) removed (CurrentUser only - AllUsers failed).")
} else {
$UltixSync.Logs.Enqueue("    [OK] $($app.Name) removed and deprovisioned.")
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
$UltixSync.Logs.Enqueue("    [!] Error removing $($app.Name): $($_.Exception.Message)")
}
}
} -OnComplete ({
param($nullOut)
Update-Progress 0
Write-GUI " -> Selected Appx removal routine finished.`n"
}.GetNewClosure())
}.GetNewClosure())
}
function Show-AppxProvGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Scanning Provisioned Appx image packages (Background Thread)..."
Update-Progress 20
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$protectedPattern = Get-UltixProtectedAppxRegex
$pkgs = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
Where-Object { $_.DisplayName -notmatch $protectedPattern } |
Select-Object DisplayName, Version, PackageName |
Sort-Object DisplayName)
return $pkgs
} -OnComplete ({
param($output)
Update-Progress 0
[array]$pkgs = @($output | Where-Object { $null -ne $_ })
if ($pkgs.Count -eq 0) {
Write-GUI " -> No provisioned packages found in system image.`n"
return
}
$cols = @(
@{ Header = "Display Name"; Property = "DisplayName"; Width = 340 }
@{ Header = "Version";      Property = "Version";     Width = 140 }
@{ Header = "Package Name"; Property = "PackageName"; Width = 365 }
)
$res = Show-UltixGridModal -Title "WinUltix - Provisioned Appx Image Packages" `
-Description "Select base-image packages to deprovision so they never install for new users." `
-Data $pkgs -Columns $cols -PrimaryButtonText "Deprovision Selected"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Deprovisioning cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
param([array]$Selected)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$total   = $Selected.Count
$current = 0
foreach ($app in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> Deprovisioning: $($app.DisplayName)")
$provPfn = Resolve-UltixPackageFamilyName -PackageName $app.PackageName
try {
Write-UltixExpertCommand -CommandText "Remove-AppxProvisionedPackage -Online -PackageName '$($app.PackageName)'" -Module "Z2_Bloatware"
$provRes = Remove-AppxProvisionedPackage -Online -PackageName $app.PackageName -ErrorAction Stop
Write-UltixExpertResult -OutputText "$($app.DisplayName) deprovisioned from base image" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $provRes -and $provRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $provRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Appx Deprovision"
}
$UltixSync.Logs.Enqueue("    [OK] $($app.DisplayName) deprovisioned.")
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
if ($_.Exception.HResult -in @(-2147024894, -2147024893) -or $_.Exception.Message -match "(?i)0x80070002|0x80070003") {
$UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($app.DisplayName) (0x80070002/03) - enforcing Deprovisioned lock.")
} else {
$UltixSync.Logs.Enqueue("    [!] Error deprovisioning $($app.DisplayName): $($_.Exception.Message)")
}
} finally {
if (-not [string]::IsNullOrWhiteSpace($provPfn)) {
[void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $provPfn -Module "Z2_Bloatware")
}
}
}
} -OnComplete ({
param($nullOut)
Update-Progress 0
Write-GUI " -> Selected Provisioned packages removed from image.`n"
}.GetNewClosure())
}.GetNewClosure())
}
function Show-CapsGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Querying installed Windows Capabilities / FOD (Background Thread)..."
Update-Progress 25
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$nicFodStatus = Get-UltixInboxNicFodStatus
$criticalCapRegex = '^(?i)(DirectX\.Configuration\.Database~|Microsoft\.Windows\.Sense\.Client~|Windows\.Kernel\.LA57~|Windows\.Client\.ShellComponents~|Language\.Basic~~~)'
$caps = @(Get-WindowsCapability -Online -ErrorAction SilentlyContinue |
Where-Object { $_.State -eq 'Installed' } |
ForEach-Object {
$cName  = $_.Name
$isCrit = ($cName -match $criticalCapRegex)
$stateDisp = [string]$_.State
if ($isCrit) {
$stateDisp = "Installed [CRITICAL - LOCKED]"
} elseif ($cName -match '^(?i)Microsoft\.Windows\.Ethernet\.Client\.') {
if ($nicFodStatus.InboxEthActive) {
$isCrit    = $true
$stateDisp = "Installed [INBOX LAN IN USE - LOCKED]"
} else {
$stateDisp = "Installed [OEM Driver Active - Removable]"
}
} elseif ($cName -match '^(?i)Microsoft\.Windows\.Wifi\.Client\.') {
if ($nicFodStatus.InboxWifiActive) {
$isCrit    = $true
$stateDisp = "Installed [INBOX WIFI IN USE - LOCKED]"
} else {
$stateDisp = "Installed [OEM Driver Active - Removable]"
}
} elseif ($cName -match '^(?i)VBSCRIPT~') {
$stateDisp = "Installed [CAUTION: Required by AMD/Legacy Installers]"
}
[PSCustomObject]@{
Name     = $cName
State    = $stateDisp
IsLocked = $isCrit
}
} | Sort-Object IsLocked, Name)
return $caps
} -OnComplete ({
param($output)
Update-Progress 0
[array]$caps = @($output | Where-Object { $null -ne $_ })
if ($caps.Count -eq 0) {
Write-GUI " -> No installed Capabilities returned.`n"
return
}
$cols = @(
@{ Header = "Capability Name (FOD)"; Property = "Name";  Width = 590 }
@{ Header = "State / Driver Check";  Property = "State"; Width = 250 }
)
$res = Show-UltixGridModal -Title "WinUltix - Windows Capabilities (FOD)" `
-Description "Select installed FODs to uninstall. Kernel LA57, ShellComponents, Base Language, DirectX DB, Defender Sense, and active inbox NIC FODs (Red) are locked." `
-Data $caps -Columns $cols -PrimaryButtonText "Uninstall Selected FODs"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Capability removal cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
param([array]$Selected)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$total = $Selected.Count
$current = 0
foreach ($cap in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
if ($cap.IsLocked) { continue }
$UltixSync.Logs.Enqueue(" -> Removing capability: $($cap.Name)")
try {
Write-UltixExpertCommand -CommandText "Remove-WindowsCapability -Online -Name '$($cap.Name)'" -Module "Z2_Bloatware"
$capRes = Remove-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop
Write-UltixExpertResult -OutputText "$($cap.Name) removed" -ExitCode 0 -Module "Z2_Bloatware"
if ($null -ne $capRes -and $capRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $capRes.RestartNeeded) {
Set-UltixRebootRequired -Reason "Windows Capabilities (FOD)"
}
$UltixSync.Logs.Enqueue("    [OK] $($cap.Name) removed.")
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
$UltixSync.Logs.Enqueue("    [!] Failed to remove $($cap.Name): $($_.Exception.Message)")
}
}
} -OnComplete ({
param($nullOut)
Update-Progress 0
Write-GUI " -> Capability removal finished.`n"
}.GetNewClosure())
}.GetNewClosure())
}
function Show-OptFeaturesGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Querying Windows Optional Features (Background Thread)..."
Update-Progress 25
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$criticalFeatRegex = '^(?i)(NetFx4-AdvSrvs|Windows-Defender-Default-Definitions)$'
$feats = @(Get-WindowsOptionalFeature -Online -ErrorAction SilentlyContinue |
ForEach-Object {
$fName   = [string]$_.FeatureName
$rawSt   = [string]$_.State
$isCrit  = ($fName -match $criticalFeatRegex)
$stateDisp = if ($isCrit) {
"$rawSt [CRITICAL - LOCKED]"
} elseif ($rawSt -match 'Pending$') {
"$rawSt [REBOOT PENDING]"
} elseif ($rawSt -eq 'Enabled' -and $fName -eq 'SearchEngine-Client-Package') {
"$rawSt [CAUTION: OS Search]"
} elseif ($rawSt -eq 'Enabled' -and $fName -eq 'Printing-Foundation-Features') {
"$rawSt [CAUTION: Print Stack]"
} else {
$rawSt
}
[PSCustomObject]@{
FeatureName = $fName
State       = $stateDisp
RawState    = $rawSt
IsLocked    = $isCrit
}
} | Sort-Object IsLocked, @{Expression={ if ($_.RawState -match '^Enabled') { 0 } else { 1 } }}, FeatureName)
return $feats
} -OnComplete ({
param($output)
Update-Progress 0
[array]$feats = @($output | Where-Object { $null -ne $_ })
if ($feats.Count -eq 0) {
Write-GUI " -> No Optional Features returned from DISM.`n"
return
}
$cols = @(
@{ Header = "Optional Feature Name"; Property = "FeatureName"; Width = 580 }
@{ Header = "State";                 Property = "State";       Width = 260 }
)
$res = Show-UltixGridModal -Title "WinUltix - Windows Optional Features (DISM)" `
-Description "Inspect and toggle Windows Optional Features (Hyper-V, WSL, Sandbox, SMB1, Recall). Core .NET 4.8 & Defender base definitions (Red) are locked." `
-Data $feats -Columns $cols -PrimaryButtonText "Disable Selected Features" `
-SecondaryButtonText "Enable Selected Features"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Optional feature configuration cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
param([array]$Selected, [string]$Action)
Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
$total   = $Selected.Count
$current = 0
foreach ($feat in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
if ($feat.IsLocked) { continue }
if ($feat.RawState -match 'Pending$') {
Set-UltixRebootRequired -Reason "Optional Features"
$UltixSync.Logs.Enqueue("    [!] Skipped $($feat.FeatureName) - CBS reboot pending ($($feat.RawState)).")
continue
}
if ($Action -eq "Primary" -and $feat.RawState -match '^Disabled') {
$UltixSync.Logs.Enqueue("    [*] Skipped $($feat.FeatureName) - already $($feat.RawState).")
continue
}
if ($Action -ne "Primary" -and $feat.RawState -eq "Enabled") {
$UltixSync.Logs.Enqueue("    [*] Skipped $($feat.FeatureName) - already Enabled.")
continue
}
try {
if ($Action -eq "Primary") {
$UltixSync.Logs.Enqueue(" -> Disabling feature: $($feat.FeatureName)")
Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName '$($feat.FeatureName)' -NoRestart" -Module "Z2_Bloatware"
$featRes = Disable-WindowsOptionalFeature -Online -FeatureName $feat.FeatureName -NoRestart -ErrorAction Stop
Write-UltixExpertResult -OutputText "$($feat.FeatureName) disabled" -ExitCode 0 -Module "Z2_Bloatware"
$needsReboot = ($null -ne $featRes -and $featRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $featRes.RestartNeeded)
if ($needsReboot) {
Set-UltixRebootRequired -Reason "Optional Features"
$UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) disabled (Reboot REQUIRED).")
} else {
$UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) disabled (Applied live).")
}
} else {
$UltixSync.Logs.Enqueue(" -> Enabling feature: $($feat.FeatureName)")
Write-UltixExpertCommand -CommandText "Enable-WindowsOptionalFeature -Online -FeatureName '$($feat.FeatureName)' -All -NoRestart" -Module "Z2_Bloatware"
$featRes = Enable-WindowsOptionalFeature -Online -FeatureName $feat.FeatureName -All -NoRestart -ErrorAction Stop
Write-UltixExpertResult -OutputText "$($feat.FeatureName) enabled" -ExitCode 0 -Module "Z2_Bloatware"
$needsReboot = ($null -ne $featRes -and $featRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $featRes.RestartNeeded)
if ($needsReboot) {
Set-UltixRebootRequired -Reason "Optional Features"
$UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) enabled (Reboot REQUIRED).")
} else {
$UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) enabled (Applied live).")
}
}
} catch {
Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
$isMissingSrc = ($_.Exception.HResult -in @(-2146498529, -2146498298) -or $_.Exception.Message -match '(?i)0x800f081f|0x800f0906')
if ($Action -ne "Primary" -and ($feat.RawState -eq "DisabledWithPayloadRemoved" -or $isMissingSrc)) {
$UltixSync.Logs.Enqueue("    [!] Failed to enable $($feat.FeatureName): payload removed (requires Windows Update or local WIM -Source).")
} else {
$UltixSync.Logs.Enqueue("    [!] Failed to modify $($feat.FeatureName): $($_.Exception.Message)")
}
}
}
} -OnComplete ({
param($nullOut)
Update-Progress 0
Write-GUI " -> Optional Features processing completed.`n"
}.GetNewClosure())
}.GetNewClosure())
}
function Initialize-Z2UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabApps = New-Object System.Windows.Forms.TabPage
$tabApps.Text = "Debloat"
$tabApps.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$rowOneDrive = New-UltixActionRow -Parent $tabApps -Y 20 -MainRGB @(55, 58, 64) `
-Text "Uninstall & Deprovision OneDrive" `
-Description "Completely uninstalls OneDrive, burns its keys across all loaded HKEY_USERS hives, and physically deletes folders across all user profiles." `
-AuditDescription "AUDIT: Scans for active OneDrive installers, multi-profile HKEY_USERS startup keys, and residual folders." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-OneDriveState" -AuditLabel "OneDrive" -ModalTitle "WinUltix - OneDrive" -ModalDescription "Select specific OneDrive traces to eradicate." -ExecutorFunction "Invoke-RemoveOneDrive" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-OneDriveState" -AuditLabel "OneDrive" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
}.GetNewClosure())
$rowBloat = New-UltixActionRow -Parent $tabApps -Y 70 -MainRGB @(135, 50, 50) `
-Text "Aggressive Bloatware & AI Removal" `
-Description "Aggressive, interactive removal of 68 UWP bloatware targets and Windows Recall/Copilot AI telemetry from the system." `
-AuditDescription "AUDIT: Scans the system for target Appx Bloatware, Recall payloads, and prints a detailed footprint report." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-BloatwareState" -AuditLabel "Bloatware (Appx)" -ModalTitle "WinUltix - Bloatware & AI Removal" -ModalDescription "Select components to remove. Detected items are checked by default." -ExecutorFunction "Invoke-RemoveBloatware" -ControlsToDisable $allTabButtons.ToArray()
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-BloatwareState" -AuditLabel "Bloatware (Appx)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
}.GetNewClosure())
$rowCaps = New-UltixActionRow -Parent $tabApps -Y 120 -MainRGB @(55, 58, 64) `
-Text "Remove System Features (FOD Preset)" `
-Description "Interactive removal of 20 unnecessary built-in Features on Demand (Steps Recorder, Quick Assist, WordPad, Fax, Hello Face) in a background CBS thread." `
-AuditDescription "AUDIT: Verifies installed unnecessary Capabilities (FOD)." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilitiesState" -AuditLabel "Built-in Features (FOD)" -ModalTitle "WinUltix - FOD Removal" -ModalDescription "Select features to remove." -ExecutorFunction "Invoke-RemoveCapabilities" -ControlsToDisable $allTabButtons.ToArray()
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilitiesState" -AuditLabel "Built-in Features (FOD)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
}.GetNewClosure())
$rowGC = New-UltixActionRow -Parent $tabApps -Y 170 -MainRGB @(55, 58, 64) `
-Text "Run Appx Framework Garbage Collector" `
-Description "Resolves transitive Appx dependency graphs and removes orphaned UWP frameworks in a background thread." `
-AuditDescription "AUDIT: Scans and lists all orphaned frameworks and base packages that can be safely removed." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-GarbageCollectorState" -AuditLabel "Garbage Collector" -ModalTitle "WinUltix - Garbage Collector" -ModalDescription "Select orphaned packages to remove." -ExecutorFunction "Invoke-GarbageCollector" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-GarbageCollectorState" -AuditLabel "Garbage Collector" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
}.GetNewClosure())
$rowStubs = New-UltixActionRow -Parent $tabApps -Y 220 -MainRGB @(55, 58, 64) `
-Text "Purge Capability Stubs (CBS)" `
-Description "Scans and eradicates underlying CBS Stub packages to permanently declutter the Windows Capabilities list." `
-AuditDescription "AUDIT: Queries CBS registry/payload directly for active stubs." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilityStubState" -AuditLabel "CBS Stubs" -ModalTitle "WinUltix - Stub Purge" -ModalDescription "Select stubs to rip from the CBS store." -ExecutorFunction "Invoke-RemoveCapabilityStubs" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilityStubState" -AuditLabel "CBS Stubs" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
}.GetNewClosure())
$lblInspect = New-Object System.Windows.Forms.Label
$lblInspect.Text = "Manual Package & Feature Inspectors"
$lblInspect.Location = New-Object System.Drawing.Point(15, 272)
$lblInspect.Size = New-Object System.Drawing.Size(380, 20)
$lblInspect.ForeColor = [System.Drawing.Color]::DarkGray
$lblInspect.AccessibleName = "SectionHeader"
$lblInspect.Font = Get-UltixFont -Role "SectionHeader"
$lblWarnInspect = New-Object System.Windows.Forms.Label
$lblWarnInspect.Text = "[!] MANUAL INSPECTORS ONLY - DO NOT SELECT ALL!`r`nFor targeted inspection of what remains after presets."
$lblWarnInspect.Location = New-Object System.Drawing.Point(15, 293)
$lblWarnInspect.Size = New-Object System.Drawing.Size(370, 40)
$lblWarnInspect.BackColor = [System.Drawing.Color]::FromArgb(255, 58, 35, 20)
$lblWarnInspect.ForeColor = [System.Drawing.Color]::Gold
$lblWarnInspect.BorderStyle = "FixedSingle"
$lblWarnInspect.TextAlign = "MiddleCenter"
$lblWarnInspect.Font = Get-UltixFont -Role "SectionHeader" -CustomSize 9.0
$tabApps.Controls.AddRange(@($lblInspect, $lblWarnInspect))
$btnAppxUser = New-UltixButton -Parent $tabApps -X 15 -Y 342 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "Appx (User Accounts)" `
-Description "MANUAL INSPECTOR: Opens a table of all remaining installed Appx packages. Do NOT blindly delete all!" `
-OnClick ({ Show-AppxGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnAppxImg = New-UltixButton -Parent $tabApps -X 205 -Y 342 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "Appx (Base Image)" `
-Description "MANUAL INSPECTOR: Opens a table of Provisioned Appx packages cached in the Windows image." `
-OnClick ({ Show-AppxProvGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnCapsGrid = New-UltixButton -Parent $tabApps -X 15 -Y 392 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "Capabilities (Full FOD)" `
-Description "MANUAL INSPECTOR: Scans all installed Features on Demand (FOD) for selective manual removal." `
-OnClick ({ Show-CapsGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnOptGrid = New-UltixButton -Parent $tabApps -X 205 -Y 392 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "Optional Features (DISM)" `
-Description "MANUAL INSPECTOR: Inspect and symmetrically Enable or Disable Windows Optional Features (Hyper-V, WSL, Sandbox, SMB1, Recall). Core .NET 4.8 & Defender base definitions are locked." `
-OnClick ({ Show-OptFeaturesGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
foreach ($row in @($rowOneDrive, $rowBloat, $rowCaps, $rowGC, $rowStubs)) {
$allTabButtons.AddRange($row.Controls)
}
$allTabButtons.AddRange([System.Windows.Forms.Control[]]@($btnAppxUser, $btnAppxImg, $btnCapsGrid, $btnOptGrid))
$TabControl.Controls.Add($tabApps)
}
function Invoke-RegistryAudit {
param([array]$Rules)
$results  = [System.Collections.Generic.List[PSCustomObject]]::new()
$keyCache = @{}
$testRegEntry = {
param(
[hashtable]$Entry,
[hashtable]$Cache
)
$readRegValue = {
param([string]$TargetPath, [string]$ValName, [string]$ValType, [hashtable]$KeyMap)
if (-not $KeyMap.ContainsKey($TargetPath)) {
$KeyMap[$TargetPath] = if (Test-Path -LiteralPath $TargetPath) {
Get-Item -LiteralPath $TargetPath -ErrorAction SilentlyContinue
} else {
$null
}
}
$rk = $KeyMap[$TargetPath]
if ($null -eq $rk) {
return @{ Key = $null; Exists = $false; Value = $null }
}
$lookup = if ($ValName -eq "" -or $ValName -eq "(Default)") { "" } else { $ValName }
$raw    = $rk.GetValue($lookup, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
if ($null -eq $raw) {
return @{ Key = $rk; Exists = $false; Value = $null }
}
$norm = if ($ValType -eq "DWord" -and $raw -is [int] -and $raw -lt 0) {
[BitConverter]::ToUInt32([BitConverter]::GetBytes($raw), 0)
} else {
$raw
}
return @{ Key = $rk; Exists = $true; Value = $norm }
}
$entryDetected = $true
$readRes       = & $readRegValue $Entry.Path $Entry.Name $Entry.Type $Cache
$regKey        = $readRes.Key
$valueExists   = $readRes.Exists
$currentValue  = $readRes.Value
if (-not $valueExists -and $Entry.ContainsKey("FallbackReadPath") -and -not [string]::IsNullOrWhiteSpace($Entry.FallbackReadPath)) {
$fbRes = & $readRegValue $Entry.FallbackReadPath $Entry.Name $Entry.Type $Cache
if ($fbRes.Exists) {
$valueExists  = $true
$currentValue = $fbRes.Value
}
}
if ($Entry.Expected -eq "DELETE_KEY") {
if ($null -eq $regKey) { $entryDetected = $false }
} elseif ($Entry.Expected -eq "DELETE_VALUE") {
if (-not $valueExists) { $entryDetected = $false }
} elseif ($Entry.ContainsKey("IgnoreIfAbsent") -and $Entry.IgnoreIfAbsent -eq $true -and -not $valueExists) {
$entryDetected = $false
} elseif ($Entry.ContainsKey("ValidValues")) {
if ($valueExists -and ($Entry.ValidValues -contains $currentValue)) {
$entryDetected = $false
}
} elseif ($Entry.ContainsKey("MatchRegex")) {
if ($valueExists -and ([string]$currentValue -match $Entry.MatchRegex)) {
$entryDetected = $false
}
} else {
if ($valueExists -and ([string]$currentValue -eq [string]$Entry.Expected)) {
$entryDetected = $false
}
}
if ($entryDetected -and $Entry.ContainsKey("AltName") -and $null -ne $regKey) {
$altRaw = $regKey.GetValue($Entry.AltName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
if ($null -ne $altRaw -and ([string]$altRaw -eq [string]$Entry.AltExpected)) {
$entryDetected = $false
}
}
return $entryDetected
}
try {
foreach ($rule in $Rules) {
$isDetected = (& $testRegEntry $rule $keyCache)
if (-not $isDetected -and $rule.ContainsKey("CompanionRules") -and $null -ne $rule.CompanionRules) {
foreach ($comp in @($rule.CompanionRules)) {
if (& $testRegEntry $comp $keyCache) {
$isDetected = $true
break
}
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = $rule.UIDisplayName
IsDetected    = $isDetected
OptIn         = [bool]$rule.OptIn
ActionData    = $rule
})
}
} finally {
foreach ($k in $keyCache.Values) {
if ($null -ne $k -and $k -is [System.IDisposable]) { $k.Dispose() }
}
}
return @($results)
}
function Get-RegState_Taskbar {
$rules = @(
@{ UIDisplayName = "Taskbar: Align to Left (Disables Windows 11 center alignment)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "TaskbarAl"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Taskbar: Show Seconds in Clock"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "ShowSecondsInSystemClock"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Taskbar: Hide Search Box (Saves space)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"; Name = "SearchboxTaskbarMode"; Expected = 0; Default = 2; Type = "DWord" }
@{ UIDisplayName = "Taskbar: Disable Dynamic Search Box"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings"; Name = "IsDynamicSearchBoxEnabled"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
@{
UIDisplayName  = "Taskbar: Hide Task View Button"
Path           = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"
Name           = "HideTaskViewButton"
Expected       = 1
Default        = 0
Type           = "DWord"
RestartShell   = $true
CompanionRules = @(
@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "ShowTaskViewButton"; Expected = 0; Default = 1; Type = "DWord" }
)
}
@{ UIDisplayName = "Taskbar: Enable 'End Task' on right-click (Dev feature)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings"; Name = "TaskbarEndTask"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Start Menu: Enforce Classic Layout"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_Layout"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Start Menu: Disable Web Search (Forces local-only, faster search)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "DisableSearchBoxSuggestions"; Expected = 1; Default = 0; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Start Menu: Hide Recommended Section"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "HideRecommendedSection"; Expected = 1; Default = 0; Type = "DWord"; RestartShell = $true }
@{ UIDisplayName = "Start Menu: Disable Recent Docs History"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "NoRecentDocsHistory"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Start Menu: Force Classic Alphabetical List (Disables 26H2 Category Tiles)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start"; Name = "AllAppsViewMode"; Expected = 2; Default = 0; Type = "DWord"; RestartShell = $true }
@{ UIDisplayName = "Start Menu: Hide Recently Opened Files & Jump Lists"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_TrackDocs"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Start Menu: Hide Recently Added & Most Used Apps"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_TrackProgs"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Start Menu: Disable Search Highlights (Bing bloat)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "EnableSearchBoxSearchHighlights"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Start Menu: Disable Tailored Search Suggestions"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "AllowTailoredSearch"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Widgets: Disable News & Interests (Saves RAM/Network)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Dsh"; Name = "AllowNewsAndInterests"; Expected = 0; Default = 1; AltName = "DisableWidgetsBoard"; AltExpected = 1; Type = "DWord"; RestartShell = $true }
@{ UIDisplayName = "Bloat: Disable Consumer Features (Stops auto-installing apps)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent"; Name = "DisableWindowsConsumerFeatures"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "UI: Disable Toast Notifications (Flyouts)"; Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "ToastEnabled"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "UI: Disable Focus Assist (Global)"; Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings"; Name = "NOC_GLOBAL_SETTING_TOASTS_ENABLED"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "UI: Disable App Push Notifications (Policy)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "NoCloudApplicationNotification"; Expected = 1; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "UI: Disable App Toast Notifications (Policy)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "NoToastApplicationNotification"; Expected = 1; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "Search: Disable Bing Web Results (Keeps local queries private)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "DisableWebSearch"; Expected = 1; Default = 0; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Search: Disable Connected Cloud Search Services"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "ConnectedSearchUseWeb"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Search: Disable Location Tracking in Search"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "AllowSearchToUseLocation"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Search: Force Local-Only UI (Disable Bing Search UI)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"; Name = "BingSearchEnabled"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
@{ UIDisplayName = "Search: Disable Search Highlights (Dynamic Web Content)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "EnableDynamicContentInWSB"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_Explorer {
$rules = @(
@{ UIDisplayName = "Explorer: Open to 'This PC' instead of Quick Access"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "LaunchTo"; Expected = 1; Default = 2; Type = "DWord" }
@{ UIDisplayName = "Explorer: Show hidden files and folders"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Hidden"; Expected = 1; Default = 2; Type = "DWord" }
@{ UIDisplayName = "Explorer: Show known file extensions (Security)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "HideFileExt"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Explorer: Run folder windows in a separate process (Stability)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "SeparateProcess"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Explorer: Expand navigation pane to current folder"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "NavPaneExpandToCurrentFolder"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Explorer: Hide Cloud Files in Quick Access"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer"; Name = "ShowCloudFilesInQuickAccess"; Expected = 0; Default = 1; Type = "DWord" }
@{
UIDisplayName        = "Context Menu: Restore Classic Win10 Style"
Path                 = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
Name                 = ""
Expected             = ""
Default              = "DELETE_KEY"
Type                 = "String"
DeleteParentOnRevert = $true
RestartShell         = $true
CompanionRules       = @(
@{
Path                 = "HKCU:\Software\Classes\CLSID\{51668040-5e31-4023-bbe3-149163bd80f1}\InprocServer32"
Name                 = ""
Expected             = ""
Default              = "DELETE_KEY"
Type                 = "String"
DeleteParentOnRevert = $true
}
)
}
@{ UIDisplayName = "Desktop: Show 'This PC' Icon on Desktop"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel"; Name = "{20D04FE0-3AEA-1069-A2D8-08002B30309D}"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Nav Pane: Unpin OneDrive (64-bit shell)"; Path = "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; FallbackReadPath = "HKLM:\SOFTWARE\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; IgnoreIfAbsent = $true; Name = "System.IsPinnedToNameSpaceTree"; Expected = 0; Default = 1; Type = "DWord"; RestartShell = $true }
@{ UIDisplayName = "Nav Pane: Unpin OneDrive (32-bit shell)"; Path = "HKCU:\Software\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; FallbackReadPath = "HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; IgnoreIfAbsent = $true; Name = "System.IsPinnedToNameSpaceTree"; Expected = 0; Default = 1; Type = "DWord"; RestartShell = $true }
@{ UIDisplayName = "UI: Reduce Menu Show Delay from 400ms to 50ms"; Path = "HKCU:\Control Panel\Desktop"; Name = "MenuShowDelay"; Expected = "50"; Default = "400"; Type = "String" }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_Annoyances {
$rules = @(
@{ UIDisplayName = "Power: Disable Modern Standby S0 (Force Hardware S3 Sleep - Desktop/Supported BIOS)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Power"; Name = "PlatformAoAcOverride"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "Security: Disable AutoPlay for all drives"; Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer"; Name = "NoDriveTypeAutoRun"; Expected = 255; Default = 91; Type = "DWord" }
@{ UIDisplayName = "Security: Disable Autoplay Handlers"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers"; Name = "DisableAutoplay"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Accessibility: Disable Sticky Keys prompt (Shift x5)"; Path = "HKCU:\Control Panel\Accessibility\StickyKeys"; Name = "Flags"; Expected = "506"; Default = "510"; Type = "String" }
@{ UIDisplayName = "Accessibility: Disable Filter Keys prompt"; Path = "HKCU:\Control Panel\Accessibility\Keyboard Response"; Name = "Flags"; Expected = "122"; Default = "126"; Type = "String" }
@{ UIDisplayName = "Accessibility: Disable Toggle Keys prompt"; Path = "HKCU:\Control Panel\Accessibility\ToggleKeys"; Name = "Flags"; Expected = "58"; Default = "62"; Type = "String" }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_Privacy {
$rules = @()
$rules += @{ UIDisplayName = "Privacy: Suppress UX Experience Reporting (Telemetry)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\ExperienceReporting"; Name = "SuppressExperienceReporting"; Expected = 1; Default = 0; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Block OS Telemetry & Data Collection"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"; Name = "AllowTelemetry"; Expected = 0; Default = 3; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Disable App Advertising ID"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo"; Name = "Enabled"; Expected = 0; Default = 1; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Disable Timeline & Activity History tracking"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"; Name = "PublishUserActivities"; Expected = 0; Default = 1; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Disable Tailored Experiences"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy"; Name = "TailoredExperiencesWithDiagnosticDataEnabled"; Expected = 0; Default = 1; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Disable Cloud Speech Recognition"; Path = "HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy"; Name = "HasAccepted"; Expected = 0; Default = 1; Type = "DWord" }
$rules += @{ UIDisplayName = "Privacy: Restrict Implicit Ink/Text Collection"; Path = "HKCU:\Software\Microsoft\InputPersonalization"; Name = "RestrictImplicitInkCollection"; Expected = 1; Default = 0; Type = "DWord" }
$rules += @{ UIDisplayName = "Background Apps: Block UWP apps from running globally (Optional)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"; Name = "GlobalUserDisabled"; Expected = 1; Default = 0; Type = "DWord"; OptIn = $true }
$uwpBlocks = @("LetAppsRunInBackground", "LetAppsAccessSync", "LetAppsActivateWithVoice", "LetAppsAccessCallHistory", "LetAppsAccessPhone", "LetAppsAccessMessaging", "LetAppsAccessEmail", "LetAppsAccessContacts", "LetAppsAccessDocuments", "LetAppsAccessDownloads", "LetAppsAccessMusic", "LetAppsAccessPictures", "LetAppsAccessVideos", "LetAppsAccessFileSystem", "LetAppsAccessLocation", "LetAppsAccessMotion", "LetAppsAccessTrustedDevices", "LetAppsSyncWithDevices", "LetAppsAccessDiagnostics", "LetAppsAccessTasks", "LetAppsAccessCalendar")
foreach ($app in $uwpBlocks) { $rules += @{ UIDisplayName = "UWP Permissions: Block $app"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = $app; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord" } }
$uwpOptInBlocks = @("LetAppsAccessIdentity", "LetAppsAccessAccountInfo", "LetAppsAccessBluetooth", "LetAppsAccessRadios", "LetAppsAccessNotifications")
foreach ($optApp in $uwpOptInBlocks) { $rules += @{ UIDisplayName = "UWP Permissions: Block $optApp (Optional - May affect Xbox/BT apps)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = $optApp; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true } }
$rules += @{ UIDisplayName = "UWP Permissions: Block LetAppsAccessCamera (Warning: Blocks Webcams globally)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = "LetAppsAccessCamera"; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
$rules += @{ UIDisplayName = "UWP Permissions: Block LetAppsAccessMicrophone (Warning: Blocks Mics globally)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = "LetAppsAccessMicrophone"; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
$rules += @{ UIDisplayName = "Edge: Disable Startup Boost (Background Process)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"; Name = "StartupBoostEnabled"; Expected = 0; Default = 1; Type = "DWord" }
$rules += @{ UIDisplayName = "Edge: Disable Background Mode"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"; Name = "BackgroundModeEnabled"; Expected = 0; Default = 1; Type = "DWord" }
$cdm = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
$cdmKeys = @("OemPreInstalledAppsEnabled", "PreInstalledAppsEnabled", "SilentInstalledAppsEnabled", "ContentDeliveryAllowed", "FeatureManagementEnabled", "PreInstalledAppsEverEnabled", "SoftLandingEnabled", "SubscribedContentEnabled", "SystemPaneSuggestionsEnabled", "SubscribedContent-310093Enabled", "SubscribedContent-338388Enabled", "SubscribedContent-338389Enabled", "SubscribedContent-338393Enabled", "SubscribedContent-353694Enabled", "SubscribedContent-353696Enabled")
foreach ($k in $cdmKeys) { $rules += @{ UIDisplayName = "Junk Blocker: Disable Content Delivery ($k)"; Path = $cdm; Name = $k; Expected = 0; Default = 1; Type = "DWord" } }
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_SystemBoot {
$ramKB = [WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()
$rules = @(
@{ UIDisplayName = "Boot: Disable Fast Startup (Prevents kernel hibernation bugs)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"; Name = "HiberbootEnabled"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Boot: Disable Explorer Startup Delay (Instant Desktop Load)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize"; Name = "StartupDelayInMSec"; Expected = 0; Default = "DELETE_KEY"; Type = "DWord" }
@{ UIDisplayName = "Kernel: Consolidate SvcHost Processes (Dynamic RAM Threshold)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control"; Name = "SvcHostSplitThresholdInKB"; Expected = $ramKB; Default = 3670016; ValidValues = @($ramKB, ($ramKB + 1048576)); Type = "DWord" }
@{ UIDisplayName = "Security: Block BIOS/UEFI Software Injections (WPBT)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager"; Name = "DisableWpbtExecution"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "System: Block OneDrive File Sync Integration"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive"; Name = "DisableFileSyncNGSC"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "System: Block OneDrive Network Traffic Pre-Sign-In"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive"; Name = "PreventNetworkTrafficPreUserSignIn"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "Security: Disable Remote Desktop (RDP) access"; Path = "HKLM:\System\CurrentControlSet\Control\Terminal Server"; Name = "fDenyTSConnections"; Expected = 1; Default = 0; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "System: Disable Insider Preview Builds"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\PreviewBuilds"; Name = "AllowBuildPreview"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Boot: Enable Verbose Status Messages"; Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"; Name = "verbosestatus"; Expected = 1; Default = 0; Type = "DWord" }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_Mouse {
$rules = @(
@{ UIDisplayName = "Mouse: Disable 'Enhance pointer precision' (Raw Input)"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseSpeed"; Expected = "0"; Default = "1"; Type = "String" }
@{ UIDisplayName = "Mouse: Disable Acceleration Threshold 1"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold1"; Expected = "0"; Default = "6"; Type = "String" }
@{ UIDisplayName = "Mouse: Disable Acceleration Threshold 2"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold2"; Expected = "0"; Default = "10"; Type = "String" }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-RegState_Gaming {
$rules = @(
@{ UIDisplayName = "Gaming: Disable Xbox GameDVR (Reduces stuttering)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR"; Name = "AllowGameDVR"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Gaming: Disable GameDVR Store Config"; Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_Enabled"; Expected = 0; Default = 1; Type = "DWord" }
@{ UIDisplayName = "Gaming: Disable GameDVR Frame Rate Cap (VSync bypass)"; Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_CapFrameRate"; Expected = 0; Default = 1; Type = "DWord" }
@{
UIDisplayName  = "Gaming: Optimize FullScreen Exclusive Behavior"
Path           = "HKCU:\System\GameConfigStore"
Name           = "GameDVR_FSEBehavior"
Expected       = 2
Default        = 0
Type           = "DWord"
CompanionRules = @(
@{ Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_FSEBehaviorMode"; Expected = 2; Default = 0; Type = "DWord" }
@{ Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_HonorUserFSEBehaviorMode"; Expected = 1; Default = 0; Type = "DWord" }
)
}
@{ UIDisplayName = "Gaming: Enable Hardware Accelerated GPU Scheduling (HAGS)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"; Name = "HwSchMode"; Expected = 2; Default = 1; ValidValues = @(2); Type = "DWord" }
@{
UIDisplayName  = "Gaming: Disable Multiplane Overlay (MPO - Fixes VRR/Flicker)"
Path           = "HKLM:\SOFTWARE\Microsoft\Windows\Dwm"
Name           = "OverlayTestMode"
Expected       = 5
Default        = "DELETE_VALUE"
Type           = "DWord"
OptIn          = $true
CompanionRules = @(
@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\Dwm"; Name = "OverlayMinFPS"; Expected = 0; Default = "DELETE_VALUE"; Type = "DWord" }
)
}
@{ UIDisplayName = "Gaming: Enable Windowed Game Optimizations (Flip Model)"; Path = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"; Name = "DirectXUserGlobalSettings"; Expected = "SwapEffectUpgradeEnable=1;"; Default = "DELETE_VALUE"; MatchRegex = "SwapEffectUpgradeEnable=1"; Type = "String" }
@{ UIDisplayName = "Kernel: Disable Paging Executive (Keeps core system in RAM)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management"; Name = "DisablePagingExecutive"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "MMCSS: System Responsiveness (Allocate 100% CPU to Games)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"; Name = "SystemResponsiveness"; Expected = 0; Default = 20; Type = "DWord" }
@{ UIDisplayName = "Network: Remove MMCSS Network Throttling Index"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"; Name = "NetworkThrottlingIndex"; Expected = 4294967295; Default = 10; ValidValues = @(4294967295, -1); Type = "DWord" }
@{ UIDisplayName = "CPU: Optimize Priority Separation (Focus CPU on foreground)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"; Name = "Win32PrioritySeparation"; Expected = 40; Default = 2; ValidValues = @(21, 22, 24, 25, 26, 37, 38, 40, 41, 42); Type = "DWord" }
@{ UIDisplayName = "Power: Disable Windows Power Throttling globally"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling"; Name = "PowerThrottlingOff"; Expected = 1; Default = 0; Type = "DWord" }
@{ UIDisplayName = "MMCSS Profile: GPU Priority (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "GPU Priority"; Expected = 8; Default = 2; Type = "DWord" }
@{ UIDisplayName = "MMCSS Profile: Priority (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "Priority"; Expected = 6; Default = 2; Type = "DWord" }
@{ UIDisplayName = "MMCSS Profile: Scheduling Category (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "Scheduling Category"; Expected = "High"; Default = "Medium"; Type = "String" }
@{ UIDisplayName = "Security: Disable Virtualization Based Security (VBS)(Warning: Lowers memory latency but removes kernel-mode malware protection)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"; Name = "EnableVirtualizationBasedSecurity"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
@{ UIDisplayName = "Security: Disable Hypervisor-protected Code Integrity (HVCI)(Warning: Lowers memory latency but removes kernel-mode malware protection)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity"; Name = "Enabled"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
)
return Invoke-RegistryAudit -Rules $rules
}
function Get-DeterministicSrpGuid {
param([Parameter(Mandatory=$true)][string]$InputString)
$md5 = [System.Security.Cryptography.MD5]::Create()
$hashBytes = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($InputString.ToLowerInvariant()))
$md5.Dispose()
return "{" + ([guid]::new($hashBytes)).ToString().ToUpper() + "}"
}
function Get-RegState_SRP {
$targets = @(
@{ UIDisplayName = "SRP+IFEO Lock: Windows Widgets (Widgets.exe)"; TargetPath = "$env:ProgramFiles\WindowsApps\MicrosoftWindows.Client.WebExperience*\Dashboard\Widgets.exe"; ExeName = "Widgets.exe"; IsCustom = $false }
@{ UIDisplayName = "SRP+IFEO Lock: Compatibility Telemetry (CompatTelRunner.exe)"; TargetPath = "$env:windir\System32\CompatTelRunner.exe"; ExeName = "CompatTelRunner.exe"; IsCustom = $false }
@{ UIDisplayName = "SRP+IFEO Lock: Hardware Telemetry (DeviceCensus.exe)"; TargetPath = "$env:windir\System32\DeviceCensus.exe"; ExeName = "DeviceCensus.exe"; IsCustom = $false }
@{ UIDisplayName = "SRP+IFEO Lock: GameBar Telemetry (GameBarPresenceWriter.exe)"; TargetPath = "$env:windir\System32\GameBarPresenceWriter.exe"; ExeName = "GameBarPresenceWriter.exe"; IsCustom = $false }
@{ UIDisplayName = "SRP+IFEO Lock: Edge Background Updater - Blocks WinGet Edge/WebView2 updates (MicrosoftEdgeUpdate.exe)"; TargetPath = "${env:ProgramFiles(x86)}\Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe"; ExeName = "MicrosoftEdgeUpdate.exe"; IsCustom = $false; OptIn = $true }
)
$customKey = "HKLM:\SOFTWARE\WinUltix\SRP"
if (Test-Path -LiteralPath $customKey) {
$customEntries = Get-Item -LiteralPath $customKey -ErrorAction SilentlyContinue
if ($null -ne $customEntries) {
try {
foreach ($prop in $customEntries.Property) {
$customPath = $customEntries.GetValue($prop, $null)
if (-not [string]::IsNullOrWhiteSpace($customPath)) {
$exeLeaf = [System.IO.Path]::GetFileName($customPath)
$targets += @{ UIDisplayName = "SRP+IFEO Lock (Custom): $prop"; TargetPath = $customPath; ExeName = $exeLeaf; IsCustom = $true }
}
}
} finally {
$customEntries.Dispose()
}
}
}
$results  = [System.Collections.Generic.List[PSCustomObject]]::new()
$srpRoot  = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
$srpBase  = "$srpRoot\0\Paths"
$ifeoBase = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
$srpRootProps = Get-ItemProperty -LiteralPath $srpRoot -Name "DefaultLevel", "TransparentEnabled" -ErrorAction SilentlyContinue
$saferMasterActive = ($null -ne $srpRootProps -and $srpRootProps.DefaultLevel -eq 262144 -and $srpRootProps.TransparentEnabled -eq 1)
foreach ($target in $targets) {
$guid = Get-DeterministicSrpGuid -InputString $target.TargetPath
$ruleKey = "$srpBase\$guid"
$srpRuleProps = Get-ItemProperty -LiteralPath $ruleKey -Name "SaferFlags", "ItemData" -ErrorAction SilentlyContinue
$srpLocked = ($saferMasterActive -and $null -ne $srpRuleProps -and $srpRuleProps.SaferFlags -eq 0)
$ifeoKey = "$ifeoBase\$($target.ExeName)"
$ifeoLocked = $false
if (Test-Path -LiteralPath $ifeoKey) {
$ifeoProps = Get-ItemProperty -LiteralPath $ifeoKey -Name "Debugger", "UseFilter" -ErrorAction SilentlyContinue
if ($target.IsCustom -and $target.TargetPath -notmatch '[\*\?]') {
$filterSubKey = "$ifeoKey\$guid"
$subProps = Get-ItemProperty -LiteralPath $filterSubKey -Name "Debugger", "FilterFullPath" -ErrorAction SilentlyContinue
$ifeoLocked = (
($null -ne $ifeoProps -and $ifeoProps.UseFilter -eq 1 -and $null -ne $subProps -and $subProps.Debugger -match "systray\.exe" -and $subProps.FilterFullPath -eq $target.TargetPath) -or
($null -ne $ifeoProps -and $ifeoProps.Debugger -match "systray\.exe")
)
} else {
$ifeoLocked = ($null -ne $ifeoProps -and $ifeoProps.Debugger -match "systray\.exe")
}
}
$isDetected = -not ($srpLocked -and $ifeoLocked)
$results.Add([PSCustomObject]@{
UIDisplayName = $target.UIDisplayName
IsDetected    = $isDetected
OptIn         = [bool]$target.OptIn
ActionData    = $target
})
}
return @($results)
}
function Invoke-ApplySRP {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$ClearCustomRosterOnSuccess
)
if ($SelectedItems.Count -eq 0) {
Write-GUI " -> No execution locks selected."
return
}
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation, $ClearCustomRosterOnSuccess.IsPresent) -ScriptBlock {
param([array]$Items, [string]$Op, [bool]$ClearCustomRoster)
$total               = $Items.Count
$current             = 0
$errorCount          = 0
$gpUpdateFailed      = $false
$customRosterCleared = $false
$srpRoot  = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
$srpPaths = "$srpRoot\0\Paths"
$ifeoBase = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
$nullStub = "$env:SystemRoot\System32\systray.exe"
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
if ($Op -eq 'Apply') {
$srpSettings = [ordered]@{
"AuthenticodeEnabled" = 0
"DefaultLevel"        = 262144
"TransparentEnabled"  = 1
"PolicyScope"         = 0
}
foreach ($kvp in $srpSettings.GetEnumerator()) {
Set-UltixRegValue -Path $srpRoot -Name $kvp.Key -Value $kvp.Value -Type DWord -Module "Z3_Registry"
}
$exeTypes = [string[]]@("BAT","CMD","COM","EXE","HTA","LNK","MSI","OCX","PIF","REG","SCR","VBS","WSF")
Set-UltixRegValue -Path $srpRoot -Name "ExecutableTypes" -Value $exeTypes -Type MultiString -Module "Z3_Registry"
foreach ($srpContainer in @("$srpRoot\0", "$srpRoot\262144", $srpPaths)) {
if (-not (Test-Path -LiteralPath $srpContainer)) {
[void](Invoke-UltixStep -Command "New-Item -Path '$srpContainer' -Force" -Action {
New-Item -Path $srpContainer -Force -ErrorAction Stop | Out-Null
"Created registry container: $srpContainer"
} -Module "Z3_Registry")
}
}
}
$actionVerb    = if ($Op -eq 'Apply') { "Enforcing" } else { "Removing" }
$policyChanged = $false
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 75)
$UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
} else {
Update-Progress ([int](($current / $total) * 75))
Write-GUI " -> $($actionVerb): $($item.UIDisplayName)"
}
$target       = $item.ActionData
$guid         = Get-DeterministicSrpGuid -InputString $target.TargetPath
$ruleKey      = "$srpPaths\$guid"
$ifeoKey      = "$ifeoBase\$($target.ExeName)"
$filterSubKey = "$ifeoKey\$guid"
try {
if ($Op -eq 'Apply') {
if (Test-Path -LiteralPath $srpPaths) {
foreach ($subKey in @(Get-ChildItem -LiteralPath $srpPaths -ErrorAction SilentlyContinue)) {
$subPath      = $subKey.PSPath
$subChild     = $subKey.PSChildName
$existingData = $null
try {
$existingData = (Get-ItemProperty -LiteralPath $subPath -Name "ItemData" -ErrorAction SilentlyContinue).ItemData
} finally {
if ($null -ne $subKey -and $subKey -is [System.IDisposable]) { $subKey.Dispose() }
}
if ($existingData -eq $target.TargetPath -and $subChild -ne $guid) {
Remove-UltixRegItem -Path $subPath -IgnoreMissing -Module "Z3_Registry"
}
}
}
Set-UltixRegValue -Path $ruleKey -Name "Description" -Value "WinUltix SRP Lockdown" -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $ruleKey -Name "ItemData" -Value $target.TargetPath -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $ruleKey -Name "SaferFlags" -Value 0 -Type DWord -Module "Z3_Registry"
if ($target.IsCustom -and $target.TargetPath -notmatch '[\*\?]') {
Set-UltixRegValue -Path $ifeoKey -Name "UseFilter" -Value 1 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $ifeoKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $filterSubKey -Name "FilterFullPath" -Value $target.TargetPath -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $filterSubKey -Name "Debugger" -Value $nullStub -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $filterSubKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z3_Registry"
} else {
Remove-UltixRegItem -Path $ifeoKey -Name "UseFilter" -IgnoreMissing -Module "Z3_Registry"
Set-UltixRegValue -Path $ifeoKey -Name "Debugger" -Value $nullStub -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $ifeoKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z3_Registry"
}
$procName = [System.IO.Path]::GetFileNameWithoutExtension($target.ExeName)
$killRes  = Stop-UltixProcess -Name $procName -Module "Z3_Registry" -PassThru
if ($killRes.Killed -gt 0) {
& $logLine "    [OK] Flushed active process ($procName) from memory."
}
if ($killRes.Failed -gt 0) {
& $logLine "    [!] Active process ($procName) could not be terminated ($($killRes.Failed) denied); lock will apply on next launch."
}
$policyChanged = $true
} else {
$itemRemoved = $false
if (Test-Path -LiteralPath $srpPaths) {
foreach ($subKey in @(Get-ChildItem -LiteralPath $srpPaths -ErrorAction SilentlyContinue)) {
$subPath  = $subKey.PSPath
$subChild = $subKey.PSChildName
$itemData = $null
try {
$itemData = (Get-ItemProperty -LiteralPath $subPath -Name "ItemData" -ErrorAction SilentlyContinue).ItemData
} finally {
if ($null -ne $subKey -and $subKey -is [System.IDisposable]) { $subKey.Dispose() }
}
if ($subChild -eq $guid -or $itemData -eq $target.TargetPath) {
Remove-UltixRegItem -Path $subPath -Module "Z3_Registry"
$itemRemoved   = $true
$policyChanged = $true
}
}
}
if (Test-Path -LiteralPath $ifeoKey) {
if (Test-Path -LiteralPath $filterSubKey) {
Remove-UltixRegItem -Path $filterSubKey -IgnoreMissing -Module "Z3_Registry"
$itemRemoved   = $true
$policyChanged = $true
}
$isManaged = (Get-ItemProperty -LiteralPath $ifeoKey -Name "WinUltixManaged" -ErrorAction SilentlyContinue).WinUltixManaged
$dbgVal    = (Get-ItemProperty -LiteralPath $ifeoKey -Name "Debugger" -ErrorAction SilentlyContinue).Debugger
if ($isManaged -eq 1 -or $dbgVal -match "systray\.exe") {
if (-not $target.IsCustom -or $dbgVal -match "systray\.exe") {
Remove-UltixRegItem -Path $ifeoKey -Name "Debugger" -IgnoreMissing -Module "Z3_Registry"
}
$remainingSubKeys = @(Get-ChildItem -LiteralPath $ifeoKey -ErrorAction SilentlyContinue)
$remSubCount = $remainingSubKeys.Count
foreach ($rk in $remainingSubKeys) {
if ($null -ne $rk -and $rk -is [System.IDisposable]) { $rk.Dispose() }
}
if ($remSubCount -eq 0) {
Remove-UltixRegItem -Path $ifeoKey -Name "UseFilter" -IgnoreMissing -Module "Z3_Registry"
Remove-UltixRegItem -Path $ifeoKey -Name "WinUltixManaged" -IgnoreMissing -Module "Z3_Registry"
}
$remainingProps = @()
$ifeoItem = Get-Item -LiteralPath $ifeoKey -ErrorAction SilentlyContinue
if ($null -ne $ifeoItem) {
try { $remainingProps = @($ifeoItem.Property) } finally { $ifeoItem.Dispose() }
}
if ($remSubCount -eq 0 -and $remainingProps.Count -eq 0) {
Remove-UltixRegItem -Path $ifeoKey -IgnoreMissing -Module "Z3_Registry"
}
$itemRemoved   = $true
$policyChanged = $true
}
}
if ($itemRemoved) {
& $logLine "    [OK] SRP & IFEO restriction rules purged from registry."
} else {
& $logLine "    [*] No active SRP/IFEO lock found for this target (No-op)."
}
}
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to modify execution lock ($($item.UIDisplayName)): $($_.Exception.Message)"
}
}
if ($Op -eq 'Revert' -and (Test-Path -LiteralPath $srpPaths)) {
$remainingSrp = @(Get-ChildItem -LiteralPath $srpPaths -ErrorAction SilentlyContinue)
$remSrpCount  = $remainingSrp.Count
foreach ($rs in $remainingSrp) {
if ($null -ne $rs -and $rs -is [System.IDisposable]) { $rs.Dispose() }
}
if ($remSrpCount -eq 0) {
try {
Remove-UltixRegItem -Path $srpRoot -IgnoreMissing -Module "Z3_Registry"
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to remove empty Safer root key: $($_.Exception.Message)"
}
}
}
if ($Op -eq 'Revert' -and $ClearCustomRoster) {
if ($errorCount -eq 0) {
$customSrpKey = "HKLM:\SOFTWARE\WinUltix\SRP"
if (Test-Path -LiteralPath $customSrpKey) {
try {
Remove-UltixRegItem -Path $customSrpKey -IgnoreMissing -Module "Z3_Registry"
$customRosterCleared = $true
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to purge custom SRP roster ($customSrpKey): $($_.Exception.Message)"
}
}
} else {
& $logLine "    [!] Retained custom SRP roster (HKLM:\SOFTWARE\WinUltix\SRP) because $errorCount revert error(s) occurred."
}
}
$exitCode = $null
if ($policyChanged) {
& $logLine " -> Refreshing Safer API policy tokens (gpupdate.exe /force in background)..."
if ($null -ne $UltixSync) { $UltixSync.Progress = 85 }
try {
$exitCode = Invoke-UltixExe -FilePath "gpupdate.exe" -Arguments @("/force") -Module "Z3_Registry"
if ($exitCode -ne 0) {
$gpUpdateFailed = $true
$errorCount++
& $logLine "    [ERROR] gpupdate.exe /force failed (ExitCode: $exitCode). Safer API tokens may require sign-out or reboot."
}
} catch {
$gpUpdateFailed = $true
$errorCount++
& $logLine "    [ERROR] Failed to execute gpupdate.exe /force: $($_.Exception.Message)"
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixSrpResult      = $true
PolicyChanged       = $policyChanged
ExitCode            = $exitCode
GpUpdateFailed      = $gpUpdateFailed
ErrorCount          = $errorCount
CustomRosterCleared = $customRosterCleared
Operation           = $Op
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$res = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixSrpResult").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $res) {
if ($res.PolicyChanged -and -not $res.GpUpdateFailed -and $res.ExitCode -eq 0) {
Write-GUI "    [OK] Kernel IFEO and AuthZ policy tokens updated (ExitCode: $($res.ExitCode))."
}
if ($res.CustomRosterCleared) {
Write-GUI "    [OK] Custom SRP+IFEO tracking roster (HKLM:\SOFTWARE\WinUltix\SRP) purged."
}
if ($res.ErrorCount -gt 0) {
Write-GUI " -> [!] Execution lock operation finished with $($res.ErrorCount) error(s) ($Operation).`n"
} elseif ($res.PolicyChanged) {
Write-GUI " -> Execution lock operation completed ($Operation).`n"
} else {
Write-GUI " -> Execution lock operation completed ($Operation - no active locks changed).`n"
}
} else {
Write-GUI " -> Execution lock operation completed ($Operation).`n"
}
}.GetNewClosure())
}
function Invoke-ApplyRegistry {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[Parameter(Mandatory=$true)][string]$CategoryName,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[switch]$RefreshShell
)
if ($SelectedItems.Count -eq 0) {
Write-GUI " -> No tweaks selected."
return
}
$doShellRefresh = $RefreshShell.IsPresent
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $CategoryName, $Operation) -ScriptBlock {
param([array]$Items, [string]$CatName, [string]$Op)
$total        = $Items.Count
$current      = 0
$errorCount   = 0
$touchedMouse = $false
$actionVerb   = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
$invokeWithAclEscalation = {
param([string]$RegPath, [scriptblock]$OpBlock)
try {
& $OpBlock
} catch {
$aclTarget = $RegPath -replace '^Registry::HKEY_CLASSES_ROOT\\', 'HKLM:\SOFTWARE\Classes\'
if ($aclTarget -match '^HKLM:\\' -and (Get-Command -Name Grant-UltixRegistryKeyAccess -ErrorAction SilentlyContinue)) {
Grant-UltixRegistryKeyAccess -RegistryPath $aclTarget
& $OpBlock
} else {
throw
}
}
}
$markRebootIfNeeded = {
param($RuleObj)
if ($RuleObj.Name -in @("PlatformAoAcOverride", "DisableWpbtExecution", "SvcHostSplitThresholdInKB", "HwSchMode", "OverlayTestMode", "OverlayMinFPS", "DisablePagingExecutive", "EnableVirtualizationBasedSecurity") -or
$RuleObj.Path -match 'HypervisorEnforcedCodeIntegrity') {
Set-UltixRebootRequired -Reason "Kernel/Boot Reg"
}
}
$disarmUcpdDriver = {
$ucpdRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\UCPD"
if (Test-Path -LiteralPath $ucpdRegPath) {
$ucpdStart = (Get-ItemProperty -LiteralPath $ucpdRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
if ($null -ne $ucpdStart -and [int]$ucpdStart -ne 4) {
Set-ProtectedServiceStart -ServiceName "UCPD" -StartValue 4 -Module "Z3_Registry"
[void](Invoke-UltixStep -Command "Disable-ScheduledTask -TaskPath '\Microsoft\Windows\AppxDeploymentClient\' -TaskName 'UCPD velocity'" -Action {
$ucpdTask = Get-ScheduledTask -TaskPath "\Microsoft\Windows\AppxDeploymentClient\" -TaskName "UCPD velocity" -ErrorAction SilentlyContinue
if ($null -eq $ucpdTask) {
"Task not present (No-op)"
} else {
Disable-ScheduledTask -InputObject $ucpdTask -ErrorAction Stop | Out-Null
"Disarmed UCPD velocity task"
}
} -Module "Z3_Registry")
Set-UltixRebootRequired -Reason "UCPD Filter"
return $true
}
}
return $false
}
$testUcpdKernelActive = {
$sc = $null
try {
$sc = New-Object System.ServiceProcess.ServiceController("UCPD")
return ($sc.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running)
} catch {
return $false
} finally {
if ($null -ne $sc) { $sc.Dispose() }
}
}
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
} else {
Update-Progress ([int](($current / $total) * 100))
Write-GUI " -> $($actionVerb): $($item.UIDisplayName)"
}
$reg = $item.ActionData
$entriesToProcess = [System.Collections.Generic.List[hashtable]]::new()
$entriesToProcess.Add($reg)
if ($reg.ContainsKey("CompanionRules") -and $null -ne $reg.CompanionRules) {
foreach ($comp in @($reg.CompanionRules)) {
$entriesToProcess.Add($comp)
}
}
foreach ($entry in $entriesToProcess) {
if ($entry.Path -eq "HKCU:\Control Panel\Mouse") {
$touchedMouse = $true
}
$entryLabel  = if ([string]::IsNullOrEmpty($entry.Name)) { $entry.Path } else { $entry.Name }
$targetValue = if ($Op -eq 'Apply') { $entry.Expected } else { $entry.Default }
if ($null -eq $targetValue -and $Op -eq 'Revert') {
$errorCount++
& $logLine "    [!] Missing 'Default' property in array definition ($entryLabel). Skipping."
continue
}
$altSynced          = $false
$ucpdActiveInKernel = $false
try {
if ($targetValue -eq 'DELETE_KEY') {
if (Test-Path -LiteralPath $entry.Path) {
& $invokeWithAclEscalation $entry.Path {
Remove-UltixRegItem -Path $entry.Path -Module "Z3_Registry"
}
}
if ($entry.DeleteParentOnRevert -eq $true) {
$parentKey = Split-Path -Path $entry.Path -Parent
if ($parentKey -match '\\CLSID\\\{[0-9A-Fa-f-]{36}\}$' -and (Test-Path -LiteralPath $parentKey)) {
Remove-UltixRegItem -Path $parentKey -IgnoreMissing -Module "Z3_Registry"
}
}
continue
}
if ($targetValue -eq 'DELETE_VALUE') {
if (Test-Path -LiteralPath $entry.Path) {
if ($entry.Name -eq "DirectXUserGlobalSettings") {
$existingDx = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
$cleanedDx  = ($existingDx -replace "SwapEffectUpgradeEnable=\d+;?", "").Trim()
if ([string]::IsNullOrWhiteSpace($cleanedDx)) {
Remove-UltixRegItem -Path $entry.Path -Name $entry.Name -IgnoreMissing -Module "Z3_Registry"
} else {
Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $cleanedDx -Type String -Module "Z3_Registry"
}
} else {
& $invokeWithAclEscalation $entry.Path {
Remove-UltixRegItem -Path $entry.Path -Name $entry.Name -IgnoreMissing -Module "Z3_Registry"
}
& $markRebootIfNeeded $entry
}
}
continue
}
if ($Op -eq 'Apply' -and $entry.ContainsKey("ValidValues") -and (Test-Path -LiteralPath $entry.Path)) {
$curRaw = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
if ($null -ne $curRaw) {
$curNorm = if ($entry.Type -eq "DWord" -and $curRaw -is [int] -and $curRaw -lt 0) {
[BitConverter]::ToUInt32([BitConverter]::GetBytes($curRaw), 0)
} else {
$curRaw
}
if ($entry.ValidValues -contains $curNorm -or $entry.ValidValues -contains $curRaw) {
if ($entry.Name -eq "Win32PrioritySeparation" -and $curNorm -ne $entry.Expected) {
& $logLine ("    [OK] Preserved active Quantum Scheduler preset (0x{0:X2} / {0} dec)." -f [int]$curNorm)
}
continue
}
}
}
if ($entry.ContainsKey("AltName")) {
try {
[void](& $disarmUcpdDriver)
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to disarm UCPD service/task: $($_.Exception.Message)"
}
$ucpdActiveInKernel = (& $testUcpdKernelActive)
if ($Op -eq 'Apply') {
try {
Set-UltixRegValue -Path $entry.Path -Name $entry.AltName -Value $entry.AltExpected -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $entry.Path -Name "DisableWidgetsOnLockScreen" -Value 1 -Type DWord -Module "Z3_Registry"
$altSynced = $true
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to enforce $($entry.AltName) policy: $($_.Exception.Message)"
}
} else {
try {
Remove-UltixRegItem -Path $entry.Path -Name $entry.AltName -IgnoreMissing -Module "Z3_Registry"
Remove-UltixRegItem -Path $entry.Path -Name "DisableWidgetsOnLockScreen" -IgnoreMissing -Module "Z3_Registry"
$altSynced = $true
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to revert $($entry.AltName) policy: $($_.Exception.Message)"
}
}
}
if ($entry.Name -eq "DirectXUserGlobalSettings" -and $Op -eq 'Apply') {
$existingDx = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
if ([string]::IsNullOrWhiteSpace($existingDx)) {
$newDx = "SwapEffectUpgradeEnable=1;"
} elseif ($existingDx -match "SwapEffectUpgradeEnable=\d+") {
$newDx = $existingDx -replace "SwapEffectUpgradeEnable=\d+", "SwapEffectUpgradeEnable=1"
} else {
$sep   = if ($existingDx.EndsWith(";")) { "" } else { ";" }
$newDx = "$existingDx${sep}SwapEffectUpgradeEnable=1;"
}
Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $newDx -Type String -Module "Z3_Registry"
} elseif ($entry.ContainsKey("AltName") -and $ucpdActiveInKernel) {
$ucpdState = @{ Intercepted = $false }
[void](Invoke-UltixStep -Command "Set-ItemProperty -LiteralPath '$($entry.Path)' -Name '$($entry.Name)' -Value $targetValue -Type $($entry.Type) -Force" -Action {
try {
if (-not (Test-Path -LiteralPath $entry.Path)) {
New-Item -Path $entry.Path -Force -ErrorAction Stop | Out-Null
}
Set-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -Value $targetValue -Type $entry.Type -Force -ErrorAction Stop | Out-Null
"$($entry.Name) = $targetValue ($($entry.Type))"
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
if (-not $altSynced) { throw }
$ucpdState.Intercepted = $true
"Intercepted by active UCPD.sys filter (bypassed via $($entry.AltName); reboot required)"
}
} -Module "Z3_Registry")
if ($ucpdState.Intercepted) {
Set-UltixRebootRequired -Reason "UCPD Filter"
if ($Op -eq 'Apply') {
& $logLine "    [+] Bypassed active UCPD.sys filter via $($entry.AltName)=$($entry.AltExpected) (Reboot required to unload UCPD.sys)."
} else {
& $logLine "    [+] Reverted $($entry.AltName) policy; reboot required to unload active UCPD.sys filter and restore $($entry.Name)."
}
} else {
& $markRebootIfNeeded $entry
}
} else {
& $invokeWithAclEscalation $entry.Path {
Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $targetValue -Type $entry.Type -Module "Z3_Registry"
}
& $markRebootIfNeeded $entry
}
} catch {
if ($entry.ContainsKey("AltName") -and $altSynced) {
try {
[void](& $disarmUcpdDriver)
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to disarm UCPD service/task: $($_.Exception.Message)"
}
Set-UltixRebootRequired -Reason "UCPD Filter"
if ($Op -eq 'Apply') {
& $logLine "    [+] Bypassed UCPD.sys filter via $($entry.AltName)=$($entry.AltExpected) & disarmed UCPD driver (Reboot required)."
} else {
& $logLine "    [+] Reverted $($entry.AltName) policy & disarmed UCPD filter (Reboot unlocks $($entry.Name))."
}
} else {
$errorCount++
& $logLine "    [ERROR] Failed to modify key ($entryLabel): $($_.Exception.Message)"
}
}
}
}
if ($touchedMouse) {
try {
$mProps = Get-ItemProperty -LiteralPath "HKCU:\Control Panel\Mouse" -Name "MouseThreshold1", "MouseThreshold2", "MouseSpeed" -ErrorAction SilentlyContinue
$t1 = if ($null -ne $mProps -and $mProps.MouseThreshold1 -match '^\d+$') { [int]$mProps.MouseThreshold1 } else { 0 }
$t2 = if ($null -ne $mProps -and $mProps.MouseThreshold2 -match '^\d+$') { [int]$mProps.MouseThreshold2 } else { 0 }
$sp = if ($null -ne $mProps -and $mProps.MouseSpeed -match '^\d+$')      { [int]$mProps.MouseSpeed }      else { 0 }
[void](Invoke-UltixStep -Command "[WinUltix.NativeMethods]::ApplyLiveMouseParams($t1, $t2, $sp)" -Action {
if (-not [WinUltix.NativeMethods]::ApplyLiveMouseParams($t1, $t2, $sp)) {
throw "user32!SystemParametersInfoW(SPI_SETMOUSE) returned false"
}
"Live-reloaded win32kfull.sys pointer curve ($t1/$t2/$sp)"
} -Module "Z3_Registry")
& $logLine "    [OK] Live-reloaded win32kfull.sys pointer acceleration table (SPI_SETMOUSE: $t1/$t2/$sp)."
} catch {
$errorCount++
& $logLine "    [!] Live SPI_SETMOUSE reload failed (changes will apply on next logon): $($_.Exception.Message)"
}
}
return [PSCustomObject]@{
UltixRegResult = $true
ErrorCount     = $errorCount
ProcessedCount = $current
Operation      = $Op
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$resObj   = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixRegResult").Count -gt 0 }) | Select-Object -Last 1
$errCount = if ($null -ne $resObj) { [int]$resObj.ErrorCount } else { 0 }
if ($errCount -gt 0) {
Write-GUI " -> [!] $CategoryName registry modifications finished with $errCount error(s) ($Operation)."
} else {
Write-GUI " -> $CategoryName registry modifications completed ($Operation)."
}
if ($doShellRefresh) {
Update-ShellEnvironment -ModifiedItems $SelectedItems -Module "Z3_Registry"
}
if ($null -eq $UltixSync) {
Write-GUI ""
}
}.GetNewClosure())
}
function Get-StartMenuState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
$pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
$isCleanActive = $false
$sizeTag       = ""
if ($null -ne $pkgDir) {
$binFile   = Get-Item -Path (Join-Path $pkgDir.FullName "LocalState\start2.bin") -Force -ErrorAction SilentlyContinue
$clearedSz = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize
$viewMode  = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -ErrorAction SilentlyContinue).AllAppsViewMode
if ($null -ne $binFile) {
$szKB = [math]::Round($binFile.Length / 1KB, 1)
$sizeTag = " [Current: $szKB KB]"
if ($null -ne $clearedSz -and [math]::Abs($binFile.Length - $clearedSz) -le 512 -and $viewMode -eq 2) {
$isCleanActive = $true
}
}
}
$bakExists = Test-Path -LiteralPath "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
$bakTag    = if ($bakExists) { " | Backup: Ready" } else { "" }
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @([PSCustomObject]@{
UIDisplayName = "Start Menu: Compile Clean 3-Icon Layout (Edge, Settings, Explorer) + Classic List$sizeTag$bakTag"
IsDetected    = (-not $isCleanActive)
ActionData    = @{ Type = "StartMenuReset" }
})
}
function Invoke-StartMenuAudit {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI "--- AUDIT: Start Menu Pins & Layout Mode (Background Thread) ---"
Update-Progress 15
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$UltixSync.Progress = 35
$pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $pkgDir) {
$UltixSync.Logs.Enqueue("  [OK] StartMenuExperienceHost package not found in current user profile.")
$UltixSync.Progress = 100
return
}
$localState = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
$binFile    = Get-Item -Path (Join-Path $localState "start2.bin") -Force -ErrorAction SilentlyContinue
$clearedSz  = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize
if ($null -ne $binFile) {
$szKB = [math]::Round($binFile.Length / 1KB, 2)
if ($null -ne $clearedSz -and [math]::Abs($binFile.Length - $clearedSz) -le 512) {
$UltixSync.Logs.Enqueue("  [OK] Clean minimal layout active: start2.bin ($szKB KB - Edge, Settings, Explorer).")
} else {
$UltixSync.Logs.Enqueue("  [!] Active layout database detected: $($binFile.Name) ($szKB KB).")
}
} else {
$UltixSync.Logs.Enqueue("  [OK] Start Menu binary database is not present.")
}
$UltixSync.Progress = 70
$viewMode  = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -ErrorAction SilentlyContinue).AllAppsViewMode
$trackDocs = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackDocs" -ErrorAction SilentlyContinue).Start_TrackDocs
if ($viewMode -eq 2 -and $trackDocs -eq 0) {
$UltixSync.Logs.Enqueue("  [OK] All Apps View: Classic Alphabetical List (AllAppsViewMode=2) & Recent Files hidden.")
} else {
$UltixSync.Logs.Enqueue("  [!] All Apps View / Recent Files not yet locked to Classic List (Current ViewMode: $(if($null -ne $viewMode){$viewMode}else{'0 - Category Tiles'})).")
}
$provGuid   = "B5292708-1619-419B-9923-E5D9F3925E71"
$policyPath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"
$mdmLock    = (Get-ItemProperty -LiteralPath $policyPath -Name "ConfigureStartPins_ProviderSet" -ErrorAction SilentlyContinue).ConfigureStartPins_ProviderSet
$hasProvKey = (Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid") -or
(Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Enrollments\$provGuid")
if ($mdmLock -eq 1 -or $hasProvKey) {
$UltixSync.Logs.Enqueue("  [!] Residual MDM Start Menu provider/lock detected in PolicyManager ($provGuid).")
} else {
$UltixSync.Logs.Enqueue("  [OK] No residual MDM Start Menu locks or orphaned provider keys found.")
}
$bakExists = Test-Path -LiteralPath "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
$defJson   = Test-Path -LiteralPath "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
$UltixSync.Logs.Enqueue("  [*] Backup (start2_backup.bin): $(if($bakExists){'Present'}else{'None'}) | Default User LayoutModification.json: $(if($defJson){'Provisioned'}else{'Not set'})")
$UltixSync.Progress = 100
} -OnComplete ({
param($nullOut)
Update-Progress 0
Write-GUI ""
}.GetNewClosure())
}
function Clear-StartMenu {
param(
[array]$SelectedItems = @(),
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($Operation -eq 'Revert') {
Write-GUI " -> Restoring original Start Menu layout from backup (start2_backup.bin)..."
Update-Progress 15
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
$ensureExplorerRunning = {
$expProcs    = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
$hasExplorer = ($expProcs.Count -gt 0)
foreach ($ep in $expProcs) {
if ($null -ne $ep) { $ep.Dispose() }
}
if (-not $hasExplorer) {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell restarted" -Module "Z3_Registry")
}
}
$pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $pkgDir) {
& $logLine "    [ERROR] StartMenuExperienceHost package directory not found. Aborting revert."
return [PSCustomObject]@{ UltixStartMenuResult = $true; ErrorCount = 1; Operation = "Revert" }
}
$startStatePath = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
$origBin        = Join-Path $startStatePath "start2.bin"
$bakBin         = "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
$errorCount     = 0
try {
if ($null -ne $UltixSync) { $UltixSync.Progress = 40 }
[void](Stop-UltixProcess -Name @("StartMenuExperienceHost", "ShellExperienceHost", "explorer") -Module "Z3_Registry")
Start-Sleep -Milliseconds 350
if (Test-Path -LiteralPath $bakBin) {
[void](Invoke-UltixStep -Command "Copy-Item -LiteralPath '$bakBin' -Destination '$origBin' -Force" -Action {
Copy-Item -LiteralPath $bakBin -Destination $origBin -Force -ErrorAction Stop
} -SuccessOutput "Restored original start2.bin database" -Module "Z3_Registry")
& $logLine "    [OK] Restored original start2.bin from $bakBin."
} else {
& $logLine "    [*] No start2_backup.bin found in %LOCALAPPDATA%\WinUltix; reverting registry view flags only."
}
Remove-UltixRegItem -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -IgnoreMissing -Module "Z3_Registry"
Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -Value 0 -Type DWord -Module "Z3_Registry"
Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "ShowRecentList" -IgnoreMissing -Module "Z3_Registry"
Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "ShowFrequentList" -IgnoreMissing -Module "Z3_Registry"
Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackDocs" -Value 1 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackProgs" -Value 1 -Type DWord -Module "Z3_Registry"
Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_IrisRecommendations" -IgnoreMissing -Module "Z3_Registry"
Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_AccountNotifications" -IgnoreMissing -Module "Z3_Registry"
Set-UltixRegValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer" -Name "HideRecommendedSection" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer" -Name "NoRecentDocsHistory" -Value 0 -Type DWord -Module "Z3_Registry"
$defaultJsonPath = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
if (Test-Path -LiteralPath $defaultJsonPath) {
[void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$defaultJsonPath' -Force" -Action {
Remove-Item -LiteralPath $defaultJsonPath -Force -ErrorAction Stop
} -SuccessOutput "Removed Default User LayoutModification.json" -Module "Z3_Registry")
}
} catch {
$errorCount++
& $logLine "    [ERROR] Start Menu revert failed: $($_.Exception.Message)"
} finally {
try {
& $ensureExplorerRunning
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to restart explorer.exe: $($_.Exception.Message)"
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
}
return [PSCustomObject]@{
UltixStartMenuResult = $true
ErrorCount           = $errorCount
Operation            = "Revert"
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$res      = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixStartMenuResult").Count -gt 0 }) | Select-Object -Last 1
$errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }
if ($errCount -gt 0) {
Write-GUI " -> [!] Start Menu revert finished with $errCount error(s).`n"
} else {
Write-GUI " -> Start Menu layout and view settings restored.`n"
}
}.GetNewClosure())
return
}
Write-GUI " -> Initializing deterministic Start Menu reset (3-Icon + Classic List + No Recent Files)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
$ensureExplorerRunning = {
param([int]$PostStartDelayMs = 0)
$expProcs    = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
$hasExplorer = ($expProcs.Count -gt 0)
foreach ($ep in $expProcs) {
if ($null -ne $ep) { $ep.Dispose() }
}
if (-not $hasExplorer) {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell started" -Module "Z3_Registry")
if ($PostStartDelayMs -gt 0) {
Start-Sleep -Milliseconds $PostStartDelayMs
}
}
}
$pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $pkgDir) {
& $logLine "    [ERROR] StartMenuExperienceHost package directory not found. Aborting."
return [PSCustomObject]@{ UltixStartMenuResult = $true; ErrorCount = 1; Operation = "Apply" }
}
$startStatePath   = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
$provGuid         = "B5292708-1619-419B-9923-E5D9F3925E71"
$enrollmentPath   = "HKLM:\SOFTWARE\Microsoft\Enrollments\$provGuid"
$providerPath     = "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid\default\Device\Start"
$policyDevicePath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"
$policyLegacyPath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\device\Start"
$policyUserPath   = "HKCU:\Software\Microsoft\Windows\CurrentVersion\PolicyManager\current\user\Start"
$cleanPinsJson = '{"pinnedList":[{"desktopAppId":"MSEdge"},{"packagedAppId":"windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel"},{"desktopAppId":"Microsoft.Windows.Explorer"}]}'
$hadEnrollmentBefore = $true
$errorCount          = 0
try {
if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }
& $logLine " -> [1/7] Disabling ContentDeliveryManager, Recent Files & forcing Classic Alphabetical List..."
$cdmPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
if (Test-Path -LiteralPath $cdmPath) {
foreach ($cdmName in @("OemPreInstalledAppsEnabled", "PreInstalledAppsEnabled", "PreInstalledAppsEverEnabled", "SilentInstalledAppsEnabled", "ContentDeliveryAllowed", "SubscribedContentEnabled")) {
Set-UltixRegValue -Path $cdmPath -Name $cdmName -Value 0 -Type DWord -Module "Z3_Registry"
}
Remove-UltixRegItem -Path "$cdmPath\SuggestedApps" -IgnoreMissing -Module "Z3_Registry"
}
$advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
if (Test-Path -LiteralPath $advPath) {
Set-UltixRegValue -Path $advPath -Name "Start_TrackDocs" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $advPath -Name "Start_TrackProgs" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $advPath -Name "Start_IrisRecommendations" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $advPath -Name "Start_AccountNotifications" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $advPath -Name "Start_Layout" -Value 1 -Type DWord -Module "Z3_Registry"
}
$expPolPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"
Set-UltixRegValue -Path $expPolPath -Name "HideRecommendedSection" -Value 1 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $expPolPath -Name "NoRecentDocsHistory" -Value 1 -Type DWord -Module "Z3_Registry"
$recentDir = "$env:APPDATA\Microsoft\Windows\Recent"
if (Test-Path -LiteralPath $recentDir) {
[void](Invoke-UltixStep -Command "Remove-Item -Path '$recentDir\*','$recentDir\AutomaticDestinations\*' -Force" -Action {
Get-ChildItem -LiteralPath $recentDir -File -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
if (Test-Path -LiteralPath "$recentDir\AutomaticDestinations") {
Get-ChildItem -LiteralPath "$recentDir\AutomaticDestinations" -File -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
}
} -SuccessOutput "Cleared Recent items & JumpList destinations" -Module "Z3_Registry")
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }
& $logLine " -> [2/7] Injecting temporary MDM PolicyManager provider context..."
$hadEnrollmentBefore = (Test-Path -LiteralPath $enrollmentPath)
[void](Invoke-UltixStep -Command "New-Item -Path '$enrollmentPath','$providerPath' -Force" -Action {
if (-not (Test-Path -LiteralPath $enrollmentPath)) {
New-Item -Path $enrollmentPath -Force -ErrorAction Stop | Out-Null
}
Set-ItemProperty -LiteralPath $enrollmentPath -Name "EnrollmentState" -Value 1 -Type DWord -Force -ErrorAction Stop
Set-ItemProperty -LiteralPath $enrollmentPath -Name "EnrollmentType" -Value 6 -Type DWord -Force -ErrorAction Stop
Set-ItemProperty -LiteralPath $enrollmentPath -Name "IsFederated" -Value 0 -Type DWord -Force -ErrorAction Stop
Set-ItemProperty -LiteralPath $enrollmentPath -Name "ProviderID" -Value "MS DM Server" -Type String -Force -ErrorAction Stop
if (-not (Test-Path -LiteralPath $providerPath)) {
New-Item -Path $providerPath -Force -ErrorAction Stop | Out-Null
}
Set-ItemProperty -LiteralPath $providerPath -Name "ConfigureStartPins" -Value $cleanPinsJson -Type String -Force -ErrorAction Stop
Set-ItemProperty -LiteralPath $providerPath -Name "ConfigureStartPins_LastWrite" -Value 1 -Type DWord -Force -ErrorAction Stop
"Provisioned temporary MDM node ($provGuid)"
} -Module "Z3_Registry")
Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins" -Value $cleanPinsJson -Type String -Module "Z3_Registry"
Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins_ProviderSet" -Value 1 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins_WinningProvider" -Value $provGuid -Type String -Module "Z3_Registry"
if ($null -ne $UltixSync) { $UltixSync.Progress = 45 }
& $logLine " -> [3/7] Purging CloudStore tile grid and enforcing AllAppsViewMode=2 (List View)..."
$cloudStoreRoot = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current"
if (Test-Path -LiteralPath $cloudStoreRoot) {
[void](Invoke-UltixStep -Command "Get-ChildItem '$cloudStoreRoot' | Where-Object { `$_.PSChildName -match 'start\.tilegrid|unifiedtile|start\.allapps|start\.properties' } | Remove-Item -Recurse -Force" -Action {
foreach ($csKey in @(Get-ChildItem -LiteralPath $cloudStoreRoot -ErrorAction SilentlyContinue)) {
$csPath  = $csKey.PSPath
$csChild = $csKey.PSChildName
if ($csKey -is [System.IDisposable]) { $csKey.Dispose() }
if ($csChild -match "start\.tilegrid|unifiedtile|start\.allapps|start\.properties") {
Remove-Item -LiteralPath $csPath -Recurse -Force -ErrorAction SilentlyContinue
}
}
} -SuccessOutput "Purged CloudStore Start tile grid caches" -Module "Z3_Registry")
}
$startRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start"
Remove-UltixRegItem -Path $startRegPath -IgnoreMissing -Module "Z3_Registry"
Set-UltixRegValue -Path $startRegPath -Name "AllAppsViewMode" -Value 2 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $startRegPath -Name "ShowRecentList" -Value 0 -Type DWord -Module "Z3_Registry"
Set-UltixRegValue -Path $startRegPath -Name "ShowFrequentList" -Value 0 -Type DWord -Module "Z3_Registry"
$origBin   = Join-Path $startStatePath "start2.bin"
$bakDir    = "$env:LOCALAPPDATA\WinUltix"
$bakBin    = "$bakDir\start2_backup.bin"
$prevClean = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize
$isAlreadyClean = ($null -ne $prevClean -and (Test-Path -LiteralPath $origBin) -and [math]::Abs((Get-Item -LiteralPath $origBin -Force).Length - $prevClean) -le 512)
if ((Test-Path -LiteralPath $origBin) -and -not (Test-Path -LiteralPath $bakBin) -and -not $isAlreadyClean) {
try {
[void](Invoke-UltixStep -Command "Copy-Item -LiteralPath '$origBin' -Destination '$bakBin' -Force" -Action {
if (-not (Test-Path -LiteralPath $bakDir)) { New-Item -Path $bakDir -ItemType Directory -Force -ErrorAction Stop | Out-Null }
Copy-Item -LiteralPath $origBin -Destination $bakBin -Force -ErrorAction Stop
} -SuccessOutput "Backed up original start2.bin" -Module "Z3_Registry")
} catch {
& $logLine "    [!] Failed to archive original start2_backup.bin: $($_.Exception.Message)"
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 60 }
& $logLine " -> [4/7] Recycling Explorer & wiping locked start2.bin database..."
[void](Stop-UltixProcess -Name @("StartMenuExperienceHost", "ShellExperienceHost", "explorer") -Module "Z3_Registry")
Start-Sleep -Milliseconds 300
[void](Invoke-UltixStep -Command "Remove-Item -Path '$startStatePath\start*.bin*' -Force" -Action {
for ($attempt = 1; $attempt -le 6; $attempt++) {
[void](Stop-UltixProcess -Name @("StartMenuExperienceHost"))
Get-ChildItem -Path $startStatePath -Filter "start*.bin*" -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
$binFull = $_.FullName
try {
$_.Attributes = 'Normal'
Remove-Item -LiteralPath $binFull -Force -ErrorAction Stop
} catch {
$trashBin = Join-Path -Path $env:TEMP -ChildPath "WinUltix_StartBin_$([guid]::NewGuid().ToString('N')).tmp"
Move-Item -LiteralPath $binFull -Destination $trashBin -Force -ErrorAction SilentlyContinue
}
}
if (-not (Test-Path -LiteralPath (Join-Path $startStatePath "start2.bin"))) { break }
Start-Sleep -Milliseconds 60
}
if (Test-Path -LiteralPath (Join-Path $startStatePath "start2.bin")) {
throw "Unable to remove locked start2.bin after 6 attempts"
}
"Wiped locked start2.bin database"
} -Module "Z3_Registry")
& $ensureExplorerRunning 800
if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }
& $logLine " -> [5/7] Invoking COM IApplicationActivationManager to compile clean start2.bin..."
try {
[void](Invoke-UltixStep -Command "(New-Object WinUltix.AppActivator).ActivateApplication('Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App', `$null, 0, [ref]`$activatedPid)" -Action {
$appActivator = $null
try {
$appActivator = New-Object WinUltix.AppActivator
[uint32]$activatedPid = 0
[void]$appActivator.ActivateApplication("Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App", $null, 0, [ref]$activatedPid)
"Activated StartMenuExperienceHost (PID: $activatedPid)"
} finally {
if ($null -ne $appActivator -and [System.Runtime.InteropServices.Marshal]::IsComObject($appActivator)) {
[void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($appActivator)
}
}
} -Module "Z3_Registry")
} catch {
& $logLine "    [!] COM AppActivator failed (StartMenuExperienceHost activation): $($_.Exception.Message)"
}
$compiledBinPath = Join-Path $startStatePath "start2.bin"
$elapsed = 0
while ($elapsed -lt 4500) {
Start-Sleep -Milliseconds 250
$elapsed += 250
if (Test-Path -LiteralPath $compiledBinPath) {
$fileInfo = Get-Item -LiteralPath $compiledBinPath -Force -ErrorAction SilentlyContinue
if ($null -ne $fileInfo -and $fileInfo.Length -gt 1024) {
Start-Sleep -Milliseconds 600
break
}
}
}
$newBinSize = 0
if (Test-Path -LiteralPath $compiledBinPath) {
$finalBinInfo = Get-Item -LiteralPath $compiledBinPath -Force -ErrorAction SilentlyContinue
if ($null -ne $finalBinInfo) { $newBinSize = [int]$finalBinInfo.Length }
}
if ($newBinSize -gt 1024) {
Set-UltixRegValue -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -Value $newBinSize -Type DWord -Module "Z3_Registry"
& $logLine "    [OK] Native start2.bin compiled ($newBinSize B - 3-Icon + Classic Alphabetical List + No Recent Files)."
} else {
$errorCount++
$sizeDiag = if (Test-Path -LiteralPath $compiledBinPath) { "$newBinSize B (expected > 1024 B)" } else { "file not generated within 4500 ms" }
& $logLine "    [ERROR] Native start2.bin compilation validation failed: $sizeDiag."
}
} catch {
$errorCount++
& $logLine "    [ERROR] Start Menu native compilation failed: $($_.Exception.Message)"
} finally {
if ($null -ne $UltixSync) { $UltixSync.Progress = 90 }
& $logLine " -> [6/7] Stripping temporary MDM PolicyManager locks..."
foreach ($polPath in @($policyDevicePath, $policyLegacyPath, $policyUserPath, "HKCU:\Software\Microsoft\PolicyManager\current\user\Start")) {
if (Test-Path -LiteralPath $polPath) {
foreach ($polProp in @("ConfigureStartPins", "ConfigureStartPins_ProviderSet", "ConfigureStartPins_WinningProvider")) {
try {
Remove-UltixRegItem -Path $polPath -Name $polProp -IgnoreMissing -Module "Z3_Registry"
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to remove MDM lock ($polPath\$polProp): $($_.Exception.Message)"
}
}
}
}
$providerRootKey = "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid"
if (Test-Path -LiteralPath $providerRootKey) {
try {
Remove-UltixRegItem -Path $providerRootKey -IgnoreMissing -Module "Z3_Registry"
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to remove MDM provider key ($providerRootKey): $($_.Exception.Message)"
}
}
if (-not $hadEnrollmentBefore -and (Test-Path -LiteralPath $enrollmentPath)) {
try {
Remove-UltixRegItem -Path $enrollmentPath -IgnoreMissing -Module "Z3_Registry"
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to remove temporary MDM enrollment key ($enrollmentPath): $($_.Exception.Message)"
}
}
try {
[void](Stop-UltixProcess -Name @("StartMenuExperienceHost") -Module "Z3_Registry")
} catch {
& $logLine "    [!] Failed to recycle StartMenuExperienceHost: $($_.Exception.Message)"
}
try {
& $ensureExplorerRunning 0
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to restart explorer.exe: $($_.Exception.Message)"
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 95 }
& $logLine " -> [7/7] Provisioning Default User profile LayoutModification.json..."
$defaultShellPath = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell"
$defaultJsonPath  = Join-Path -Path $defaultShellPath -ChildPath "LayoutModification.json"
try {
[void](Invoke-UltixStep -Command "Set-Content -LiteralPath '$defaultJsonPath' -Encoding UTF8 -Force" -Action {
if (-not (Test-Path -LiteralPath $defaultShellPath)) {
New-Item -Path $defaultShellPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
}
Set-Content -LiteralPath $defaultJsonPath -Value $cleanPinsJson -Encoding UTF8 -Force -ErrorAction Stop
$defaultPkgPath = "$env:SystemDrive\Users\Default\AppData\Local\Packages"
if (Test-Path -LiteralPath $defaultPkgPath) {
foreach ($defPkg in @(Get-ChildItem -LiteralPath $defaultPkgPath -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue)) {
$defState = Join-Path -Path $defPkg.FullName -ChildPath "LocalState"
if (Test-Path -LiteralPath $defState) {
foreach ($defBin in @(Get-ChildItem -LiteralPath $defState -Filter "start*.bin*" -File -Force -ErrorAction SilentlyContinue)) {
Remove-Item -LiteralPath $defBin.FullName -Force -ErrorAction Stop
}
}
}
}
"Provisioned Default User LayoutModification.json"
} -Module "Z3_Registry")
& $logLine "    [OK] Default User LayoutModification.json provisioned."
} catch {
$errorCount++
& $logLine "    [ERROR] Default User LayoutModification.json provisioning failed: $($_.Exception.Message)"
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixStartMenuResult = $true
ErrorCount           = $errorCount
Operation            = "Apply"
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$res      = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixStartMenuResult").Count -gt 0 }) | Select-Object -Last 1
$errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }
if ($errCount -gt 0) {
Write-GUI " -> [!] Start Menu reset finished with $errCount error(s)."
}
if ($null -eq $UltixSync) {
Write-GUI ""
}
}.GetNewClosure())
}
function Get-PowerDisplayState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$hiberVal = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Power" -Name "HibernateEnabled" -ErrorAction SilentlyContinue).HibernateEnabled
$results.Add([PSCustomObject]@{
UIDisplayName = "Power: Disable Hibernation & Purge hiberfil.sys"
IsDetected    = ($null -eq $hiberVal -or $hiberVal -ne 0)
ActionData    = @{ Type = "Hiber" }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
$standbySec = Get-UltixPowerAcIndex -SubGroupGuid "238c9fa8-0aad-41ed-83f4-97be242c8f20" -SettingGuid "29f6c1db-86da-48c5-9fdb-f2b67b1f44da" -IncludeHidden
$results.Add([PSCustomObject]@{
UIDisplayName = "Power: Disable System Sleep / Standby Timeout (Current AC: $(if ($null -ne $standbySec) { "$standbySec s" } else { 'N/A' }))"
IsDetected    = ($null -eq $standbySec -or $standbySec -ne 0)
ActionData    = @{ Type = "PowerCfg"; Sub = "238c9fa8-0aad-41ed-83f4-97be242c8f20"; Guid = "29f6c1db-86da-48c5-9fdb-f2b67b1f44da"; OptAC = 0; OptDC = 0; DefAC = 1800; DefDC = 900 }
})
$videoSec = Get-UltixPowerAcIndex -SubGroupGuid "7516b95f-f776-4464-8c53-06167f40cc99" -SettingGuid "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e" -IncludeHidden
$results.Add([PSCustomObject]@{
UIDisplayName = "Display: Set Monitor Turn-Off Timeout to 60 Min (Current AC: $(if ($null -ne $videoSec) { "$([math]::Round($videoSec / 60)) min" } else { 'N/A' }))"
IsDetected    = ($null -eq $videoSec -or ($videoSec -ne 0 -and $videoSec -lt 3600))
ActionData    = @{ Type = "PowerCfg"; Sub = "7516b95f-f776-4464-8c53-06167f40cc99"; Guid = "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e"; OptAC = 3600; OptDC = 3600; DefAC = 900; DefDC = 300 }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 50 }
$diskSec = Get-UltixPowerAcIndex -SubGroupGuid "0012ee47-9041-4b5d-9b77-535fba8b1442" -SettingGuid "6738e2c4-e8a5-4a42-b16a-e040e769756e" -IncludeHidden
$results.Add([PSCustomObject]@{
UIDisplayName = "Storage: Disable HDD / SATA Controller Spin-Down (Current AC: $(if ($null -ne $diskSec) { "$diskSec s" } else { 'N/A' }))"
IsDetected    = ($null -eq $diskSec -or $diskSec -ne 0)
ActionData    = @{ Type = "PowerCfg"; Sub = "0012ee47-9041-4b5d-9b77-535fba8b1442"; Guid = "6738e2c4-e8a5-4a42-b16a-e040e769756e"; OptAC = 0; OptDC = 0; DefAC = 1200; DefDC = 600 }
})
$usbVal = Get-UltixPowerAcIndex -SubGroupGuid "2a737441-1930-4402-8d77-b2bebba308a3" -SettingGuid "48e6b7a6-50f5-4782-a5d4-53bb8f07e226" -IncludeHidden
$usbLabel = if ($usbVal -eq 0) { "Disabled" } elseif ($usbVal -eq 1) { "Enabled" } else { "N/A" }
$results.Add([PSCustomObject]@{
UIDisplayName = "USB: Disable USB Selective Suspend - Protects DACs/VR/Dongles (Current: $usbLabel)"
IsDetected    = ($null -eq $usbVal -or $usbVal -ne 0)
ActionData    = @{ Type = "PowerCfg"; Sub = "2a737441-1930-4402-8d77-b2bebba308a3"; Guid = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 1 }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }
$pcieVal = Get-UltixPowerAcIndex -SubGroupGuid "501a4d13-42af-4429-9fd1-a8218c268e20" -SettingGuid "ee12f906-d277-404b-b6da-e5fa1a576df5" -IncludeHidden
$pcieLabel = switch ($pcieVal) { 0 { "Off" } 1 { "Moderate" } 2 { "Max Saving" } default { "N/A" } }
$results.Add([PSCustomObject]@{
UIDisplayName = "PCIe: Disable Plan Link State Power Management (Current AC: $pcieLabel)"
IsDetected    = ($null -eq $pcieVal -or $pcieVal -ne 0)
ActionData    = @{ Type = "PowerCfg"; Sub = "501a4d13-42af-4429-9fd1-a8218c268e20"; Guid = "ee12f906-d277-404b-b6da-e5fa1a576df5"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 2 }
})
$cabcVal = Get-UltixPowerAcIndex -SubGroupGuid "7516b95f-f776-4464-8c53-06167f40cc99" -SettingGuid "aded5e82-b909-4619-9949-f5d71dac0bcb" -IncludeHidden
$cabcReg = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "DisableCABC" -ErrorAction SilentlyContinue).DisableCABC
$isCabcOpt = (($null -eq $cabcVal -or $cabcVal -eq 0) -and $cabcReg -eq 1)
$cabcStatus = "Current AC: $(if($null -ne $cabcVal){$cabcVal}else{'N/A'}), Reg: $(if($cabcReg -eq 1){'Disabled'}else{'Default'})"
$results.Add([PSCustomObject]@{
UIDisplayName = "Display: Disable Content Adaptive Brightness (CABC / OLED Auto-Dimming) ($cabcStatus)"
IsDetected    = (-not $isCabcOpt)
ActionData    = @{ Type = "CABC"; Sub = "7516b95f-f776-4464-8c53-06167f40cc99"; Guid = "aded5e82-b909-4619-9949-f5d71dac0bcb"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 1 }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($results)
}
function Invoke-ApplyPowerDisplay {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No power/display items selected."; return }
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
param([array]$Items, [string]$Op)
$total      = $Items.Count
$current    = 0
$errorCount = 0
$verb       = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 90)
$UltixSync.Logs.Enqueue(" -> $($verb): $($item.UIDisplayName)")
} else {
Update-Progress ([int](($current / $total) * 90))
Write-GUI " -> $($verb): $($item.UIDisplayName)"
}
$d = $item.ActionData
try {
if ($d.Type -eq "Hiber") {
$hiberArg = if ($Op -eq 'Apply') { "off" } else { "on" }
$ecHiber  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/hibernate", $hiberArg) -Module "Z3_Registry"
if ($ecHiber -ne 0) {
$errorCount++
& $logLine "    [ERROR] powercfg /hibernate $hiberArg failed (ExitCode: $ecHiber)."
}
} elseif ($d.Type -eq "PowerCfg") {
$acVal = if ($Op -eq 'Apply') { $d.OptAC } else { $d.DefAC }
$dcVal = if ($Op -eq 'Apply') { $d.OptDC } else { $d.DefDC }
$ecAc  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$acVal") -Module "Z3_Registry"
$ecDc  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$dcVal") -Module "Z3_Registry"
if ($ecAc -ne 0 -or $ecDc -ne 0) {
$errorCount++
& $logLine "    [ERROR] powercfg update failed for $($item.UIDisplayName) (AC ExitCode: $ecAc, DC ExitCode: $ecDc; GUID may be unsupported on S0/firmware)."
}
} elseif ($d.Type -eq "CABC") {
$gfxKey      = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
$hasCabcGuid = ($null -ne (Get-UltixPowerAcIndex -SubGroupGuid $d.Sub -SettingGuid $d.Guid -IncludeHidden))
if ($Op -eq 'Apply') {
if ($hasCabcGuid) {
$ecAc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.OptAC)") -Module "Z3_Registry"
$ecDc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.OptDC)") -Module "Z3_Registry"
if ($ecAc -ne 0 -or $ecDc -ne 0) {
$errorCount++
& $logLine "    [ERROR] powercfg CABC update failed (AC ExitCode: $ecAc, DC ExitCode: $ecDc)."
}
}
Set-UltixRegValue -Path $gfxKey -Name "DisableCABC" -Value 1 -Type DWord -Module "Z3_Registry"
} else {
if ($hasCabcGuid) {
$ecAc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.DefAC)") -Module "Z3_Registry"
$ecDc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.DefDC)") -Module "Z3_Registry"
if ($ecAc -ne 0 -or $ecDc -ne 0) {
$errorCount++
& $logLine "    [ERROR] powercfg CABC revert failed (AC ExitCode: $ecAc, DC ExitCode: $ecDc)."
}
}
Remove-UltixRegItem -Path $gfxKey -Name "DisableCABC" -IgnoreMissing -Module "Z3_Registry"
}
}
} catch {
$errorCount++
& $logLine "    [ERROR] Failed on $($item.UIDisplayName): $($_.Exception.Message)"
}
}
try {
$ecActive = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setactive", "SCHEME_CURRENT") -Module "Z3_Registry"
if ($ecActive -ne 0) {
$errorCount++
& $logLine "    [ERROR] powercfg /setactive SCHEME_CURRENT failed (ExitCode: $ecActive)."
}
} catch {
$errorCount++
& $logLine "    [ERROR] Failed to activate power scheme (SCHEME_CURRENT): $($_.Exception.Message)"
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixPowerResult = $true
ErrorCount       = $errorCount
Operation        = $Op
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$resObj   = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixPowerResult").Count -gt 0 }) | Select-Object -Last 1
$errCount = if ($null -ne $resObj) { [int]$resObj.ErrorCount } else { 0 }
if ($errCount -gt 0) {
Write-GUI " -> [!] Power & Display subsystem configuration finished with $errCount error(s) ($Operation).`n"
} else {
Write-GUI " -> Power & Display subsystem configuration completed ($Operation).`n"
}
}.GetNewClosure())
}
function Initialize-Z3UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabReg = New-Object System.Windows.Forms.TabPage
$tabReg.Text = "Tweaks"
$tabReg.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$invokeRegCategory = ({
param(
[string]$ScannerFn,
[string]$CategoryName,
[string]$ModalTitle,
[string]$AuditHeader,
[switch]$RefreshShell,
[switch]$AuditOnly
)
Invoke-UltixAuditFlow `
-ScannerFunction $ScannerFn `
-AuditLabel $AuditHeader `
-ModalTitle $ModalTitle `
-ModalDescription "Select tweaks to apply or revert." `
-ExecutorFunction "Invoke-ApplyRegistry" `
-ExecutorExtraParams @{
CategoryName = $CategoryName
RefreshShell = $RefreshShell.IsPresent
} `
-ControlsToDisable $allTabButtons.ToArray() `
-AuditOnly:$AuditOnly.IsPresent `
-AuditPrefix "To Optimize" `
-EnableRevert
}.GetNewClosure())
$rowTaskbar = New-UltixActionRow -Parent $tabReg -Y 20 -MainRGB @(55, 58, 64) `
-Text "Taskbar & Start Menu Tweaks" `
-Description "Aligns the taskbar to the left, kills Bing search assistants, disables notifications bloat, and hides Widgets (with UCPD.sys bypass)." `
-AuditDescription "AUDIT: Verifies taskbar alignment policy, Start Menu layouts, Widgets state, and Bing locks." `
-OnClick ({ & $invokeRegCategory "Get-RegState_Taskbar" "Taskbar" "WinUltix - Taskbar Tweaks" "Taskbar & Start Menu" -RefreshShell }.GetNewClosure()) `
-OnAudit ({ & $invokeRegCategory "Get-RegState_Taskbar" "Taskbar" "WinUltix - Taskbar Tweaks" "Taskbar & Start Menu" -AuditOnly }.GetNewClosure())
$rowStartMenu = New-UltixActionRow -Parent $tabReg -Y 70 -MainRGB @(55, 58, 64) `
-Text "Reset Start Menu Layout (Clean 3-Icon)" `
-Description "Backs up your current start2.bin database, wipes promotional tiles, and compiles a clean 3-icon layout (Edge, Settings, Explorer) with full Revert support." `
-AuditDescription "AUDIT: Scans the size of the current Start Menu layout database (start2.bin), backup state, and checks for residual MDM locks." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-StartMenuState" -AuditLabel "Start Menu Layout" -ModalTitle "WinUltix - Clean Start Menu Compiler" -ModalDescription "Click 'Execute Selected' to compile a clean 3-icon Start Menu (backs up start2.bin), or 'Revert Selected' to restore your original start2_backup.bin." -ExecutorFunction "Clear-StartMenu" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({ Invoke-StartMenuAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$rowExplorer = New-UltixActionRow -Parent $tabReg -Y 120 -MainRGB @(55, 58, 64) `
-Text "File Explorer & Context Menu" `
-Description "Restores the classic Windows 10 right-click context menu, shows file extensions, unpins OneDrive, and runs folder windows in a separate process." `
-AuditDescription "AUDIT: Verifies classic context menu CLSID registration and File Explorer performance flags." `
-OnClick ({ & $invokeRegCategory "Get-RegState_Explorer" "Explorer" "WinUltix - Explorer Tweaks" "File Explorer" -RefreshShell }.GetNewClosure()) `
-OnAudit ({ & $invokeRegCategory "Get-RegState_Explorer" "Explorer" "WinUltix - Explorer Tweaks" "File Explorer" -AuditOnly }.GetNewClosure())
$rowAnnoy = New-UltixActionRow -Parent $tabReg -Y 170 -MainRGB @(55, 58, 64) `
-Text "OS Annoyances (Modern Standby / Keys)" `
-Description "Disables Modern Standby S0 (forces hardware S3 sleep), blocks AutoPlay across all drives, and disables Sticky/Filter/Toggle Keys popups." `
-AuditDescription "AUDIT: Verifies Modern Standby S0 override, AutoPlay policy, and Sticky Keys blockade." `
-OnClick ({ & $invokeRegCategory "Get-RegState_Annoyances" "Annoyances" "WinUltix - OS Annoyances" "OS Annoyances" }.GetNewClosure()) `
-OnAudit ({ & $invokeRegCategory "Get-RegState_Annoyances" "Annoyances" "WinUltix - OS Annoyances" "OS Annoyances" -AuditOnly }.GetNewClosure())
$rowPower = New-UltixActionRow -Parent $tabReg -Y 220 -MainRGB @(55, 58, 64) `
-Text "Optimize Power & Display (7-Point)" `
-Description "7-Point Power & Display tuner: Disables Hibernation (hiberfil.sys), Sleep/SATA spin-down, USB Selective Suspend (protects DACs/8K mice), PCIe ASPM, and OLED CABC dimming." `
-AuditDescription "AUDIT: Verifies active Power Plan timeouts, USB Selective Suspend, PCIe ASPM, CABC, and Hibernation state." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-PowerDisplayState" -AuditLabel "Power & Display Subsystem" -ModalTitle "WinUltix - Power & Display Optimizer" -ModalDescription "Select power and display parameters to enforce or revert to Windows defaults." -ExecutorFunction "Invoke-ApplyPowerDisplay" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-PowerDisplayState" -AuditLabel "Power & Display Subsystem" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Unoptimized"
}.GetNewClosure())
$rowMouse = New-UltixActionRow -Parent $tabReg -Y 270 -MainRGB @(45, 85, 125) `
-Text "Hard Mouse Acceleration Disable (1:1)" `
-Description "Enforces pure 1:1 raw pointer input by disabling 'Enhance pointer precision' and zeroing acceleration thresholds." `
-AuditDescription "AUDIT: Scans HKCU\Control Panel\Mouse for pointer acceleration thresholds." `
-OnClick ({ & $invokeRegCategory "Get-RegState_Mouse" "Mouse" "WinUltix - Raw Input Enforcer" "Mouse Acceleration" }.GetNewClosure()) `
-OnAudit ({ & $invokeRegCategory "Get-RegState_Mouse" "Mouse" "WinUltix - Raw Input Enforcer" "Mouse Acceleration" -AuditOnly }.GetNewClosure())
$rowGaming = New-UltixActionRow -Parent $tabReg -Y 320 -MainRGB @(135, 50, 50) `
-Text "Hardware & Gaming Registry (Extreme)" `
-Description "Enforces MMCSS gaming thread priorities, disables GameDVR, disables Multiplane Overlay (MPO - fixes VRR/OLED flicker), enables Flip Model, and tunes VBS/HVCI." `
-AuditDescription "AUDIT: Verifies MMCSS limits, MPO state, GameDVR, HAGS, and VBS/HVCI flags." `
-OnClick ({ & $invokeRegCategory "Get-RegState_Gaming" "Gaming" "WinUltix - Extreme Gaming Profile" "Hardware & Gaming" }.GetNewClosure()) `
-OnAudit ({ & $invokeRegCategory "Get-RegState_Gaming" "Gaming" "WinUltix - Extreme Gaming Profile" "Hardware & Gaming" -AuditOnly }.GetNewClosure())
foreach ($row in @($rowTaskbar, $rowStartMenu, $rowExplorer, $rowAnnoy, $rowPower, $rowMouse, $rowGaming)) {
$allTabButtons.AddRange($row.Controls)
}
$TabControl.Controls.Add($tabReg)
}
function Invoke-ServicesAudit {
param([Parameter(Mandatory=$true)][array]$Rules)
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$total   = $Rules.Count
$current = 0
$svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
try {
foreach ($rule in $Rules) {
$current++
if ($null -ne $UltixSync -and $total -gt 0) {
$UltixSync.Progress = [int](($current / $total) * 100)
}
$currentStart = $null
$svcType      = $null
$userFlags    = $null
if ($null -ne $svcRoot) {
$svcKey = $svcRoot.OpenSubKey($rule.Name, $false)
if ($null -ne $svcKey) {
try {
$currentStart = $svcKey.GetValue("Start", $null)
$svcType      = $svcKey.GetValue("Type", $null)
$userFlags    = $svcKey.GetValue("UserServiceFlags", $null)
} finally {
$svcKey.Dispose()
}
}
}
$isDetected = ($null -ne $currentStart -and [int]$currentStart -ne [int]$rule.ExpectedStart)
if (-not $isDetected -and [int]$rule.ExpectedStart -eq 4 -and $null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0)) {
if ($null -ne $userFlags -and [int]$userFlags -ne 0) {
$isDetected = $true
}
}
$results.Add([PSCustomObject]@{
UIDisplayName = $rule.UIDisplayName
IsDetected    = $isDetected
OptIn         = [bool]$rule.OptIn
ActionData    = $rule
})
}
} finally {
if ($null -ne $svcRoot) { $svcRoot.Dispose() }
}
return @($results)
}
function Test-UltixTaskAdminWritable {
param(
[Parameter(Mandatory=$true)][string]$TaskPath,
[Parameter(Mandatory=$true)][string]$TaskName
)
$relPath = ($TaskPath.Trim('\') + "\" + $TaskName).TrimStart('\')
$subPath = "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\$relPath"
try {
$treeKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($subPath, $false)
if ($null -ne $treeKey) {
try {
[byte[]]$sdBytes = $treeKey.GetValue("SD", $null)
if ($null -ne $sdBytes -and $sdBytes.Length -ge 20) {
$rawSd = New-Object System.Security.AccessControl.RawSecurityDescriptor($sdBytes, 0)
if ($null -ne $rawSd.DiscretionaryAcl) {
$targetSids    = @("S-1-5-32-544", "S-1-5-32-545", "S-1-5-11", "S-1-1-0")
$writeDelMask  = 0x500D0006
$adminWritable = $false
foreach ($ace in $rawSd.DiscretionaryAcl) {
if ([int]$ace.AceQualifier -eq 1 -and $ace.SecurityIdentifier.Value -in $targetSids) {
if (($ace.AccessMask -band $writeDelMask) -ne 0) {
return $false
}
}
}
foreach ($ace in $rawSd.DiscretionaryAcl) {
if ([int]$ace.AceQualifier -eq 0 -and $ace.SecurityIdentifier.Value -in $targetSids) {
if (($ace.AccessMask -band $writeDelMask) -ne 0) {
$adminWritable = $true
break
}
}
}
if (-not $adminWritable) { return $false }
}
}
} finally {
$treeKey.Dispose()
}
}
} catch { }
return $true
}
function Get-TelemetryTasksState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }
$rules = @(
@{ UIDisplayName = "Task: CEIP (Customer Experience Improvement Program)"; TaskPath = "\Microsoft\Windows\Customer Experience Improvement Program\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Application Experience (CompatTelRunner / Appraiser)"; TaskPath = "\Microsoft\Windows\Application Experience\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Autochk Proxy & Disk Diagnostic Telemetry"; TaskPath = "\Microsoft\Windows\Autochk\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Disk Diagnostic Data Collector"; TaskPath = "\Microsoft\Windows\DiskDiagnostic\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Windows Feedback & Diagnostics (Siuf)"; TaskPath = "\Microsoft\Windows\Feedback\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Windows Performance Trace & WDI Resolution"; TaskPath = "\Microsoft\Windows\PerformanceTrace\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Windows Error Reporting (QueueReporting)"; TaskPath = "\Microsoft\Windows\Windows Error Reporting\*"; ExpectedState = "Disabled" }
@{ UIDisplayName = "Task: Xbox Live Game Save Background Sync"; TaskPath = "\Microsoft\XblGameSave\*"; ExpectedState = "Disabled"; OptIn = $true }
)
$protectedSdbTasks = '^(?i)(PcaPatchDbTask|SdbinstMergeDbTask)$'
$allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
if ($null -ne $UltixSync) { $UltixSync.Progress = 70 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($rule in $rules) {
$activeTasks = @($allTasks | Where-Object {
$_.TaskPath -like $rule.TaskPath -and
$_.TaskName -notmatch $protectedSdbTasks -and
($_.State -eq 'Ready' -or $_.State -eq 'Running') -and
(Test-UltixTaskAdminWritable -TaskPath $_.TaskPath -TaskName $_.TaskName)
})
$isDetected = ($activeTasks.Count -gt 0)
$results.Add([PSCustomObject]@{
UIDisplayName = $rule.UIDisplayName
IsDetected    = $isDetected
OptIn         = [bool]$rule.OptIn
ActionData    = $rule
})
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($results)
}
function Get-ServicesState_Light {
$rules = @(
@{ UIDisplayName = "Telemetry: Connected User Experiences (DiagTrack)"; Name = "DiagTrack"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Telemetry: WAP Push Message Routing (dmwappushservice)"; Name = "dmwappushservice"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Device Inventory Service (InventorySvc)"; Name = "InventorySvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Windows Error Reporting Service (WerSvc)"; Name = "WerSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Problem Reports Control Panel Support (wercplsupport)"; Name = "wercplsupport"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Program Compatibility Assistant (PcaSvc)"; Name = "PcaSvc"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Telemetry: Windows Insider Service (wisvc)"; Name = "wisvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Updates: Windows Update Medic Service - Re-enabling requires reboot (WaaSMedicSvc)"; Name = "WaaSMedicSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Maps: Downloaded Maps Manager (MapsBroker)"; Name = "MapsBroker"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Retail: Retail Demo Service (RetailDemo)"; Name = "RetailDemo"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Bloat: Microsoft Wallet Service (WalletService)"; Name = "WalletService"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Mobile: Payments and NFC/SE Manager (SEMgrSvc)"; Name = "SEMgrSvc"; ExpectedStart = 4; DefaultStart = 3 }
)
return Invoke-ServicesAudit -Rules $rules
}
function Get-ServicesState_Heavy {
$rules = @(
@{ UIDisplayName = "Telemetry: Connected User Experiences (DiagTrack)"; Name = "DiagTrack"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Telemetry: WAP Push Message Routing (dmwappushservice)"; Name = "dmwappushservice"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Device Inventory Service (InventorySvc)"; Name = "InventorySvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Program Compatibility Assistant (PcaSvc)"; Name = "PcaSvc"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Telemetry: Windows Error Reporting Service (WerSvc)"; Name = "WerSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Problem Reports Control Panel Support (wercplsupport)"; Name = "wercplsupport"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Telemetry: Windows Insider Service (wisvc)"; Name = "wisvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Diagnostics: Diagnostic Policy Service - Stops SRUM disk logging (DPS)"; Name = "DPS"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Diagnostics: Diagnostic Service Host (WdiServiceHost)"; Name = "WdiServiceHost"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Diagnostics: Diagnostic System Host (WdiSystemHost)"; Name = "WdiSystemHost"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Diagnostics: Performance Logs & Alerts (pla)"; Name = "pla"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Updates: Windows Update Medic Service - Re-enabling requires reboot (WaaSMedicSvc)"; Name = "WaaSMedicSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Updates: Delivery Optimization P2P - Used by WinGet/Store; re-enabling requires reboot (DoSvc)"; Name = "DoSvc"; ExpectedStart = 3; DefaultStart = 2; OptIn = $true }
@{ UIDisplayName = "Edge: Edge Update Service - Required by WinGet for Edge/WebView2 updates (edgeupdate)"; Name = "edgeupdate"; ExpectedStart = 4; DefaultStart = 2; OptIn = $true }
@{ UIDisplayName = "Edge: Edge Update Service M - Required by WinGet for Edge/WebView2 updates (edgeupdatem)"; Name = "edgeupdatem"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Performance: SysMain / Superfetch - Disables RAM caching (SysMain)"; Name = "SysMain"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Search: Windows Search - Disables file indexing (WSearch)"; Name = "WSearch"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "FileSystem: Distributed Link Tracking Client (TrkWks)"; Name = "TrkWks"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Backup: Windows File History Service (fhsvc)"; Name = "fhsvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Networking: Offline Files (CscService)"; Name = "CscService"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Networking: Connected Devices Platform (CDPSvc)"; Name = "CDPSvc"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Per-User: Connected Devices User Service Template (CDPUserSvc)"; Name = "CDPUserSvc"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Per-User: Sync Host Background Mail/Calendar Template (OneSyncSvc)"; Name = "OneSyncSvc"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Per-User: Contact Data Indexer Template (PimIndexMaintenanceSvc)"; Name = "PimIndexMaintenanceSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Per-User: User Data Storage Template (UnistoreSvc)"; Name = "UnistoreSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Per-User: User Data Access Template (UserDataSvc)"; Name = "UserDataSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "AI: Windows AI Fabric Service (WSAIFabricSvc)"; Name = "WSAIFabricSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Virtualization: Windows Subsystem for Linux (WSLService)"; Name = "WSLService"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Input: Microsoft GameInput Service - Disables Game Pass/Xbox controller input (GameInputSvc)"; Name = "GameInputSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Logitech: Lamp Array Service RGB (logi_lamparray_service)"; Name = "logi_lamparray_service"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Printers: Print Spooler - Disables all printing (Spooler)"; Name = "Spooler"; ExpectedStart = 4; DefaultStart = 2; OptIn = $true }
@{ UIDisplayName = "Printers: Print Notify Service (PrintNotify)"; Name = "PrintNotify"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Printers: Fax Service (Fax)"; Name = "Fax"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Remote: Remote Desktop Services (TermService)"; Name = "TermService"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Remote: Remote Registry (RemoteRegistry)"; Name = "RemoteRegistry"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Security: Smart Card Reader Service (SCardSvr)"; Name = "SCardSvr"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Location: Geolocation Service (lfsvc)"; Name = "lfsvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Location: Auto Time Zone Updater (tzautoupdate)"; Name = "tzautoupdate"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Maps: Downloaded Maps Manager (MapsBroker)"; Name = "MapsBroker"; ExpectedStart = 4; DefaultStart = 2 }
@{ UIDisplayName = "Biometrics: Windows Biometric Service - Fingerprint/Hello (WbioSrvc)"; Name = "WbioSrvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Camera: Windows Camera Frame Server - Webcams (FrameServer)"; Name = "FrameServer"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Camera: Windows Camera Frame Server Monitor (FrameServerMonitor)"; Name = "FrameServerMonitor"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Sensors: Sensor Data Service (SensorDataService)"; Name = "SensorDataService"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Sensors: Sensor Service (SensorService)"; Name = "SensorService"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Sensors: Sensor Monitoring Service (SensrSvc)"; Name = "SensrSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Retail: Retail Demo Service (RetailDemo)"; Name = "RetailDemo"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Bloat: Microsoft Wallet Service (WalletService)"; Name = "WalletService"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Mobile: Payments and NFC/SE Manager (SEMgrSvc)"; Name = "SEMgrSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Mobile: Phone Service (PhoneSvc)"; Name = "PhoneSvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Mobile: Cellular Time Synchronization (autotimesvc)"; Name = "autotimesvc"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Network: Windows Mobile Hotspot Service (icssvc)"; Name = "icssvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Network: WWAN Cellular AutoConfig (WwanSvc)"; Name = "WwanSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Network: Internet Connection Sharing (SharedAccess)"; Name = "SharedAccess"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Network: SSDP Multicast Discovery (SSDPSRV)"; Name = "SSDPSRV"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Network: UPnP Device Host (upnphost)"; Name = "upnphost"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Network: TCP/IP NetBIOS Helper (lmhosts)"; Name = "lmhosts"; ExpectedStart = 4; DefaultStart = 3 }
@{ UIDisplayName = "Xbox: Xbox Live Auth Manager (XblAuthManager)"; Name = "XblAuthManager"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Xbox: Xbox Live Game Save (XblGameSave)"; Name = "XblGameSave"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Xbox: Xbox Live Networking Service (XboxNetApiSvc)"; Name = "XboxNetApiSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
@{ UIDisplayName = "Xbox: Xbox Accessory Management (XboxGipSvc)"; Name = "XboxGipSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
)
return Invoke-ServicesAudit -Rules $rules
}
function Invoke-ApplyTasks {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No tasks selected."; return }
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
param([array]$Items, [string]$Op)
$total = $Items.Count
$current = 0
$actionVerb = if ($Op -eq 'Apply') { "Disabling" } else { "Enabling" }
$protectedSdbTasks = '^(?i)(PcaPatchDbTask|SdbinstMergeDbTask)$'
$allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
$totalOk     = 0
$totalFail   = 0
$totalTiSkip = 0
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
}
$taskRule = $item.ActionData
$branchTasks = @($allTasks | Where-Object {
$_.TaskPath -like $taskRule.TaskPath -and
$_.TaskName -notmatch $protectedSdbTasks
})
if ($branchTasks.Count -eq 0) { continue }
$tiSkippedCount = 0
$tasks = [System.Collections.Generic.List[object]]::new()
foreach ($bt in $branchTasks) {
if (Test-UltixTaskAdminWritable -TaskPath $bt.TaskPath -TaskName $bt.TaskName) {
$tasks.Add($bt)
} else {
$tiSkippedCount++
}
}
$okCount   = 0
$failCount = 0
foreach ($task in $tasks) {
$fullTaskId = "$($task.TaskPath)$($task.TaskName)"
try {
if ($Op -eq 'Apply') {
[void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'; Disable-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'" -Action {
Stop-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction SilentlyContinue | Out-Null
Disable-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction Stop | Out-Null
} -SuccessOutput "Disabled task: $fullTaskId" -Module "Z4_Services")
} else {
[void](Invoke-UltixStep -Command "Enable-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'" -Action {
Enable-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction Stop | Out-Null
} -SuccessOutput "Enabled task: $fullTaskId" -Module "Z4_Services")
}
$okCount++
} catch {
$failCount++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed on ${fullTaskId}: $($_.Exception.Message)")
}
}
}
$totalOk     += $okCount
$totalFail   += $failCount
$totalTiSkip += $tiSkippedCount
if ($null -ne $UltixSync) {
$tiNote = if ($tiSkippedCount -gt 0) { " ($tiSkippedCount TI-protected skipped)" } else { "" }
if ($okCount -gt 0 -and $failCount -eq 0) {
$UltixSync.Logs.Enqueue("    [OK] Updated $okCount task(s) in $($taskRule.TaskPath)$tiNote")
} elseif ($okCount -gt 0 -and $failCount -gt 0) {
$UltixSync.Logs.Enqueue("    [!] Updated $okCount task(s), failed $failCount task(s) in $($taskRule.TaskPath)$tiNote")
} elseif ($failCount -gt 0) {
$UltixSync.Logs.Enqueue("    [!] Failed $failCount task(s) in $($taskRule.TaskPath)$tiNote")
} elseif ($tiSkippedCount -gt 0) {
$UltixSync.Logs.Enqueue("    [*] Skipped $tiSkippedCount OS-protected task(s) in $($taskRule.TaskPath)")
}
}
}
return [PSCustomObject]@{
UltixApplyTasksSummary = $true
Ok      = $totalOk
Failed  = $totalFail
TiSkip  = $totalTiSkip
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixApplyTasksSummary").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $sum) {
$skipPart = if ($sum.TiSkip -gt 0) { ", $($sum.TiSkip) TI-skipped" } else { "" }
if ($sum.Failed -gt 0) {
Write-GUI " -> [!] Telemetry tasks lockdown finished with errors ($Operation): $($sum.Ok) updated, $($sum.Failed) failed$skipPart.`n"
} else {
Write-GUI " -> [OK] Telemetry tasks lockdown completed ($Operation): $($sum.Ok) updated$skipPart.`n"
}
} else {
Write-GUI " -> Telemetry tasks lockdown completed ($Operation).`n"
}
}.GetNewClosure())
}
function Invoke-ApplyServices {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[Parameter(Mandatory=$true)][string]$ProfileName,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> No services selected."; return }
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $ProfileName, $Operation) -ScriptBlock {
param([array]$Items, [string]$ProfName, [string]$Op)
$total       = $Items.Count
$current     = 0
$okCount     = 0
$skipCount   = 0
$failCount   = 0
$livePending = 0
$actionVerb  = if ($Op -eq 'Apply') { "Configuring" } else { "Reverting" }
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
}
$svc = $item.ActionData
$svcRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$($svc.Name)"
if (-not (Test-Path -LiteralPath $svcRegPath)) {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> Skipping absent service: $($svc.Name)") }
$skipCount++
continue
}
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)") }
$targetValue = if ($Op -eq 'Apply') { $svc.ExpectedStart } else { $svc.DefaultStart }
if ($null -eq $targetValue -and $Op -eq 'Revert') {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Missing 'DefaultStart' property. Skipping.") }
$skipCount++
continue
}
try {
$svcType = (Get-ItemProperty -LiteralPath $svcRegPath -Name "Type" -ErrorAction SilentlyContinue).Type
$isPerUserTemplate = ($null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0))
$isPplService      = ($svc.Name -match '^(?i)(WaaSMedicSvc|DoSvc)$')
if ($isPerUserTemplate -and $Op -eq 'Revert') {
try {
Set-UltixRegValue -Path $svcRegPath -Name "UserServiceFlags" -Value 3 -Type DWord -Module "Z4_Services"
} catch {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on $($svc.Name): $($_.Exception.Message)")
}
}
}
$shouldAutoStart = ($Op -eq 'Revert' -and $targetValue -eq 2 -and -not $isPerUserTemplate)
Set-ProtectedServiceStart -ServiceName $svc.Name -StartValue $targetValue -StartService:$shouldAutoStart -Module "Z4_Services"
if ($Op -eq 'Revert' -and $isPplService) {
Set-UltixRebootRequired -Reason "Services (TI)"
}
if ($isPerUserTemplate -and $Op -eq 'Apply') {
try {
Set-UltixRegValue -Path $svcRegPath -Name "UserServiceFlags" -Value 0 -Type DWord -Module "Z4_Services"
} catch {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to clear UserServiceFlags on $($svc.Name): $($_.Exception.Message)")
}
}
}
if ($isPerUserTemplate) {
$subSvcs = @(Get-Service -Name "$($svc.Name)_*" -ErrorAction SilentlyContinue)
try {
foreach ($sub in $subSvcs) {
Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue $targetValue -Module "Z4_Services"
}
} finally {
foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
}
}
if ($Op -eq 'Apply') {
$stopped = Stop-UltixService -ServiceName $svc.Name -IncludePerUserInstances:$isPerUserTemplate -Module "Z4_Services" -PassThru
if (-not $stopped) {
$livePending++
if ($isPplService) {
Set-UltixRebootRequired -Reason "Services (TI)"
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] $($svc.Name) is PPL-protected and could not be stopped live; registry Start=$targetValue saved (reboot required).")
}
} else {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] $($svc.Name) could not be stopped live; registry Start=$targetValue saved.")
}
}
}
}
$okCount++
} catch {
$failCount++
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue("    [!] Failed to modify service $($svc.Name): $($_.Exception.Message)")
}
}
}
return [PSCustomObject]@{
UltixApplyServicesSummary = $true
Ok          = $okCount
Skipped     = $skipCount
Failed      = $failCount
LivePending = $livePending
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixApplyServicesSummary").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $sum) {
$skipPart = if ($sum.Skipped -gt 0) { ", $($sum.Skipped) skipped" } else { "" }
$pendPart = if ($sum.LivePending -gt 0) { ", $($sum.LivePending) active until reboot" } else { "" }
if ($sum.Failed -gt 0) {
Write-GUI " -> [!] $ProfileName services enforcement finished with errors ($Operation): $($sum.Ok) updated, $($sum.Failed) failed$skipPart$pendPart.`n"
} else {
Write-GUI " -> [OK] $ProfileName services enforcement completed ($Operation): $($sum.Ok) updated$skipPart$pendPart.`n"
}
} else {
Write-GUI " -> $ProfileName services enforcement completed ($Operation).`n"
}
}.GetNewClosure())
}
function Get-SystemServicesTable_Worker {
$criticalServices = "^(?i)(RpcSs|DcomLaunch|RpcEptMapper|LSM|SamSs|PlugPlay|EventLog|BFE|mpssvc|nsi|ProfSvc|gpsvc|CryptSvc|TrustedInstaller|WinDefend|WdNisSvc|MpDefenderCoreService|SecurityHealthService|wscsvc|Dhcp|Dnscache|Winmgmt|Schedule|UserManager|CoreMessagingRegistrar|SystemEventsBroker|Power|BrokerInfrastructure|Appinfo|AppXSvc|StateRepository|TextInputManagementService|TimeBrokerSvc|ClipSVC|AppIDSvc|KeyIso|VaultSvc|Netlogon|LanmanWorkstation|LanmanServer|Wcmsvc|NlaSvc|AudioSrv|AudioEndpointBuilder|MMCSS|FontCache|StorSvc|vds|volmgr|partmgr|mountmgr|stornvme|storahci|Ntfs|FltMgr|Tcpip|AFD)$"
$tiScmProtected   = "^(?i)(WaaSMedicSvc|DoSvc|UsoSvc|wuauserv|BITS|uhssvc)$"
$svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
$rawServices = @(Get-Service -ErrorAction SilentlyContinue)
$total = [math]::Max(1, $rawServices.Count)
$idx = 0
$svcs = [System.Collections.Generic.List[PSCustomObject]]::new($total)
try {
foreach ($s in $rawServices) {
$idx++
if ($null -ne $UltixSync -and ($idx % 40 -eq 0 -or $idx -eq $total)) {
$UltixSync.Progress = [int](($idx / $total) * 100)
}
$sName  = $s.Name
$isCrit = ($sName -match $criticalServices)
$startCode = $null
$delayed   = 0
if ($null -ne $svcRoot) {
$sKey = $svcRoot.OpenSubKey($sName, $false)
if ($null -eq $sKey -and $sName -match '^(.+)_[0-9a-fA-F]{2,}$') {
$sKey = $svcRoot.OpenSubKey($matches[1], $false)
}
if ($null -ne $sKey) {
try {
$startCode = $sKey.GetValue("Start", $null)
$delayed   = $sKey.GetValue("DelayedAutostart", 0)
} finally {
$sKey.Dispose()
}
}
}
$startLabel = switch ($startCode) {
0 { "Boot" }
1 { "System" }
2 { if ($delayed -eq 1) { "Automatic (Delayed)" } else { "Automatic" } }
3 { "Manual" }
4 { "Disabled" }
default { [string]$s.StartType }
}
if ($startCode -in @(0, 1)) { $isCrit = $true }
$isTiProtected = (-not $isCrit) -and ($sName -match $tiScmProtected)
$startDisp = if ($isCrit) {
"$startLabel [CRITICAL - LOCKED]"
} elseif ($isTiProtected) {
"$startLabel [TI-Protected / Reboot to re-enable]"
} else {
$startLabel
}
$svcs.Add([PSCustomObject]@{
Name        = $sName
DisplayName = $s.DisplayName
Status      = [string]$s.Status
StartType   = $startDisp
RawStart    = if ($null -ne $startCode) { [int]$startCode } else { 3 }
IsLocked    = $isCrit
})
}
} finally {
foreach ($s in $rawServices) { if ($null -ne $s) { $s.Dispose() } }
if ($null -ne $svcRoot) { $svcRoot.Dispose() }
}
return @($svcs | Sort-Object Status, Name)
}
function Show-ServicesGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Generating complete system services table (Background Thread)..."
Update-Progress 20
$sb = (Get-Command -Name Get-SystemServicesTable_Worker).ScriptBlock
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$initialSvcs = @($output | Where-Object { $null -ne $_ })
$modal = New-Object System.Windows.Forms.Form
$modal.Text = "WinUltix - System Services Manager"
$modal.Size = New-Object System.Drawing.Size(980, 700)
$modal.MinimumSize = New-Object System.Drawing.Size(980, 580)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "Sizable"
$modal.KeyPreview = $true
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = "Full live control over Windows Services. 'Start' unlocks Disabled services (TI-Protected services like WaaSMedicSvc/DoSvc require a reboot after re-enabling). Critical OS services (Red) are locked."
$lblDesc.UseMnemonic = $false
$lblDesc.Location = New-Object System.Drawing.Point(15, 10)
$lblDesc.Size = New-Object System.Drawing.Size(935, 38)
$lblDesc.Font = Get-UltixFont -Role "ModalDesc"
$lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
$lblDesc.Anchor = 'Top, Left, Right'
$localFonts   = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntSearchLbl = New-Object System.Drawing.Font("Segoe UI", 10.0, [System.Drawing.FontStyle]::Bold)
$fntSearchTxt = New-Object System.Drawing.Font("Segoe UI", 10.5)
$fntCountLbl  = New-Object System.Drawing.Font("Consolas", 10.0, [System.Drawing.FontStyle]::Bold)
$localFonts.AddRange([System.Drawing.Font[]]@($fntSearchLbl, $fntSearchTxt, $fntCountLbl))
$lblSearch = New-Object System.Windows.Forms.Label
$lblSearch.Text = "Filter:"
$lblSearch.Location = New-Object System.Drawing.Point(15, 55)
$lblSearch.Size = New-Object System.Drawing.Size(52, 22)
$lblSearch.Font = $fntSearchLbl
$lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue
$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Location = New-Object System.Drawing.Point(68, 52)
$txtSearch.Size = New-Object System.Drawing.Size(255, 26)
$txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
$txtSearch.ForeColor = [System.Drawing.Color]::White
$txtSearch.BorderStyle = "FixedSingle"
$txtSearch.Font = $fntSearchTxt
$btnSelVis = New-Object System.Windows.Forms.Button
$btnSelVis.Text = "Select Visible"
$btnSelVis.UseMnemonic = $false
$btnSelVis.Location = New-Object System.Drawing.Point(332, 50)
$btnSelVis.Size = New-Object System.Drawing.Size(120, 30)
$btnSelVis.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelVis.ForeColor = [System.Drawing.Color]::White
$btnSelVis.FlatStyle = "Flat"
$btnSelVis.Font = Get-UltixFittedFont -Control $btnSelVis -Role "ToolbarButton"
$btnSelNone = New-Object System.Windows.Forms.Button
$btnSelNone.Text = "Deselect All"
$btnSelNone.UseMnemonic = $false
$btnSelNone.Location = New-Object System.Drawing.Point(459, 50)
$btnSelNone.Size = New-Object System.Drawing.Size(120, 30)
$btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
$btnSelNone.ForeColor = [System.Drawing.Color]::White
$btnSelNone.FlatStyle = "Flat"
$btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
$btnRefresh = New-Object System.Windows.Forms.Button
$btnRefresh.Text = "Refresh Table"
$btnRefresh.UseMnemonic = $false
$btnRefresh.Location = New-Object System.Drawing.Point(586, 50)
$btnRefresh.Size = New-Object System.Drawing.Size(120, 30)
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnRefresh.ForeColor = [System.Drawing.Color]::White
$btnRefresh.FlatStyle = "Flat"
$btnRefresh.Font = Get-UltixFittedFont -Control $btnRefresh -Role "ToolbarButton"
$lblCount = New-Object System.Windows.Forms.Label
$lblCount.Location = New-Object System.Drawing.Point(710, 55)
$lblCount.Size = New-Object System.Drawing.Size(240, 22)
$lblCount.Font = $fntCountLbl
$lblCount.ForeColor = [System.Drawing.Color]::LightGray
$lblCount.TextAlign = "MiddleRight"
$lblCount.Anchor = 'Top, Right'
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 88)
$listView.Size = New-Object System.Drawing.Point(935, 500)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listView.BorderStyle = "FixedSingle"
$listView.Font = Get-UltixFont -Role "GridText"
$listView.View = [System.Windows.Forms.View]::Details
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $false
$listView.Anchor = 'Top, Bottom, Left, Right'
Enable-UltixDoubleBuffer -Control $listView
$sorter = New-Object WinUltix.ListViewColumnSorter
$listView.ListViewItemSorter = $sorter
[void]$listView.Columns.Add("Service Name", 200)
[void]$listView.Columns.Add("Status", 95)
[void]$listView.Columns.Add("Start Type", 185)
[void]$listView.Columns.Add("Display Name", 425)
$bgEven    = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd     = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$bgLocked  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)
$fgRunning = [System.Drawing.Color]::FromArgb(255, 155, 235, 175)
$fgLocked  = [System.Drawing.Color]::FromArgb(255, 255, 155, 155)
$fgStopped = [System.Drawing.Color]::FromArgb(255, 170, 188, 208)
$fgMuted   = [System.Drawing.Color]::FromArgb(255, 125, 134, 145)
$btnStart = New-Object System.Windows.Forms.Button
$btnStart.Text = "Start"
$btnStart.UseMnemonic = $false
$btnStart.Location = New-Object System.Drawing.Point(15, 602)
$btnStart.Size = New-Object System.Drawing.Size(140, 38)
$btnStart.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
$btnStart.ForeColor = [System.Drawing.Color]::White
$btnStart.FlatStyle = "Flat"
$btnStart.Font = Get-UltixFittedFont -Control $btnStart -Role "ModalAction"
$btnStart.Anchor = 'Bottom, Left'
$btnStop = New-Object System.Windows.Forms.Button
$btnStop.Text = "Stop"
$btnStop.UseMnemonic = $false
$btnStop.Location = New-Object System.Drawing.Point(163, 602)
$btnStop.Size = New-Object System.Drawing.Size(140, 38)
$btnStop.BackColor = [System.Drawing.Color]::FromArgb(255, 140, 85, 40)
$btnStop.ForeColor = [System.Drawing.Color]::White
$btnStop.FlatStyle = "Flat"
$btnStop.Font = Get-UltixFittedFont -Control $btnStop -Role "ModalAction"
$btnStop.Anchor = 'Bottom, Left'
$btnSetAuto = New-Object System.Windows.Forms.Button
$btnSetAuto.Text = "Set Automatic"
$btnSetAuto.UseMnemonic = $false
$btnSetAuto.Location = New-Object System.Drawing.Point(311, 602)
$btnSetAuto.Size = New-Object System.Drawing.Size(155, 38)
$btnSetAuto.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnSetAuto.ForeColor = [System.Drawing.Color]::White
$btnSetAuto.FlatStyle = "Flat"
$btnSetAuto.Font = Get-UltixFittedFont -Control $btnSetAuto -Role "ModalAction"
$btnSetAuto.Anchor = 'Bottom, Left'
$btnSetManual = New-Object System.Windows.Forms.Button
$btnSetManual.Text = "Set Manual"
$btnSetManual.UseMnemonic = $false
$btnSetManual.Location = New-Object System.Drawing.Point(474, 602)
$btnSetManual.Size = New-Object System.Drawing.Size(155, 38)
$btnSetManual.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnSetManual.ForeColor = [System.Drawing.Color]::White
$btnSetManual.FlatStyle = "Flat"
$btnSetManual.Font = Get-UltixFittedFont -Control $btnSetManual -Role "ModalAction"
$btnSetManual.Anchor = 'Bottom, Left'
$btnSetDisabled = New-Object System.Windows.Forms.Button
$btnSetDisabled.Text = "Set Disabled"
$btnSetDisabled.UseMnemonic = $false
$btnSetDisabled.Location = New-Object System.Drawing.Point(637, 602)
$btnSetDisabled.Size = New-Object System.Drawing.Size(155, 38)
$btnSetDisabled.BackColor = [System.Drawing.Color]::FromArgb(255, 135, 50, 50)
$btnSetDisabled.ForeColor = [System.Drawing.Color]::White
$btnSetDisabled.FlatStyle = "Flat"
$btnSetDisabled.Font = Get-UltixFittedFont -Control $btnSetDisabled -Role "ModalAction"
$btnSetDisabled.Anchor = 'Bottom, Left'
$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = "Close"
$btnClose.UseMnemonic = $false
$btnClose.Location = New-Object System.Drawing.Point(800, 602)
$btnClose.Size = New-Object System.Drawing.Size(150, 38)
$btnClose.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
$btnClose.ForeColor = [System.Drawing.Color]::White
$btnClose.FlatStyle = "Flat"
$btnClose.Font = Get-UltixFittedFont -Control $btnClose -Role "ModalAction"
$btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$btnClose.Anchor = 'Bottom, Right'
$modalButtons = [System.Windows.Forms.Control[]]@($btnStart, $btnStop, $btnSetAuto, $btnSetManual, $btnSetDisabled, $btnSelVis, $btnSelNone, $btnRefresh)
$state = @{
Modal          = $modal
ListView       = $listView
TxtSearch      = $txtSearch
LblCount       = $lblCount
Sorter         = $sorter
ModalButtons   = $modalButtons
BgEven         = $bgEven
BgOdd          = $bgOdd
BgLocked       = $bgLocked
FgRunning      = $fgRunning
FgLocked       = $fgLocked
FgStopped      = $fgStopped
FgMuted        = $fgMuted
AllServices    = $initialSvcs
ServiceMap     = @{}
CheckedNames   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
SuppressEvents = $false
}
$state.RebuildMap = ({
$state.ServiceMap.Clear()
foreach ($s in $state.AllServices) {
$state.ServiceMap[$s.Name] = $s
}
}.GetNewClosure())
$state.UpdateCounter = ({
$state.LblCount.Text = "Selected: $($state.CheckedNames.Count) / $($state.AllServices.Count) (Shown: $($state.ListView.Items.Count))"
}.GetNewClosure())
$state.StyleRow = ({
param([System.Windows.Forms.ListViewItem]$It, [int]$RowIdx)
$obj = $state.ServiceMap[[string]$It.Tag]
if ($null -eq $obj) { return }
if ($obj.IsLocked) {
$It.BackColor = $state.BgLocked
$It.ForeColor = $state.FgLocked
} else {
$It.BackColor = if (($RowIdx % 2) -eq 0) { $state.BgEven } else { $state.BgOdd }
if ($obj.StartType -match "^Disabled") {
$It.ForeColor = $state.FgMuted
} elseif ($obj.Status -eq "Running") {
$It.ForeColor = $state.FgRunning
} else {
$It.ForeColor = $state.FgStopped
}
}
}.GetNewClosure())
$state.ApplyRowShading = ({
for ($r = 0; $r -lt $state.ListView.Items.Count; $r++) {
& $state.StyleRow $state.ListView.Items[$r] $r
}
}.GetNewClosure())
$state.PopulateList = ({
param([string]$FilterText = "")
$state.SuppressEvents = $true
$lv = $state.ListView
$lv.BeginUpdate()
$lv.ListViewItemSorter = $null
$lv.Items.Clear()
$cleanFilter = $FilterText.Trim()
$visIdx = 0
foreach ($obj in $state.AllServices) {
if ($cleanFilter.Length -gt 0) {
$matched = (
$obj.Name.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
$obj.DisplayName.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
$obj.Status.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
$obj.StartType.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0
)
if (-not $matched) { continue }
}
$lvItem = New-Object System.Windows.Forms.ListViewItem([string]$obj.Name)
[void]$lvItem.SubItems.Add([string]$obj.Status)
[void]$lvItem.SubItems.Add([string]$obj.StartType)
[void]$lvItem.SubItems.Add([string]$obj.DisplayName)
$lvItem.Tag = $obj.Name
$lvItem.Checked = (-not $obj.IsLocked) -and $state.CheckedNames.Contains($obj.Name)
& $state.StyleRow $lvItem $visIdx
[void]$lv.Items.Add($lvItem)
$visIdx++
}
$lv.ListViewItemSorter = $state.Sorter
if ($state.Sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
$lv.Sort()
& $state.ApplyRowShading
}
$lv.EndUpdate()
$state.SuppressEvents = $false
& $state.UpdateCounter
}.GetNewClosure())
$state.RefreshLiveTable = ({
$st = $state
$workerSb = (Get-Command -Name Get-SystemServicesTable_Worker).ScriptBlock
Invoke-AsyncTask -ControlsToDisable $st.ModalButtons -ScriptBlock $workerSb -OnComplete ({
param($freshOut)
Update-Progress 0
if ($st.Modal.IsDisposed -or $st.ListView.IsDisposed) { return }
$st.AllServices = @($freshOut | Where-Object { $null -ne $_ })
& $st.RebuildMap
& $st.PopulateList $st.TxtSearch.Text
}.GetNewClosure())
}.GetNewClosure())
$state.InvokeServiceAction = ({
param([ValidateSet("Start", "Stop", "Auto", "Manual", "Disabled")][string]$Mode)
$st = $state
if ($st.CheckedNames.Count -eq 0) {
[System.Windows.Forms.MessageBox]::Show("Check at least one service in the table first.", "WinUltix - System Services Manager") | Out-Null
return
}
$selectedItems = [System.Collections.Generic.List[object]]::new()
foreach ($sName in $st.CheckedNames) {
if ($st.ServiceMap.ContainsKey($sName)) {
$obj = $st.ServiceMap[$sName]
if (-not $obj.IsLocked) { $selectedItems.Add($obj) }
}
}
if ($selectedItems.Count -eq 0) { return }
Invoke-AsyncTask -ControlsToDisable $st.ModalButtons -Arguments @(@($selectedItems), $Mode) -ScriptBlock {
param([array]$Selected, [string]$OpMode)
function Get-LocalServiceStatus {
param([Parameter(Mandatory=$true)][string]$Name)
$sc = Get-Service -Name $Name -ErrorAction SilentlyContinue
if ($null -eq $sc) { return "Unknown" }
try {
return [string]$sc.Status
} finally {
$sc.Dispose()
}
}
$total   = $Selected.Count
$current = 0
foreach ($svc in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
if ($svc.IsLocked) { continue }
$sName       = $svc.Name
$baseSvcName = if ($sName -match '^(.+)_[0-9a-fA-F]{2,}$') { $matches[1] } else { $sName }
$svcRegPath  = "HKLM:\SYSTEM\CurrentControlSet\Services\$sName"
$baseRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$baseSvcName"
$isPplSvc    = ($baseSvcName -match '^(?i)(WaaSMedicSvc|DoSvc)$')
$svcType = if (Test-Path -LiteralPath $baseRegPath) {
(Get-ItemProperty -LiteralPath $baseRegPath -Name "Type" -ErrorAction SilentlyContinue).Type
} else {
$null
}
$isPerUserTemplate = ($null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0))
try {
switch ($OpMode) {
"Start" {
$curStart  = (Get-ItemProperty -LiteralPath $svcRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
$baseStart = (Get-ItemProperty -LiteralPath $baseRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
if ($curStart -eq 4 -or $baseStart -eq 4) {
$UltixSync.Logs.Enqueue(" -> Auto-unlocking Disabled service '$sName' to Manual (Start=3) & Starting...")
if ($isPplSvc) {
Set-UltixRebootRequired -Reason "Services (TI)"
}
if ($isPerUserTemplate) {
try {
Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value 3 -Type DWord -Module "Z4_Services"
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
}
}
if ($baseSvcName -ne $sName -and (Test-Path -LiteralPath $baseRegPath)) {
Set-ProtectedServiceStart -ServiceName $baseSvcName -StartValue 3 -Module "Z4_Services"
}
Set-ProtectedServiceStart -ServiceName $sName -StartValue 3 -StartService:(-not ($isPerUserTemplate -and $baseSvcName -eq $sName)) -Module "Z4_Services"
if ($isPerUserTemplate -and $baseSvcName -eq $sName) {
$subSvcs = @(Get-Service -Name "${baseSvcName}_*" -ErrorAction SilentlyContinue)
try {
foreach ($sub in $subSvcs) {
Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue 3 -Module "Z4_Services"
}
} finally {
foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
}
}
} elseif ($isPerUserTemplate -and $baseSvcName -eq $sName) {
$UltixSync.Logs.Enqueue("    [!] ${sName} is a Per-User template (0x40) and cannot be started directly; start its per-session instance instead.")
continue
} else {
$syncStart = if ($curStart -in @(2, 3)) { [int]$curStart } else { -1 }
$UltixSync.Logs.Enqueue(" -> Starting service: $sName ($($svc.DisplayName))")
[void](Invoke-UltixStep -Command "[WinUltix.PrivilegeEnabler]::SetServiceConfigLive('$sName', $syncStart, `$true); Start-Service -Name '$sName'" -Action {
if ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("SetServiceConfigLive"))) {
[void][WinUltix.PrivilegeEnabler]::SetServiceConfigLive($sName, $syncStart, $true)
}
Start-Service -Name $sName -WarningAction SilentlyContinue -ErrorAction Stop
$liveSt = Get-LocalServiceStatus -Name $sName
"$sName -> Status: $liveSt"
} -Module "Z4_Services")
}
$curStatus = Get-LocalServiceStatus -Name $sName
if ($isPerUserTemplate -and $baseSvcName -eq $sName) {
$UltixSync.Logs.Enqueue("    [OK] ${sName} (Per-User template) unlocked (Status: $curStatus; session instances spawn on demand).")
} elseif ($curStatus -in @("Running", "StartPending")) {
$UltixSync.Logs.Enqueue("    [OK] ${sName} -> Status: $curStatus.")
} else {
$UltixSync.Logs.Enqueue("    [!] ${sName} did not reach Running state (Status: $curStatus).")
}
}
"Stop" {
$UltixSync.Logs.Enqueue(" -> Stopping service: $sName ($($svc.DisplayName))")
$stopped = Stop-UltixService -ServiceName $sName -IncludePerUserInstances:($isPerUserTemplate -and $baseSvcName -eq $sName) -Module "Z4_Services" -PassThru
$afterStop = Get-LocalServiceStatus -Name $sName
if ($stopped -and $afterStop -eq "Stopped") {
$UltixSync.Logs.Enqueue("    [OK] ${sName} -> Status: $afterStop.")
} elseif ($isPplSvc) {
$UltixSync.Logs.Enqueue("    [!] ${sName} is PPL-protected and cannot be stopped live (Status: $afterStop). Use 'Set Disabled' and reboot to stop it.")
} else {
$UltixSync.Logs.Enqueue("    [!] ${sName} could not be stopped live (Status: $afterStop).")
}
}
default {
$targetStart = switch ($OpMode) {
"Auto"     { 2 }
"Manual"   { 3 }
"Disabled" { 4 }
}
$flagVal   = if ($targetStart -eq 4) { 0 } else { 3 }
$modeLabel = if ($targetStart -eq 2) { "Automatic (2)" } elseif ($targetStart -eq 3) { "Manual (3)" } else { "Disabled (4)" }
$UltixSync.Logs.Enqueue(" -> Setting StartType [$modeLabel]: $sName ($($svc.DisplayName))")
if ($isPerUserTemplate -and $targetStart -ne 4 -and (Test-Path -LiteralPath $baseRegPath)) {
try {
Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value $flagVal -Type DWord -Module "Z4_Services"
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
}
}
Set-ProtectedServiceStart -ServiceName $sName -StartValue $targetStart -Module "Z4_Services"
if (Test-Path -LiteralPath $baseRegPath) {
if ($baseSvcName -ne $sName) {
Set-ProtectedServiceStart -ServiceName $baseSvcName -StartValue $targetStart -Module "Z4_Services"
}
if ($isPerUserTemplate -and $targetStart -eq 4) {
try {
Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value $flagVal -Type DWord -Module "Z4_Services"
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to clear UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
}
}
if ($targetStart -in @(3, 4)) {
try {
Remove-UltixRegItem -Path $baseRegPath -Name "DelayedAutostart" -IgnoreMissing -Module "Z4_Services"
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to remove DelayedAutostart on ${baseSvcName}: $($_.Exception.Message)")
}
}
}
if ($isPerUserTemplate) {
$subSvcs = @(Get-Service -Name "${baseSvcName}_*" -ErrorAction SilentlyContinue)
try {
foreach ($sub in $subSvcs) {
if ($sub.Name -ne $sName) {
Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue $targetStart -Module "Z4_Services"
}
}
} finally {
foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
}
}
if ($targetStart -eq 4) {
$stopped = Stop-UltixService -ServiceName $baseSvcName -IncludePerUserInstances:($isPerUserTemplate -or $baseSvcName -ne $sName) -Module "Z4_Services" -PassThru
$afterDis = Get-LocalServiceStatus -Name $sName
if ($stopped -and ($afterDis -eq "Stopped" -or $afterDis -eq "Unknown")) {
$UltixSync.Logs.Enqueue("    [OK] $sName locked to Disabled (Start=4) and stopped.")
} elseif ($isPplSvc) {
Set-UltixRebootRequired -Reason "Services (TI)"
$UltixSync.Logs.Enqueue("    [!] $sName locked to Disabled (Start=4), but PPL service is still active (Status: $afterDis; reboot required).")
} else {
$UltixSync.Logs.Enqueue("    [!] $sName locked to Disabled (Start=4), but could not be stopped live (Status: $afterDis).")
}
} else {
if ($isPplSvc) {
Set-UltixRebootRequired -Reason "Services (TI)"
}
$UltixSync.Logs.Enqueue("    [OK] $sName StartType updated to $modeLabel in Registry & live SCM.")
}
}
}
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed on ${sName}: $($_.Exception.Message)")
}
}
} -OnComplete ({
param($nullOut)
if ($st.Modal.IsDisposed -or $st.ListView.IsDisposed) {
Update-Progress 0
return
}
& $st.RefreshLiveTable
}.GetNewClosure())
}.GetNewClosure())
& $state.RebuildMap
$listView.Add_ItemCheck({
param($src, $e)
if ($state.SuppressEvents) { return }
$lvItem = $src.Items[$e.Index]
if ($null -ne $lvItem -and $null -ne $lvItem.Tag) {
$obj = $state.ServiceMap[[string]$lvItem.Tag]
if ($null -ne $obj -and $obj.IsLocked) {
$e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
}
}
}.GetNewClosure())
$listView.Add_ItemChecked({
param($src, $e)
if ($state.SuppressEvents) { return }
$sName = [string]$e.Item.Tag
$obj   = $state.ServiceMap[$sName]
if ($null -ne $obj -and $obj.IsLocked) {
if ($e.Item.Checked) {
$state.SuppressEvents = $true
$e.Item.Checked = $false
$state.SuppressEvents = $false
}
[void]$state.CheckedNames.Remove($sName)
return
}
if ($e.Item.Checked) {
[void]$state.CheckedNames.Add($sName)
} else {
[void]$state.CheckedNames.Remove($sName)
}
& $state.UpdateCounter
}.GetNewClosure())
$listView.Add_ColumnClick({
param($src, $e)
$state.ListView.BeginUpdate()
if ($e.Column -eq $state.Sorter.ColumnToSort) {
if ($state.Sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending) {
$state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending
} else {
$state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
}
} else {
$state.Sorter.ColumnToSort = $e.Column
$state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
}
$state.ListView.Sort()
& $state.ApplyRowShading
$state.ListView.EndUpdate()
}.GetNewClosure())
$txtSearch.Add_TextChanged({ & $state.PopulateList $state.TxtSearch.Text }.GetNewClosure())
$txtSearch.Add_KeyDown({
param($src, $e)
if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
$e.SuppressKeyPress = $true
[void]$state.ListView.Focus()
}
}.GetNewClosure())
$copySelectedServices = ({
if ($state.ListView.SelectedItems.Count -eq 0) { return }
$buf = [System.Collections.Generic.List[string]]::new()
foreach ($sel in $state.ListView.SelectedItems) {
$buf.Add("$($sel.Text) | $($sel.SubItems[1].Text) | $($sel.SubItems[2].Text) | $($sel.SubItems[3].Text)")
}
if ($buf.Count -gt 0) {
try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
}
}.GetNewClosure())
$svcCtxMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miCopySvcRow = $svcCtxMenu.Items.Add("Copy Selected Row   [Ctrl+C]")
$miCopySvcRow.Add_Click({ & $copySelectedServices }.GetNewClosure())
$miCopySvcName = $svcCtxMenu.Items.Add("Copy Service Name")
$miCopySvcName.Add_Click({
if ($state.ListView.SelectedItems.Count -gt 0) {
try { [System.Windows.Forms.Clipboard]::SetText([string]$state.ListView.SelectedItems[0].Text) } catch { }
}
}.GetNewClosure())
$svcCtxMenu.Add_Opening({
param($src, $e)
$hasSel = ($state.ListView.SelectedItems.Count -gt 0)
$miCopySvcRow.Enabled  = $hasSel
$miCopySvcName.Enabled = $hasSel
}.GetNewClosure())
$listView.ContextMenuStrip = $svcCtxMenu
$modal.Add_KeyDown({
param($src, $e)
if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
[void]$state.TxtSearch.Focus()
$state.TxtSearch.SelectAll()
$e.SuppressKeyPress = $true
} elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
if ($state.ListView.Focused -and $state.ListView.SelectedItems.Count -gt 0) {
& $copySelectedServices
$e.SuppressKeyPress = $true
}
}
}.GetNewClosure())
$btnSelVis.Add_Click({
$state.SuppressEvents = $true
$state.ListView.BeginUpdate()
foreach ($lvItem in $state.ListView.Items) {
$sName = [string]$lvItem.Tag
$obj   = $state.ServiceMap[$sName]
if ($null -ne $obj -and $obj.IsLocked) {
$lvItem.Checked = $false
continue
}
$lvItem.Checked = $true
[void]$state.CheckedNames.Add($sName)
}
$state.ListView.EndUpdate()
$state.SuppressEvents = $false
& $state.UpdateCounter
}.GetNewClosure())
$btnSelNone.Add_Click({
$state.SuppressEvents = $true
$state.CheckedNames.Clear()
$state.ListView.BeginUpdate()
foreach ($lvItem in $state.ListView.Items) { $lvItem.Checked = $false }
$state.ListView.EndUpdate()
$state.SuppressEvents = $false
& $state.UpdateCounter
}.GetNewClosure())
$btnRefresh.Add_Click({ & $state.RefreshLiveTable }.GetNewClosure())
$btnStart.Add_Click({ & $state.InvokeServiceAction "Start" }.GetNewClosure())
$btnStop.Add_Click({ & $state.InvokeServiceAction "Stop" }.GetNewClosure())
$btnSetAuto.Add_Click({ & $state.InvokeServiceAction "Auto" }.GetNewClosure())
$btnSetManual.Add_Click({ & $state.InvokeServiceAction "Manual" }.GetNewClosure())
$btnSetDisabled.Add_Click({ & $state.InvokeServiceAction "Disabled" }.GetNewClosure())
& $state.PopulateList ""
$modal.Controls.AddRange(@(
$lblDesc, $lblSearch, $txtSearch, $btnSelVis, $btnSelNone, $btnRefresh, $lblCount,
$listView, $btnStart, $btnStop, $btnSetAuto, $btnSetManual, $btnSetDisabled, $btnClose
))
$modal.CancelButton = $btnClose
try {
[void]$modal.ShowDialog($global:form)
} finally {
$svcCtxMenu.Dispose()
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}.GetNewClosure())
}
function Get-StartupState_Worker {
$startupItems  = [System.Collections.Generic.List[PSCustomObject]]::new()
$approvedCache = @{}
function Resolve-StartupApprovedState {
param([string]$ApprovedRegPath, [string]$EntryName)
if ([string]::IsNullOrWhiteSpace($ApprovedRegPath)) { return "Enabled" }
if (-not $approvedCache.ContainsKey($ApprovedRegPath)) {
$valMap = @{}
if (Test-Path -LiteralPath $ApprovedRegPath) {
$key = Get-Item -LiteralPath $ApprovedRegPath -ErrorAction SilentlyContinue
if ($null -ne $key) {
try {
foreach ($vName in $key.Property) {
$valMap[$vName] = $key.GetValue($vName, $null)
}
} finally {
$key.Dispose()
}
}
}
$approvedCache[$ApprovedRegPath] = $valMap
}
$cachedMap = $approvedCache[$ApprovedRegPath]
if (-not $cachedMap.ContainsKey($EntryName)) { return "Enabled" }
[byte[]]$bin = $cachedMap[$EntryName]
if ($null -eq $bin -or $bin.Length -lt 1) { return "Enabled" }
$header = [int]$bin[0]
if ($header -eq 2 -or $header -eq 6) {
return "Enabled"
} else {
if ($bin.Length -ge 12) {
try {
$ft = [BitConverter]::ToInt64($bin, 4)
if ($ft -gt 0) {
$dt = [DateTime]::FromFileTimeUtc($ft).ToLocalTime().ToString("yyyy-MM-dd")
return "Disabled ($dt)"
}
} catch { }
}
return "Disabled (TaskMgr)"
}
}
$regTargets = [System.Collections.Generic.List[hashtable]]::new()
$regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";                   Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKLM Run (x64)" })
$regTargets.Add(@{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";       Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"; Label = "HKLM Run (x86)" })
$regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                               Label = "HKLM RunOnce (x64)" })
$regTargets.Add(@{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce";   Approved = "";                                                                               Label = "HKLM RunOnce (x86)" })
$regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                               Label = "GPO Run (HKLM)" })
$folderTargets = [System.Collections.Generic.List[hashtable]]::new()
$folderTargets.Add(@{ Path = "$env:ALLUSERSPROFILE\Microsoft\Windows\Start Menu\Programs\Startup"; Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder (All Users)" })
$userProfiles = @(Get-UltixUserProfiles)
$loadedHives  = @($userProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })
if ($loadedHives.Count -gt 0) {
foreach ($prof in $loadedHives) {
$uName = $prof.UserName
$hRoot = $prof.HiveRoot
$regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Run";                   Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKU Run ($uName)" })
$regTargets.Add(@{ Path = "$hRoot\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";       Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"; Label = "HKU Run x86 ($uName)" })
$regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                                Label = "HKU RunOnce ($uName)" })
$regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                                Label = "GPO Run ($uName)" })
if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
$uStartupDir = Join-Path -Path $prof.LocalPath -ChildPath "AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"
$folderTargets.Add(@{ Path = $uStartupDir; Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder ($uName)" })
}
}
} else {
$regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run";                   Approved = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKCU Run" })
$regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                               Label = "HKCU RunOnce" })
$regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                               Label = "GPO Run (HKCU)" })
$folderTargets.Add(@{ Path = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup";         Approved = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder (Current User)" })
}
foreach ($reg in $regTargets) {
if (Test-Path -LiteralPath $reg.Path) {
$keyObj = Get-Item -LiteralPath $reg.Path -ErrorAction SilentlyContinue
if ($null -ne $keyObj) {
try {
foreach ($valName in $keyObj.Property) {
$lookupName = if ($valName -eq "(Default)") { "" } else { $valName }
$valData    = [string]$keyObj.GetValue($lookupName, "")
$state = if ($reg.Approved -ne "") {
Resolve-StartupApprovedState -ApprovedRegPath $reg.Approved -EntryName $valName
} else {
"Enabled (Always)"
}
$startupItems.Add([PSCustomObject]@{
Name         = $valName
State        = $state
Location     = $reg.Label
Command      = $valData
RegPath      = $reg.Path
ApprovedPath = $reg.Approved
Type         = "Registry"
})
}
} finally {
$keyObj.Dispose()
}
}
}
}
foreach ($fld in $folderTargets) {
if (Test-Path -LiteralPath $fld.Path) {
Get-ChildItem -LiteralPath $fld.Path -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
if ($_.Name -ne "desktop.ini") {
$state = Resolve-StartupApprovedState -ApprovedRegPath $fld.Approved -EntryName $_.Name
$startupItems.Add([PSCustomObject]@{
Name         = $_.Name
State        = $state
Location     = $fld.Label
Command      = $_.FullName
RegPath      = $null
ApprovedPath = $fld.Approved
Type         = "File"
})
}
}
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($startupItems | Sort-Object Location, Name)
}
function Show-StartupGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Auditing Run, RunOnce, GPO Run, Startup Folders, and StartupApproved binary states..."
Update-Progress 20
$sb = (Get-Command -Name Get-StartupState_Worker).ScriptBlock
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$items = @($output | Where-Object { $null -ne $_ })
if ($items.Count -eq 0) {
Write-GUI " -> No startup items detected across registry or folders.`n"
return
}
$cols = @(
@{ Header = "Entry Name"; Property = "Name";     Width = 210 }
@{ Header = "State";      Property = "State";    Width = 145 }
@{ Header = "Location";   Property = "Location"; Width = 155 }
@{ Header = "Command";    Property = "Command";  Width = 340 }
)
$res = Show-UltixGridModal -Title "WinUltix - Deep Startup Inspector" `
-Description "Inspect Run, RunOnce, GPO, and StartupApproved states across all loaded profiles. Permanently delete entries or toggle their TaskMgr state." `
-Data $items -Columns $cols -PrimaryButtonText "Remove Selected (Permanent)" `
-SecondaryButtonText "Toggle State (Enable / Disable)"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Startup modification cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
param([array]$Selected, [string]$Action)
$total     = $Selected.Count
$current   = 0
$okCount   = 0
$skipCount = 0
$failCount = 0
foreach ($item in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
if ($Action -eq "Primary") {
$UltixSync.Logs.Enqueue(" -> Deleting startup entry: $($item.Name) [$($item.Location)]")
try {
if ($item.Type -eq "Registry") {
Remove-UltixRegItem -Path $item.RegPath -Name $item.Name -Module "Z4_Services"
} else {
[void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$($item.Command)' -Force" -Action {
Remove-Item -LiteralPath $item.Command -Force -ErrorAction Stop
} -SuccessOutput "Removed startup shortcut: $($item.Name)" -Module "Z4_Services")
}
if (-not [string]::IsNullOrWhiteSpace($item.ApprovedPath) -and (Test-Path -LiteralPath $item.ApprovedPath)) {
Remove-UltixRegItem -Path $item.ApprovedPath -Name $item.Name -IgnoreMissing -Module "Z4_Services"
}
$UltixSync.Logs.Enqueue("    [OK] Permanently removed $($item.Name).")
$okCount++
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to remove $($item.Name): $($_.Exception.Message)")
$failCount++
}
} else {
if ([string]::IsNullOrWhiteSpace($item.ApprovedPath)) {
$UltixSync.Logs.Enqueue("    [!] $($item.Name) [$($item.Location)] does not support TaskMgr StartupApproved toggling.")
$skipCount++
continue
}
try {
if ($item.State -match "^Disabled") {
[byte[]]$enableBytes = @(0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
Set-UltixRegValue -Path $item.ApprovedPath -Name $item.Name -Value $enableBytes -Type Binary -Module "Z4_Services"
$UltixSync.Logs.Enqueue(" -> [ENABLED]  $($item.Name) [$($item.Location)]")
} else {
[byte[]]$headerBytes  = @(0x03, 0x00, 0x00, 0x00)
[byte[]]$timeBytes    = [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc())
[byte[]]$disableBytes = $headerBytes + $timeBytes
Set-UltixRegValue -Path $item.ApprovedPath -Name $item.Name -Value $disableBytes -Type Binary -Module "Z4_Services"
$UltixSync.Logs.Enqueue(" -> [DISABLED] $($item.Name) [$($item.Location)]")
}
$okCount++
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to toggle $($item.Name): $($_.Exception.Message)")
$failCount++
}
}
}
return [PSCustomObject]@{
UltixStartupSummary = $true
Ok      = $okCount
Skipped = $skipCount
Failed  = $failCount
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixStartupSummary").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $sum) {
$skipNote = if ($sum.Skipped -gt 0) { ", $($sum.Skipped) unsupported/skipped" } else { "" }
if ($sum.Failed -gt 0) {
Write-GUI " -> [!] Startup configuration finished with errors ($($sum.Ok) succeeded, $($sum.Failed) failed$skipNote).`n"
} elseif ($sum.Ok -eq 0 -and $sum.Skipped -gt 0) {
Write-GUI " -> [*] Startup configuration completed with no changes ($($sum.Skipped) unsupported/skipped).`n"
} else {
Write-GUI " -> [OK] Startup configuration updated ($($sum.Ok) succeeded$skipNote).`n"
}
} else {
Write-GUI " -> Startup configuration updated.`n"
}
}.GetNewClosure())
}.GetNewClosure())
}
function Get-ScheduledTasks_Worker {
$taskItems = [System.Collections.Generic.List[PSCustomObject]]::new()
$readyDrives = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($drv in ([System.IO.DriveInfo]::GetDrives())) {
if ($drv.IsReady) { [void]$readyDrives.Add($drv.Name.Substring(0, 1)) }
}
$searchDirs = [System.Collections.Generic.List[string]]::new()
foreach ($baseDir in @(
"$env:windir\System32",
$env:windir,
"$env:windir\SysWOW64",
"$env:windir\System32\wbem",
"$env:windir\System32\WindowsPowerShell\v1.0",
"$env:windir\System32\OpenSSH"
)) {
if (-not [string]::IsNullOrWhiteSpace($baseDir) -and [System.IO.Directory]::Exists($baseDir)) {
$searchDirs.Add($baseDir)
}
}
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
foreach ($pDir in ($env:PATH -split ';')) {
$trimmed = $pDir.Trim().Trim('"')
if (-not [string]::IsNullOrWhiteSpace($trimmed) -and [System.IO.Directory]::Exists($trimmed) -and -not $searchDirs.Contains($trimmed)) {
$searchDirs.Add($trimmed)
}
}
}
function Test-TaskExecutableExists {
param(
[string]$RawExecute,
[string]$WorkingDirectory = ""
)
if ([string]::IsNullOrWhiteSpace($RawExecute)) { return $true }
$clean = [System.Environment]::ExpandEnvironmentVariables($RawExecute.Trim()).Trim()
if ($clean -match '^"([^"]+)"') {
$clean = $matches[1].Trim()
} elseif ($clean -match '(?i)^(.+?\.(?:exe|bat|cmd|vbs|ps1|msc|com|scr|hta|js|wsf))(?:$|\s)') {
$clean = $matches[1].Trim()
} elseif (-not [System.IO.File]::Exists($clean.Trim('"')) -and -not [System.IO.File]::Exists(($clean.Trim('"') + ".exe"))) {
$clean = ($clean.Trim('"') -split '\s+')[0]
} else {
$clean = $clean.Trim('"')
}
if ([string]::IsNullOrWhiteSpace($clean) -or $clean -match '^\$\(' -or $clean -match '^[a-zA-Z][a-zA-Z0-9+\-.]*://') {
return $true
}
$clean = $clean -replace '(?i)^\\?SystemRoot\\', "$env:windir\"
$clean = $clean -replace '(?i)^\\?System32\\', "$env:windir\System32\"
$clean = $clean -replace '(?i)^\\?SysWOW64\\', "$env:windir\SysWOW64\"
if ([System.IO.Path]::IsPathRooted($clean)) {
if ($clean -match '^([a-zA-Z]):\\' -and -not $readyDrives.Contains($matches[1])) {
return $true
}
if ([System.IO.File]::Exists($clean)) { return $true }
if ([string]::IsNullOrEmpty([System.IO.Path]::GetExtension($clean)) -and [System.IO.File]::Exists("$clean.exe")) {
return $true
}
return $false
} else {
if ($clean -match '^(?i)(cmd|powershell|pwsh|wscript|cscript|mshta|rundll32|regsvr32|conhost|explorer)$') {
return $true
}
$candidates = if ([string]::IsNullOrEmpty([System.IO.Path]::GetExtension($clean))) {
@("$clean.exe", "$clean.cmd", "$clean.bat", "$clean.com", $clean)
} else {
@($clean)
}
if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
$expWorkDir = [System.Environment]::ExpandEnvironmentVariables($WorkingDirectory.Trim().Trim('"')).Trim()
if ([System.IO.Directory]::Exists($expWorkDir)) {
foreach ($cand in $candidates) {
if ([System.IO.File]::Exists((Join-Path $expWorkDir $cand))) { return $true }
}
}
}
foreach ($dir in $searchDirs) {
foreach ($cand in $candidates) {
if ([System.IO.File]::Exists((Join-Path $dir $cand))) { return $true }
}
}
return $false
}
}
function ConvertTo-TriggerSummary {
param([array]$Triggers)
if ($null -eq $Triggers -or $Triggers.Count -eq 0) { return "OnDemand" }
$tags = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($t in $Triggers) {
$className = [string]$t.CimClass.CimClassName
switch -Wildcard ($className) {
"*LogonTrigger*"              { [void]$tags.Add("AtLogon") }
"*BootTrigger*"               { [void]$tags.Add("AtStartup") }
"*DailyTrigger*"              { [void]$tags.Add("Daily") }
"*WeeklyTrigger*"             { [void]$tags.Add("Weekly") }
"*TimeTrigger*"               { [void]$tags.Add("Time/Once") }
"*IdleTrigger*"               { [void]$tags.Add("OnIdle") }
"*EventTrigger*"              { [void]$tags.Add("OnEvent") }
"*SessionStateChangeTrigger*" { [void]$tags.Add("SessionChange") }
"*RegistrationTrigger*"       { [void]$tags.Add("OnRegister") }
default                       { [void]$tags.Add("Custom") }
}
if ($null -ne $t.Repetition -and -not [string]::IsNullOrWhiteSpace($t.Repetition.Interval)) {
[void]$tags.Add("Periodic")
}
}
return ($tags -join ", ")
}
$protectedTaskNames = "^(?i)(WinUltix_CPPC_Failsafe|MpIdleTask|Windows Defender.*|BitLocker.*|PcaPatchDbTask|SdbinstMergeDbTask)$"
$msTelemetryPaths   = "(?i)^\\Microsoft\\Windows\\(Application Experience|Autochk|Customer Experience Improvement Program|DiskDiagnostic|Feedback|Location|Maps|Mobile Broadband Accounts|NetTrace|PerformanceTrace|Power Efficiency Diagnostics|PushToInstall|RetailDemo|CloudExperienceHost|Windows Error Reporting|WaaSMedic)\\"
$allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
$total = [math]::Max(1, $allTasks.Count)
$idx = 0
foreach ($task in $allTasks) {
$idx++
if ($null -ne $UltixSync -and ($idx % 15 -eq 0 -or $idx -eq $total)) {
$UltixSync.Progress = [int](($idx / $total) * 100)
}
$tName  = [string]$task.TaskName
$tPath  = [string]$task.TaskPath
$tState = [string]$task.State
if ($tName -match $protectedTaskNames) { continue }
$isCoreWindowsFolder = ($tPath -like "\Microsoft\Windows\*")
$isTelemetryFolder   = ($tPath -match $msTelemetryPaths -or $tPath -like "\Microsoft\XblGameSave\*")
if ($isCoreWindowsFolder -and -not $isTelemetryFolder) { continue }
if (-not (Test-UltixTaskAdminWritable -TaskPath $tPath -TaskName $tName)) { continue }
$execAction = $task.Actions | Where-Object { $null -ne $_.Execute -and $_.Execute -ne "" } | Select-Object -First 1
$cmdLine = ""
$isGhost = $false
if ($null -ne $execAction) {
$rawExe  = [string]$execAction.Execute
$rawArgs = [string]$execAction.Arguments
$workDir = [string]$execAction.WorkingDirectory
$cmdLine = "$rawExe $rawArgs".Trim()
if (-not (Test-TaskExecutableExists -RawExecute $rawExe -WorkingDirectory $workDir)) {
$isGhost = $true
}
} else {
$comAction = $task.Actions | Where-Object { $null -ne $_.ClassId } | Select-Object -First 1
if ($null -ne $comAction) {
$cmdLine = "[COM Handler] $($comAction.ClassId)"
} else {
$cmdLine = "[Internal Handler]"
}
}
$category = ""
if ($isGhost) {
$category = "[GHOST / Missing Exe]"
} elseif (-not $isCoreWindowsFolder) {
if ($tPath -like "\Microsoft\*") {
$category = "[MS App / Updater]"
} else {
$category = "[3rd-Party / Root]"
}
} elseif ($isTelemetryFolder) {
$category = "[MS Telemetry / Bloat]"
} else {
continue
}
$trigSummary = ConvertTo-TriggerSummary -Triggers @($task.Triggers)
$taskItems.Add([PSCustomObject]@{
Name     = $tName
Category = $category
State    = $tState
Triggers = $trigSummary
TaskPath = $tPath
Command  = $cmdLine
})
}
return @($taskItems | Sort-Object Category, TaskPath, Name)
}
function Show-TasksGrid {
param([System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI " -> Auditing Task Scheduler for 3rd-party updaters, telemetry, and orphaned ghost tasks..."
Update-Progress 10
$sb = (Get-Command -Name Get-ScheduledTasks_Worker).ScriptBlock
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
param($output)
Update-Progress 0
[array]$items = @($output | Where-Object { $null -ne $_ })
if ($items.Count -eq 0) {
Write-GUI " -> No third-party, telemetry, or orphaned scheduled tasks found.`n"
return
}
$cols = @(
@{ Header = "Task Name"; Property = "Name";     Width = 195 }
@{ Header = "Category";  Property = "Category"; Width = 155 }
@{ Header = "State";     Property = "State";    Width = 80  }
@{ Header = "Triggers";  Property = "Triggers"; Width = 120 }
@{ Header = "Folder";    Property = "TaskPath"; Width = 140 }
@{ Header = "Action";    Property = "Command";  Width = 280 }
)
$res = Show-UltixGridModal -Title "WinUltix - Scheduled Tasks Inspector (3rd-Party, Telemetry & Ghosts)" `
-Description "Core Windows tasks are hidden. Inspect 3rd-party updaters, MS bloat, and [GHOST] tasks with missing binaries." `
-Data $items -Columns $cols -PrimaryButtonText "Remove Selected (Unregister)" `
-SecondaryButtonText "Toggle State (Enable / Disable)"
if ($null -eq $res -or $res.Items.Count -eq 0) {
Write-GUI " -> Scheduled tasks operation cancelled.`n"
return
}
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
param([array]$Selected, [string]$Action)
$total     = $Selected.Count
$current   = 0
$okCount   = 0
$failCount = 0
foreach ($item in $Selected) {
$current++
$UltixSync.Progress = [int](($current / $total) * 100)
$fullTaskId = "$($item.TaskPath)$($item.Name)"
if ($Action -eq "Primary") {
$UltixSync.Logs.Enqueue(" -> Unregistering task: $fullTaskId")
try {
[void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'; Unregister-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)' -Confirm:`$false" -Action {
Stop-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction SilentlyContinue | Out-Null
Unregister-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -Confirm:$false -ErrorAction Stop | Out-Null
} -SuccessOutput "Unregistered task: $fullTaskId" -Module "Z4_Services")
$UltixSync.Logs.Enqueue("    [OK] Permanently removed $($item.Name).")
$okCount++
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to remove $($item.Name): $($_.Exception.Message)")
$failCount++
}
} else {
try {
if ($item.State -eq "Disabled") {
[void](Invoke-UltixStep -Command "Enable-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'" -Action {
Enable-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction Stop | Out-Null
} -SuccessOutput "Enabled task: $fullTaskId" -Module "Z4_Services")
$UltixSync.Logs.Enqueue(" -> [ENABLED]  $fullTaskId")
} else {
[void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'; Disable-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'" -Action {
Stop-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction SilentlyContinue | Out-Null
Disable-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction Stop | Out-Null
} -SuccessOutput "Disabled task: $fullTaskId" -Module "Z4_Services")
$UltixSync.Logs.Enqueue(" -> [DISABLED] $fullTaskId")
}
$okCount++
} catch {
$UltixSync.Logs.Enqueue("    [!] Failed to toggle $($item.Name): $($_.Exception.Message)")
$failCount++
}
}
}
return [PSCustomObject]@{
UltixTasksSummary = $true
Ok     = $okCount
Failed = $failCount
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixTasksSummary").Count -gt 0 }) | Select-Object -Last 1
if ($null -ne $sum) {
if ($sum.Failed -gt 0) {
Write-GUI " -> [!] Scheduled Tasks operations finished with errors ($($sum.Ok) succeeded, $($sum.Failed) failed).`n"
} else {
Write-GUI " -> [OK] Scheduled Tasks operations completed ($($sum.Ok) succeeded, 0 failed).`n"
}
} else {
Write-GUI " -> Scheduled Tasks operations completed.`n"
}
}.GetNewClosure())
}.GetNewClosure())
}
function Initialize-Z4UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabServices = New-Object System.Windows.Forms.TabPage
$tabServices.Text = "Services"
$tabServices.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$rowSvcLight = New-UltixActionRow -Parent $tabServices -Y 20 -MainRGB @(45, 85, 125) `
-Text "Background Services: OFFICE PROFILE" `
-Description "OFFICE PROFILE (Light): Symmetrically disables 12 telemetry and diagnostics services while keeping Printing, Windows Search, and LAN sharing 100% intact." `
-AuditDescription "AUDIT: Verifies 12 standard telemetry and background bloat services." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Light" -AuditLabel "Services (Office Profile)" -ModalTitle "WinUltix - Office Services Profile" -ModalDescription "Select services to configure. Unoptimized services are checked by default." -ExecutorFunction "Invoke-ApplyServices" -ExecutorExtraParams @{ ProfileName = "Office Profile" } -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Light" -AuditLabel "Services (Office Profile)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "To Disable"
}.GetNewClosure())
$rowSvcHeavy = New-UltixActionRow -Parent $tabServices -Y 70 -MainRGB @(135, 50, 50) `
-Text "Background Services: GAMING PROFILE" `
-Description "GAMING PROFILE (Heavy): Symmetrically disables up to 60 background services (SysMain, WSearch, Spooler, DPS/SRUM disk logging, Per-User Sync templates, GameInputSvc, Xbox)." `
-AuditDescription "AUDIT: Verifies 60 heavy background services including indexer, SRUM, Per-User templates, and print spooler." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Heavy" -AuditLabel "Services (Gaming Profile)" -ModalTitle "WinUltix - Gaming Services Profile" -ModalDescription "Select services to configure. Unoptimized services are checked by default." -ExecutorFunction "Invoke-ApplyServices" -ExecutorExtraParams @{ ProfileName = "Gaming Profile" } -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Heavy" -AuditLabel "Services (Gaming Profile)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "To Configure"
}.GetNewClosure())
$rowTelemetry = New-UltixActionRow -Parent $tabServices -Y 120 -MainRGB @(55, 58, 64) `
-Text "Disable Telemetry Tasks (Scheduler)" `
-Description "Disables 8 core Microsoft telemetry task branches in Task Scheduler: CEIP, CompatTelRunner/Appraiser, Autochk, DiskDiagnostic, Feedback, PerformanceTrace, WER, and XblGameSave." `
-AuditDescription "AUDIT: Verifies if Microsoft telemetry scheduled tasks are active in Task Scheduler." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-TelemetryTasksState" -AuditLabel "Scheduled Tasks" -ModalTitle "WinUltix - Scheduled Tasks Lockdown" -ModalDescription "Select tasks to modify (Apply = Disable, Revert = Enable)." -ExecutorFunction "Invoke-ApplyTasks" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-TelemetryTasksState" -AuditLabel "Scheduled Tasks" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Active"
}.GetNewClosure())
$lblManagers = New-Object System.Windows.Forms.Label
$lblManagers.Text = "Interactive Service, Task & Startup Inspectors"
$lblManagers.UseMnemonic = $false
$lblManagers.AccessibleName = "SectionHeader"
$lblManagers.Location = New-Object System.Drawing.Point(15, 172)
$lblManagers.Size = New-Object System.Drawing.Size(370, 18)
$lblManagers.ForeColor = [System.Drawing.Color]::DarkGray
$lblManagers.Font = Get-UltixFont -Role "SectionHeader"
$lblWarnMgr = New-Object System.Windows.Forms.Label
$lblWarnMgr.Text = "[!] MANUAL INSPECTORS ONLY -- DO NOT SELECT ALL!`r`nUse to inspect remaining services/tasks after running profiles."
$lblWarnMgr.UseMnemonic = $false
$lblWarnMgr.Location = New-Object System.Drawing.Point(15, 193)
$lblWarnMgr.Size = New-Object System.Drawing.Size(370, 40)
$lblWarnMgr.BackColor = [System.Drawing.Color]::FromArgb(255, 58, 35, 20)
$lblWarnMgr.ForeColor = [System.Drawing.Color]::Gold
$lblWarnMgr.BorderStyle = "FixedSingle"
$lblWarnMgr.TextAlign = "MiddleCenter"
$lblWarnMgr.Font = Get-UltixFont -Role "SectionHeader" -CustomSize 9.0
$tabServices.Controls.AddRange(@($lblManagers, $lblWarnMgr))
$btnSvcGrid = New-UltixButton -Parent $tabServices -X 15 -Y 242 -Width 370 -Height 40 -RGB @(45, 85, 125) `
-Text "System Services Manager (Interactive Grid)" `
-Description "MANUAL INSPECTOR: Sortable dark Services Manager with instant live search. Inspect remaining services (Critical OS services are locked in Red)." `
-OnClick ({ Show-ServicesGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnTasksGrid = New-UltixButton -Parent $tabServices -X 15 -Y 292 -Width 370 -Height 40 -RGB @(45, 85, 125) `
-Text "Scheduled Tasks Inspector (3rd-Party / Ghosts)" `
-Description "MANUAL INSPECTOR: Exposes 3rd-party updaters, Microsoft telemetry bloat, and orphaned [GHOST] tasks pointing to missing .exe files." `
-OnClick ({ Show-TasksGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnStartupGrid = New-UltixButton -Parent $tabServices -X 15 -Y 342 -Width 370 -Height 40 -RGB @(45, 85, 125) `
-Text "Deep Startup Manager (Run / StartupApproved)" `
-Description "MANUAL INSPECTOR: Audits Run, RunOnce, GPO Run, and Startup folders across x64/x86 hives, and decodes Task Manager StartupApproved binary states." `
-OnClick ({ Show-StartupGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
foreach ($row in @($rowSvcLight, $rowSvcHeavy, $rowTelemetry)) {
$allTabButtons.AddRange($row.Controls)
}
$allTabButtons.AddRange([System.Windows.Forms.Control[]]@($btnSvcGrid, $btnTasksGrid, $btnStartupGrid))
$TabControl.Controls.Add($tabServices)
}
function Get-UsbSecurityState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 20 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$remGuidKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"
$wpVal = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\StorageDevicePolicies" -Name "WriteProtect" -ErrorAction SilentlyContinue).WriteProtect
$denyWritePol = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Write" -ErrorAction SilentlyContinue).Deny_Write
$isReadOnlyActive = ($wpVal -eq 1 -and $denyWritePol -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "USB Read-Only Guard: Block Writing to USB Drives & MTP Phones (Prevents Data Leak)"
IsDetected    = (-not $isReadOnlyActive)
OptIn         = $true
ActionData    = @{ Layer = "WriteProtect"; OptIn = $true }
})
$denyExecPol = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Execute" -ErrorAction SilentlyContinue).Deny_Execute
$results.Add([PSCustomObject]@{
UIDisplayName = "USB Execution Guard: Block Running Executables (.exe) from Removable Drives"
IsDetected    = ($denyExecPol -ne 1)
OptIn         = $true
ActionData    = @{ Layer = "DenyExecute"; OptIn = $true }
})
$usbstorStart   = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR" -Name "Start" -ErrorAction SilentlyContinue).Start
$uaspKeyExists  = Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor"
$uaspstorStart  = if ($uaspKeyExists) { (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor" -Name "Start" -ErrorAction SilentlyContinue).Start } else { 4 }
$denyReadPol    = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Read" -ErrorAction SilentlyContinue).Deny_Read
$isHardLocked   = ($usbstorStart -eq 4 -and $uaspstorStart -eq 4 -and $denyReadPol -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "USB Total Blackout: Disable USBSTOR + UASPStor Drivers (Blocks all USB Sticks & SSDs)"
IsDetected    = (-not $isHardLocked)
OptIn         = $true
ActionData    = @{ Layer = "TotalBlock"; OptIn = $true }
})
$dmaLock = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\FVE" -Name "DisableExternalDMAUnderLock" -ErrorAction SilentlyContinue).DisableExternalDMAUnderLock
$usbLock = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" -Name "DisableUsbEnumerationOnLock" -ErrorAction SilentlyContinue).DisableUsbEnumerationOnLock
$isBadUsbLocked = ($dmaLock -eq 1 -and $usbLock -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "Anti-BadUSB & DMA Guard: Block New USB/PCIe Device Enumeration While Screen is Locked"
IsDetected    = (-not $isBadUsbLocked)
ActionData    = @{ Layer = "LockScreenGuard" }
})
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return @($results)
}
function Invoke-ApplyUsbSecurity {
param(
[Parameter(Mandatory=$true)][array]$SelectedItems,
[ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
if ($SelectedItems.Count -eq 0) { return }
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
param([array]$Items, [string]$Op)
$remBase    = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices"
$remGuidKey = "$remBase\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"
$wpdGuids   = @(
"$remBase\{6ac27878-a6fa-4155-ba85-f98f491d4f33}",
"$remBase\{f33fdc04-d1ac-4e8e-9a30-19bbd4b108ae}"
)
$storPolKey = "HKLM:\SYSTEM\CurrentControlSet\Control\StorageDevicePolicies"
$fveKey     = "HKLM:\SOFTWARE\Policies\Microsoft\FVE"
$pwrKey     = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
$verb           = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }
$total          = [math]::Max(1, $Items.Count)
$current        = 0
$errorCount     = 0
$succeededCount = 0
$orderedItems = if ($Op -eq 'Revert') {
@($Items | Sort-Object { if ($_.ActionData.Layer -eq 'WriteProtect') { 0 } else { 1 } })
} else {
$Items
}
foreach ($item in $orderedItems) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 100)
$UltixSync.Logs.Enqueue(" -> $verb USB Security Layer: $($item.UIDisplayName)")
} else {
Update-Progress ([int](($current / $total) * 100))
Write-GUI " -> $verb USB Security Layer: $($item.UIDisplayName)"
}
$layer = [string]$item.ActionData.Layer
try {
switch ($layer) {
"WriteProtect" {
if ($Op -eq 'Apply') {
Set-UltixRegValue -Path $storPolKey -Name "WriteProtect" -Value 1 -Type DWord -Module "Z5_Utilities"
Set-UltixRegValue -Path $remGuidKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
foreach ($wpdKey in $wpdGuids) {
Set-UltixRegValue -Path $wpdKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
}
} else {
Set-UltixRegValue -Path $storPolKey -Name "WriteProtect" -Value 0 -Type DWord -Module "Z5_Utilities"
$denyReadActive = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Read" -ErrorAction SilentlyContinue).Deny_Read
if ($denyReadActive -ne 1) {
Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
foreach ($wpdKey in $wpdGuids) {
if (Test-Path -LiteralPath $wpdKey) {
Remove-UltixRegItem -Path $wpdKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
}
}
}
}
}
"DenyExecute" {
if ($Op -eq 'Apply') {
Set-UltixRegValue -Path $remGuidKey -Name "Deny_Execute" -Value 1 -Type DWord -Module "Z5_Utilities"
} else {
Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Execute" -IgnoreMissing -Module "Z5_Utilities"
}
}
"TotalBlock" {
if ($Op -eq 'Apply') {
Set-ProtectedServiceStart -ServiceName "USBSTOR" -StartValue 4 -Module "Z5_Utilities"
if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor") {
Set-ProtectedServiceStart -ServiceName "UASPStor" -StartValue 4 -Module "Z5_Utilities"
}
Set-UltixRegValue -Path $remGuidKey -Name "Deny_Read" -Value 1 -Type DWord -Module "Z5_Utilities"
Set-UltixRegValue -Path $remGuidKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
foreach ($wpdKey in $wpdGuids) {
Set-UltixRegValue -Path $wpdKey -Name "Deny_Read" -Value 1 -Type DWord -Module "Z5_Utilities"
Set-UltixRegValue -Path $wpdKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
}
} else {
Set-ProtectedServiceStart -ServiceName "USBSTOR" -StartValue 3 -Module "Z5_Utilities"
if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor") {
Set-ProtectedServiceStart -ServiceName "UASPStor" -StartValue 3 -Module "Z5_Utilities"
}
Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Read" -IgnoreMissing -Module "Z5_Utilities"
foreach ($wpdKey in $wpdGuids) {
if (Test-Path -LiteralPath $wpdKey) {
Remove-UltixRegItem -Path $wpdKey -Name "Deny_Read" -IgnoreMissing -Module "Z5_Utilities"
}
}
$wpActive = (Get-ItemProperty -LiteralPath $storPolKey -Name "WriteProtect" -ErrorAction SilentlyContinue).WriteProtect
if ($null -eq $wpActive -or $wpActive -eq 0) {
Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
foreach ($wpdKey in $wpdGuids) {
if (Test-Path -LiteralPath $wpdKey) {
Remove-UltixRegItem -Path $wpdKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
}
}
}
}
Set-UltixRebootRequired -Reason "USB Guard"
}
"LockScreenGuard" {
if ($Op -eq 'Apply') {
Set-UltixRegValue -Path $fveKey -Name "DisableExternalDMAUnderLock" -Value 1 -Type DWord -Module "Z5_Utilities"
Set-UltixRegValue -Path $pwrKey -Name "DisableUsbEnumerationOnLock" -Value 1 -Type DWord -Module "Z5_Utilities"
} else {
Remove-UltixRegItem -Path $fveKey -Name "DisableExternalDMAUnderLock" -IgnoreMissing -Module "Z5_Utilities"
Remove-UltixRegItem -Path $pwrKey -Name "DisableUsbEnumerationOnLock" -IgnoreMissing -Module "Z5_Utilities"
}
Set-UltixRebootRequired -Reason "USB Guard"
}
default {
throw "Unsupported USB security layer '$layer'."
}
}
$succeededCount++
} catch {
$errorCount++
& $logLine "    [ERROR] Failed on USB Security Layer '$layer' ($($item.UIDisplayName)): $($_.Exception.Message)"
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixUsbResult = $true
ErrorCount     = $errorCount
SucceededCount = $succeededCount
TotalCount     = $orderedItems.Count
Operation      = $Op
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
$res      = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixUsbResult").Count -gt 0 }) | Select-Object -Last 1
$errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }
if ($errCount -gt 0) {
Write-GUI " -> [!] USB Perimeter Security configuration finished with $errCount error(s) ($Operation).`n"
} else {
Write-GUI " -> USB Perimeter Security configuration completed ($Operation).`n"
}
}.GetNewClosure())
}
function Set-CustomDNS {
param(
[Parameter(Mandatory=$true)][string]$Provider,
[bool]$EnableDoH = $true,
[bool]$EnableIPv6 = $true,
[System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
Write-GUI " -> Applying DNS profile '$Provider' (DoH: $EnableDoH, IPv6: $EnableIPv6)..."
Update-Progress 20
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($Provider, $EnableDoH, $EnableIPv6) -ScriptBlock {
param([string]$TargetProvider, [bool]$UseDoH, [bool]$UseIPv6)
$logLine = {
param([string]$Msg)
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Msg) } else { Write-GUI $Msg }
}
$normIp = {
param([string]$Addr)
$parsed = $null
if ([System.Net.IPAddress]::TryParse($Addr, [ref]$parsed)) { return $parsed.ToString() }
return $Addr.Trim().ToLowerInvariant()
}
$dnsCatalog = Get-UltixDnsCatalog
$isDhcp     = ($TargetProvider -eq "Default (DHCP)")
$cfg        = if (-not $isDhcp -and $dnsCatalog.Contains($TargetProvider)) { $dnsCatalog[$TargetProvider] } else { $null }
if (-not $isDhcp -and $null -eq $cfg) {
& $logLine " [ERROR] Unknown DNS provider profile '$TargetProvider'. Aborting without changes."
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixDnsResult     = $true
Aborted            = $true
AbortReason        = "Unknown DNS provider '$TargetProvider'"
AdapterCount       = 0
ConfiguredAdapters = 0
ErrorCount         = 1
IPv4Errors         = 0
IPv6Errors         = 0
DoHErrors          = 0
CacheErrors        = 0
CacheFlushed       = $false
}
}
$routedAdapters = @(Get-UltixActiveNetworkAdapters)
if ($routedAdapters.Count -eq 0) {
& $logLine " [ERROR] No active network adapters with a default gateway found. DNS changes aborted."
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixDnsResult     = $true
Aborted            = $true
AbortReason        = "No active network adapters detected"
AdapterCount       = 0
ConfiguredAdapters = 0
ErrorCount         = 1
IPv4Errors         = 0
IPv6Errors         = 0
DoHErrors          = 0
CacheErrors        = 0
CacheFlushed       = $false
}
}
$wellKnownBase = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters\DohWellKnownServers"
$ifSpecBase    = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters"
$hasDohCmd     = (
$null -ne (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue) -and
$null -ne (Get-Command Set-DnsClientDohServerAddress -ErrorAction SilentlyContinue) -and
$null -ne (Get-Command Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)
)
$totalErrors        = 0
$ipv4Errors         = 0
$ipv6Errors         = 0
$dohErrors          = 0
$cacheErrors        = 0
$configuredAdapters = 0
$cacheFlushed       = $false
$existingDohSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
if (-not $isDhcp -and $UseDoH -and $hasDohCmd) {
try {
foreach ($dohEntry in @(Get-DnsClientDohServerAddress -ErrorAction Stop)) {
if (-not [string]::IsNullOrWhiteSpace($dohEntry.ServerAddress)) {
[void]$existingDohSet.Add((& $normIp ([string]$dohEntry.ServerAddress)))
}
}
} catch {
$dohErrors++
$totalErrors++
& $logLine " [ERROR] Failed to query existing DnsClient DoH server table: $($_.Exception.Message)"
}
}
$totalNics = $routedAdapters.Count
$nicIdx    = 0
foreach ($nicInfo in $routedAdapters) {
$nicIdx++
if ($null -ne $UltixSync) {
$UltixSync.Progress = 20 + [int](($nicIdx / $totalNics) * 70)
}
$ifIndex     = $nicInfo.InterfaceIndex
$ifGuid      = $nicInfo.InterfaceGuid
$ifName      = $nicInfo.InterfaceName
$nicErrCount = 0
$dohV4Root = "$ifSpecBase\$ifGuid\DohInterfaceSettings\Doh"
$dohV6Root = "$ifSpecBase\$ifGuid\DohInterfaceSettings\Doh6"
foreach ($dohRoot in @($dohV4Root, $dohV6Root)) {
try {
Remove-UltixRegItem -Path $dohRoot -IgnoreMissing -Module "Z5_Utilities"
} catch {
$nicErrCount++
$dohErrors++
& $logLine " [ERROR] [$ifName]: Failed to clear previous DoH interface settings ($dohRoot): $($_.Exception.Message)"
}
}
if ($isDhcp) {
try {
[void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses" -Action {
Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses -ErrorAction Stop
} -SuccessOutput "Reset DNS to DHCP on [$ifName]" -Module "Z5_Utilities")
& $logLine " -> [$ifName]: Reverted IPv4/IPv6 DNS to DHCP and cleared DoH locks."
} catch {
$nicErrCount++
$ipv4Errors++
& $logLine " [ERROR] [$ifName]: Failed to reset DNS to DHCP: $($_.Exception.Message)"
}
if ($nicErrCount -eq 0) {
$configuredAdapters++
} else {
$totalErrors += $nicErrCount
}
continue
}
$allServers = [System.Collections.Generic.List[string]]::new()
$v4List     = @($cfg.IPv4)
$v6List     = @($cfg.IPv6)
$v4Literal  = ($v4List | ForEach-Object { "'$_'" }) -join ","
if ((-not $UseIPv6 -or $v6List.Count -eq 0) -and -not [string]::IsNullOrWhiteSpace($nicInfo.StaticNameServerV6)) {
try {
[void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses" -Action {
Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses -ErrorAction Stop
} -SuccessOutput "Cleared live static IPv6 DNS in NSI on [$ifName]" -Module "Z5_Utilities")
} catch {
$nicErrCount++
$ipv6Errors++
& $logLine " [ERROR] [$ifName]: Failed to clear live static IPv6 DNS in NSI: $($_.Exception.Message)"
}
}
try {
[void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses @($v4Literal)" -Action {
Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $v4List -ErrorAction Stop
} -SuccessOutput "Enforced IPv4 DNS ($($v4List -join ', ')) on [$ifName]" -Module "Z5_Utilities")
foreach ($ip4 in $v4List) { $allServers.Add($ip4) }
} catch {
$nicErrCount++
$ipv4Errors++
& $logLine " [ERROR] [$ifName]: Failed to set IPv4 DNS servers: $($_.Exception.Message)"
}
if ($UseIPv6 -and $v6List.Count -gt 0) {
$v6Literal = ($v6List | ForEach-Object { "'$_'" }) -join ","
try {
[void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses @($v6Literal)" -Action {
Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $v6List -ErrorAction Stop
} -SuccessOutput "Enforced IPv6 DNS ($($v6List -join ', ')) on [$ifName]" -Module "Z5_Utilities")
foreach ($ip6 in $v6List) { $allServers.Add($ip6) }
} catch {
$nicErrCount++
$ipv6Errors++
& $logLine " [ERROR] [$ifName]: Failed to set IPv6 DNS servers (IPv6 stack unbound or unavailable): $($_.Exception.Message)"
}
} else {
if ($UseIPv6 -and $v6List.Count -eq 0) {
& $logLine " [*] [$ifName]: '$TargetProvider' is IPv4-only (no native IPv6 DNS). Cleared static IPv6 override to prevent filter bypass."
}
$tcp6IfKey = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$ifGuid"
if (Test-Path -LiteralPath $tcp6IfKey) {
$curV6Ns = (Get-ItemProperty -LiteralPath $tcp6IfKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
if (-not [string]::IsNullOrWhiteSpace($curV6Ns)) {
try {
Set-UltixRegValue -Path $tcp6IfKey -Name "NameServer" -Value "" -Type String -Module "Z5_Utilities"
} catch {
$nicErrCount++
$ipv6Errors++
& $logLine " [ERROR] [$ifName]: Failed to clear Tcpip6 static NameServer registry fallback: $($_.Exception.Message)"
}
}
}
}
if ($allServers.Count -gt 0) {
& $logLine " -> [$ifName]: Enforced servers: $($allServers -join ', ')"
}
if ($UseDoH) {
if ($allServers.Count -eq 0) {
$nicErrCount++
$dohErrors++
& $logLine " [ERROR] [$ifName]: Skipped DoH activation because no DNS servers were enforced on this adapter."
} else {
$nicDohErrors    = 0
$dohAppliedCount = 0
foreach ($ip in $allServers) {
$ipDohFailed = $false
$normTarget  = & $normIp $ip
if ($hasDohCmd) {
$isExistingDoh = $existingDohSet.Contains($normTarget)
$dohCmdText    = if ($isExistingDoh) {
"Set-DnsClientDohServerAddress -ServerAddress '$ip' -DohTemplate '$($cfg.Template)' -AllowFallbackToUdp `$true -AutoUpgrade `$true"
} else {
"Add-DnsClientDohServerAddress -ServerAddress '$ip' -DohTemplate '$($cfg.Template)' -AllowFallbackToUdp `$true -AutoUpgrade `$true"
}
try {
[void](Invoke-UltixStep -Command $dohCmdText -Action {
if ($isExistingDoh) {
[void](Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $cfg.Template -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop)
"Updated DoH template for $ip"
} else {
[void](Add-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $cfg.Template -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop)
"Added DoH template for $ip"
}
} -SuccessOutput "Configured DoH template for $ip" -Module "Z5_Utilities")
[void]$existingDohSet.Add($normTarget)
} catch {
$ipDohFailed = $true
$nicDohErrors++
$nicErrCount++
$dohErrors++
& $logLine " [ERROR] [$ifName]: Failed to register DoH template via DnsClient cmdlet for ${ip}: $($_.Exception.Message)"
}
}
$wkKey = "$wellKnownBase\$ip"
try {
Set-UltixRegValue -Path $wkKey -Name "Template" -Value $cfg.Template -Type String -Module "Z5_Utilities"
} catch {
$ipDohFailed = $true
$nicDohErrors++
$nicErrCount++
$dohErrors++
& $logLine " [ERROR] [$ifName]: Failed to write DohWellKnownServers template for ${ip}: $($_.Exception.Message)"
}
$isV6         = ($ip -match ":")
$targetDohKey = if ($isV6) { "$dohV6Root\$ip" } else { "$dohV4Root\$ip" }
try {
Set-UltixRegValue -Path $targetDohKey -Name "DohFlags" -Value ([uint64]1) -Type QWord -Module "Z5_Utilities"
} catch {
$ipDohFailed = $true
$nicDohErrors++
$nicErrCount++
$dohErrors++
& $logLine " [ERROR] [$ifName]: Failed to enforce DohFlags for ${ip}: $($_.Exception.Message)"
}
if (-not $ipDohFailed) {
$dohAppliedCount++
}
}
if ($nicDohErrors -eq 0 -and $dohAppliedCount -eq $allServers.Count) {
if ($hasDohCmd) {
& $logLine "    [+] Native DoH encryption activated ($($cfg.Template))."
} else {
& $logLine "    [*] [$ifName]: Native DoH cmdlets unavailable on this Windows build (Win11+ required); wrote DoH registry policies only."
}
} else {
& $logLine "    [!] Native DoH activation incomplete on [$ifName] ($dohAppliedCount/$($allServers.Count) server(s) configured; $nicDohErrors error(s))."
}
}
}
if ($nicErrCount -eq 0 -and $allServers.Count -gt 0) {
$configuredAdapters++
} else {
$totalErrors += $nicErrCount
}
}
try {
[void](Invoke-UltixStep -Command "Clear-DnsClientCache" -Action {
Clear-DnsClientCache -ErrorAction Stop
} -SuccessOutput "Flushed DNS resolver cache" -Module "Z5_Utilities")
$cacheFlushed = $true
} catch {
$cacheErrors++
$totalErrors++
& $logLine " [ERROR] Failed to flush DNS resolver cache: $($_.Exception.Message)"
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{
UltixDnsResult     = $true
Aborted            = $false
AbortReason        = ""
AdapterCount       = $totalNics
ConfiguredAdapters = $configuredAdapters
ErrorCount         = $totalErrors
IPv4Errors         = $ipv4Errors
IPv6Errors         = $ipv6Errors
DoHErrors          = $dohErrors
CacheErrors        = $cacheErrors
CacheFlushed       = $cacheFlushed
}
} -OnComplete ({
param($taskOut)
Update-Progress 0
Update-DNSLabel
$res = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixDnsResult").Count -gt 0 }) | Select-Object -Last 1
if ($null -eq $res) {
Write-GUI " -> [!] DNS configuration finished with an unknown result state.`n"
return
}
if ($res.Aborted) {
Write-GUI " -> [!] DNS configuration aborted: $($res.AbortReason).`n"
return
}
if ($res.ErrorCount -gt 0) {
$layerParts = [System.Collections.Generic.List[string]]::new()
if ($res.IPv4Errors -gt 0)  { $layerParts.Add("IPv4: $($res.IPv4Errors)") }
if ($res.IPv6Errors -gt 0)  { $layerParts.Add("IPv6: $($res.IPv6Errors)") }
if ($res.DoHErrors -gt 0)   { $layerParts.Add("DoH: $($res.DoHErrors)") }
if ($res.CacheErrors -gt 0) { $layerParts.Add("Cache: $($res.CacheErrors)") }
$breakdown = if ($layerParts.Count -gt 0) { " [$($layerParts -join ', ')]" } else { "" }
Write-GUI " -> [!] DNS configuration finished with $($res.ErrorCount) error(s) across $($res.AdapterCount) adapter(s)$breakdown.`n"
} else {
Write-GUI " -> DNS configuration completed across $($res.ConfiguredAdapters)/$($res.AdapterCount) adapter(s) and resolver cache flushed.`n"
}
}.GetNewClosure())
}
function Start-ClassicNet {
Invoke-UltixStep -Command "Start-Process 'ncpa.cpl'" -Action {
Start-Process "ncpa.cpl"
} -SuccessOutput "Launched Network Connections (ncpa.cpl)" -Module "Z5_Utilities"
}
function Start-ClassicApps {
Invoke-UltixStep -Command "Start-Process 'appwiz.cpl'" -Action {
Start-Process "appwiz.cpl"
} -SuccessOutput "Launched Programs and Features (appwiz.cpl)" -Module "Z5_Utilities"
}
function Start-ClassicSound {
Invoke-UltixStep -Command "Start-Process 'mmsys.cpl'" -Action {
Start-Process "mmsys.cpl"
} -SuccessOutput "Launched Sound Properties (mmsys.cpl)" -Module "Z5_Utilities"
}
function Start-ClassicPrinters {
$shellUri = "shell:::{26EE0668-A00A-44D7-9371-BEB064C98683}\0\::{A8A91A66-3A7D-4424-8D24-04E180695C7A}"
Invoke-UltixStep -Command "Start-Process 'explorer.exe' -ArgumentList '$shellUri'" -Action {
Start-Process "explorer.exe" -ArgumentList $shellUri
} -SuccessOutput "Launched Win32 Devices and Printers" -Module "Z5_Utilities"
}
function Start-ClassicSysProp {
Invoke-UltixStep -Command "Start-Process 'SystemPropertiesAdvanced.exe'" -Action {
Start-Process "SystemPropertiesAdvanced.exe"
} -SuccessOutput "Launched Advanced System Properties" -Module "Z5_Utilities"
}
function Start-ClassicPower {
Invoke-UltixStep -Command "Start-Process 'powercfg.cpl'" -Action {
Start-Process "powercfg.cpl"
} -SuccessOutput "Launched Power Options (powercfg.cpl)" -Module "Z5_Utilities"
}
function Start-ClassicGpoOrReg {
if ([System.IO.File]::Exists("$env:windir\System32\gpedit.msc")) {
$gpoPath = "$env:windir\System32\gpedit.msc"
Invoke-UltixStep -Command "Start-Process 'mmc.exe' -ArgumentList '`"$gpoPath`"'" -Action {
Start-Process "mmc.exe" -ArgumentList "`"$gpoPath`""
} -SuccessOutput "Launched Local Group Policy Editor (gpedit.msc)" -Module "Z5_Utilities"
} else {
Invoke-UltixStep -Command "Start-Process 'regedit.exe'" -Action {
Start-Process "regedit.exe"
} -SuccessOutput "Launched Registry Editor (regedit.exe)" -Module "Z5_Utilities"
}
}
function Start-ClassicCompMgmt {
Invoke-UltixStep -Command "Start-Process 'compmgmt.msc'" -Action {
Start-Process "compmgmt.msc"
} -SuccessOutput "Launched Computer Management (compmgmt.msc)" -Module "Z5_Utilities"
}
function Initialize-Z5UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabSec = New-Object System.Windows.Forms.TabPage
$tabSec.Text = "Security"
$tabSec.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$invokeSecReg = ({
param(
[string]$ScannerFn,
[string]$CategoryName,
[string]$ModalTitle,
[string]$AuditHeader,
[switch]$AuditOnly
)
Invoke-UltixAuditFlow `
-ScannerFunction $ScannerFn `
-AuditLabel $AuditHeader `
-ModalTitle $ModalTitle `
-ModalDescription "Select security & privacy policies to apply or revert." `
-ExecutorFunction "Invoke-ApplyRegistry" `
-ExecutorExtraParams @{
CategoryName = $CategoryName
RefreshShell = $true
} `
-ControlsToDisable $allTabButtons.ToArray() `
-AuditOnly:$AuditOnly.IsPresent `
-AuditPrefix "To Optimize" `
-EnableRevert
}.GetNewClosure())
$rowPrivacy = New-UltixActionRow -Parent $tabSec -Y 20 -MainRGB @(55, 58, 64) `
-Text "Privacy & Background Apps (AppPrivacy)" `
-Description "Blocks OS telemetry, locks 28 UWP background permissions (Camera, Mic, Location, Contacts), disables Edge background boost, and stops ContentDeliveryManager." `
-AuditDescription "AUDIT: Checks the registry for telemetry, UWP AppPrivacy, Edge, and ContentDeliveryManager blocks." `
-OnClick ({ & $invokeSecReg "Get-RegState_Privacy" "Privacy" "WinUltix - Privacy & AppPrivacy Policies" "Privacy Policies" }.GetNewClosure()) `
-OnAudit ({ & $invokeSecReg "Get-RegState_Privacy" "Privacy" "WinUltix - Privacy & AppPrivacy Policies" "Privacy Policies" -AuditOnly }.GetNewClosure())
$rowBoot = New-UltixActionRow -Parent $tabSec -Y 70 -MainRGB @(55, 58, 64) `
-Text "Boot, SvcHost & WPBT (BIOS Block)" `
-Description "Blocks motherboard BIOS/UEFI binary injection (DisableWpbtExecution), disables Fast Startup hibernation bugs, blocks RDP, and consolidates SvcHost processes." `
-AuditDescription "AUDIT: Verifies WPBT BIOS block, Fast Startup, SvcHost RAM threshold, and RDP locks." `
-OnClick ({ & $invokeSecReg "Get-RegState_SystemBoot" "SystemBoot" "WinUltix - Boot & Kernel Security" "Boot & Kernel Security" }.GetNewClosure()) `
-OnAudit ({ & $invokeSecReg "Get-RegState_SystemBoot" "SystemBoot" "WinUltix - Boot & Kernel Security" "Boot & Kernel Security" -AuditOnly }.GetNewClosure())
$rowUsbGuard = New-UltixActionRow -Parent $tabSec -Y 120 -MainRGB @(135, 50, 50) `
-Text "USB Storage & BadUSB Guard (Lockdown)" `
-Description "4-Layer USB & MTP perimeter defense: Read-Only Write Protection, Execute-Deny (.exe), Full USBSTOR + UASPStor driver blackout, and Lock-Screen BadUSB/DMA guard." `
-AuditDescription "AUDIT: Checks USB/MTP Write-Protect, USBSTOR/UASPStor driver states, and Lock-Screen DMA/BadUSB policies." `
-OnClick ({
Invoke-UltixAuditFlow -ScannerFunction "Get-UsbSecurityState" -AuditLabel "USB Perimeter Security" -ModalTitle "WinUltix - USB Storage & BadUSB Guard" -ModalDescription "Select USB protection layers to enforce (Apply = Lock, Revert = Unlock to Windows Defaults)." -ExecutorFunction "Invoke-ApplyUsbSecurity" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
}.GetNewClosure()) `
-OnAudit ({
Invoke-UltixAuditFlow -ScannerFunction "Get-UsbSecurityState" -AuditLabel "USB Perimeter Security" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Unlocked"
}.GetNewClosure())
$btnRegSRP = New-UltixButton -Parent $tabSec -X 15 -Y 170 -Width 235 -Height 40 -RGB @(135, 50, 50) `
-Text "Execution Blocks (SRP + IFEO)" `
-Description "DUAL-LAYER KERNEL LOCK: Combines Software Restriction Policies (Safer API) with Image File Execution Options (IFEO) to permanently block telemetry or custom .exe files." `
-OnClick ({
Invoke-UltixAuditFlow `
-ScannerFunction "Get-RegState_SRP" `
-AuditLabel "Dual-Layer Execution Locks (SRP + IFEO)" `
-ModalTitle "WinUltix - SRP & IFEO Lockdown" `
-ModalDescription "Select executables to permanently block via OS policies (Apply = Lock, Revert = Unlock)." `
-ExecutorFunction "Invoke-ApplySRP" `
-ControlsToDisable $allTabButtons.ToArray() `
-EnableRevert
}.GetNewClosure())
$btnAddSRP = New-UltixButton -Parent $tabSec -X 255 -Y 170 -Width 40 -Height 40 -RGB @(45, 95, 60) `
-Text "+" `
-Description "ADD CUSTOM TARGET: Browse for an .exe file to add to your custom SRP+IFEO block list." `
-OnClick ({
$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Filter = "Executables (*.exe)|*.exe"
$dlg.Title = "Select Executable to Block (SRP+IFEO)"
$dlg.InitialDirectory = "$env:ProgramFiles"
try {
if ($dlg.ShowDialog($global:form) -eq [System.Windows.Forms.DialogResult]::OK) {
$fullPath = [System.IO.Path]::GetFullPath($dlg.FileName)
$exeName  = [System.IO.Path]::GetFileName($fullPath)
$protectedCoreBins = '^(?i)(ntoskrnl|winload|bootmgr|explorer|svchost|lsass|csrss|smss|wininit|winlogon|userinit|logonui|consent|credentialuibroker|services|dwm|fontdrvhost|sihost|taskhostw|runtimebroker|startmenuexperiencehost|shellexperiencehost|conhost|cmd|powershell|pwsh|regedit|mmc|taskmgr|systray|gpupdate|rundll32|dllhost|msiexec|dism|sfc|sc|net|net1|icacls|bcdedit|msmpeng|nissrv|securityhealthservice|smartscreen|WinUltix)\.exe$'
if ($exeName -match $protectedCoreBins) {
[System.Windows.Forms.MessageBox]::Show("Blocking core Windows shell, security, or kernel binary '$exeName' is forbidden to prevent OS lockout.", "WinUltix - Safety Guard", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
return
}
$regKey   = "HKLM:\SOFTWARE\WinUltix\SRP"
$valLabel = $exeName
if (Test-Path -LiteralPath $regKey) {
$existingProps = Get-ItemProperty -LiteralPath $regKey -ErrorAction SilentlyContinue
if ($null -ne $existingProps) {
$existingNames = @($existingProps.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' } | Select-Object -ExpandProperty Name)
foreach ($en in $existingNames) {
if ([string]::Equals([string]$existingProps.$en, $fullPath, [System.StringComparison]::OrdinalIgnoreCase)) {
Write-GUI " -> Custom SRP+IFEO target already registered: $en ($fullPath)`n"
return
}
}
if ($existingNames -contains $valLabel) {
$parentFolder = [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($fullPath))
$baseAlias    = if (-not [string]::IsNullOrWhiteSpace($parentFolder)) { "$exeName ($parentFolder)" } else { "$exeName #2" }
$valLabel     = $baseAlias
$suffixIdx    = 2
while ($existingNames -contains $valLabel) {
$valLabel = "$baseAlias #$suffixIdx"
$suffixIdx++
}
}
}
}
Set-UltixRegValue -Path $regKey -Name $valLabel -Value $fullPath -Type String -Module "Z5_Utilities"
Write-GUI " -> Added custom SRP+IFEO target: $valLabel ($fullPath)`n"
}
} catch {
Write-GUI " -> [ERROR] Failed to register custom SRP+IFEO target: $($_.Exception.Message)`n"
} finally {
$dlg.Dispose()
}
}.GetNewClosure())
$btnClrSRP = New-UltixButton -Parent $tabSec -X 300 -Y 170 -Width 40 -Height 40 -RGB @(55, 58, 64) `
-Text "-" `
-Description "CLEAR CUSTOM TARGETS: Unlocks any active custom SRP+IFEO blocks and purges the custom tracking list." `
-OnClick ({
$regKey = "HKLM:\SOFTWARE\WinUltix\SRP"
if (-not (Test-Path -LiteralPath $regKey)) {
Write-GUI " -> Custom SRP+IFEO roster is already empty.`n"
return
}
$customItems = @(Get-RegState_SRP | Where-Object { $_.ActionData.IsCustom -eq $true })
if ($customItems.Count -gt 0) {
Write-GUI " -> Reverting $($customItems.Count) custom SRP+IFEO rule(s) before purging custom roster..."
Invoke-ApplySRP -SelectedItems $customItems -Operation "Revert" -ControlsToDisable $allTabButtons.ToArray() -ClearCustomRosterOnSuccess
} else {
try {
Remove-UltixRegItem -Path $regKey -IgnoreMissing -Module "Z5_Utilities"
Write-GUI " -> Empty custom SRP+IFEO tracking database purged.`n"
} catch {
Write-GUI " -> [ERROR] Failed to purge empty custom SRP+IFEO tracking key: $($_.Exception.Message)`n"
}
}
}.GetNewClosure())
$btnAudSRP = New-UltixButton -Parent $tabSec -X 345 -Y 170 -Width 40 -Height 40 -RGB @(72, 76, 82) `
-Text "?" `
-Description "AUDIT: Verifies active Software Restriction Policies (SRP) and IFEO kernel locks." `
-OnClick ({
Invoke-UltixAuditFlow `
-ScannerFunction "Get-RegState_SRP" `
-AuditLabel "Dual-Layer Execution Locks (SRP + IFEO)" `
-ControlsToDisable $allTabButtons.ToArray() `
-AuditOnly `
-AuditPrefix "To Block"
}.GetNewClosure())
$dnsCatalogRef = Get-UltixDnsCatalog
$dnsUiState    = @{ LastPreview = "" }
$z5LocalFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$dnsComboFont = New-Object System.Drawing.Font("Segoe UI", 9.5)
$dnsBadgeFont = New-Object System.Drawing.Font("Consolas", 8.5, [System.Drawing.FontStyle]::Bold)
$dnsCheckFont = New-Object System.Drawing.Font("Segoe UI", 9.0)
$dnsLabelFont = New-Object System.Drawing.Font("Consolas", 8.75, [System.Drawing.FontStyle]::Bold)
$z5LocalFonts.AddRange([System.Drawing.Font[]]@($dnsComboFont, $dnsBadgeFont, $dnsCheckFont, $dnsLabelFont))
$tabSec.Add_Disposed({
foreach ($f in $z5LocalFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}.GetNewClosure())
$lblDNS = New-Object System.Windows.Forms.Label
$lblDNS.Text = "Hardened DNS, Parental Control & Native DoH"
$lblDNS.AccessibleName = "SectionHeader"
$lblDNS.UseMnemonic = $false
$lblDNS.Location = New-Object System.Drawing.Point(15, 224)
$lblDNS.Size = New-Object System.Drawing.Size(370, 20)
$lblDNS.ForeColor = [System.Drawing.Color]::DarkGray
$lblDNS.Font = Get-UltixFont -Role "SectionHeader"
$comboDNS = New-Object System.Windows.Forms.ComboBox
$comboDNS.Location = New-Object System.Drawing.Point(15, 247)
$comboDNS.Size = New-Object System.Drawing.Size(260, 28)
$comboDNS.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
$comboDNS.ForeColor = [System.Drawing.Color]::White
$comboDNS.DropDownStyle = "DropDownList"
$comboDNS.DrawMode = [System.Windows.Forms.DrawMode]::OwnerDrawFixed
$comboDNS.ItemHeight = 22
$comboDNS.IntegralHeight = $false
$comboDNS.MaxDropDownItems = $dnsCatalogRef.Count
$comboDNS.DropDownHeight = [math]::Min(410, ($dnsCatalogRef.Count * 22) + 8)
$comboDNS.DropDownWidth = 480
$comboDNS.Font = $dnsComboFont
$comboDNS.Items.AddRange([object[]]@($dnsCatalogRef.Keys))
$comboDNS.SelectedIndex = 0
$comboDNS.Add_DrawItem({
param($src, $e)
if ($e.Index -lt 0 -or $e.Index -ge $src.Items.Count) { return }
$itemName   = [string]$src.Items[$e.Index]
$isEditBox  = (($e.State -band [System.Windows.Forms.DrawItemState]::ComboBoxEdit) -ne 0)
$isSelected = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
if (-not $isEditBox -and $isSelected -and $dnsUiState.LastPreview -ne $itemName) {
$dnsUiState.LastPreview = $itemName
Show-Description (Format-UltixDnsDescription -Provider $itemName)
}
$bgColor = if ($isSelected -and -not $isEditBox) {
[System.Drawing.Color]::FromArgb(255, 45, 85, 125)
} elseif ($isEditBox) {
[System.Drawing.Color]::FromArgb(255, 55, 58, 64)
} elseif (($e.Index % 2) -eq 1) {
[System.Drawing.Color]::FromArgb(255, 36, 39, 45)
} else {
[System.Drawing.Color]::FromArgb(255, 28, 30, 34)
}
$bgBrush = New-Object System.Drawing.SolidBrush($bgColor)
try {
$e.Graphics.FillRectangle($bgBrush, $e.Bounds)
} finally {
$bgBrush.Dispose()
}
$cfg = if ($dnsCatalogRef.Contains($itemName)) { $dnsCatalogRef[$itemName] } else { $null }
$nameColor = if ($null -ne $cfg -and $cfg.Category -eq "Parental" -and -not $isEditBox) {
[System.Drawing.Color]::FromArgb(255, 255, 232, 165)
} else {
[System.Drawing.Color]::White
}
if ($isEditBox) {
$editRect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 2), $e.Bounds.Y, [math]::Max(10, $e.Bounds.Width - 4), $e.Bounds.Height)
[System.Windows.Forms.TextRenderer]::DrawText(
$e.Graphics, $itemName, $src.Font, $editRect, $nameColor,
([System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
)
return
}
$badgeText  = if ($null -ne $cfg) { [string]$cfg.Badge } else { "" }
$badgeColor = [System.Drawing.Color]::Silver
if ($null -ne $cfg) {
switch ($cfg.Category) {
"Parental" { $badgeColor = [System.Drawing.Color]::Gold }
"AdBlock"  { $badgeColor = [System.Drawing.Color]::LightGreen }
"Security" { $badgeColor = [System.Drawing.Color]::LightSkyBlue }
"Standard" { $badgeColor = [System.Drawing.Color]::FromArgb(255, 190, 200, 212) }
}
}
$badgeWidth = 175
$nameRect   = New-Object System.Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, [math]::Max(10, $e.Bounds.Width - $badgeWidth - 12), $e.Bounds.Height)
$badgeRect  = New-Object System.Drawing.Rectangle(($e.Bounds.Right - $badgeWidth - 6), $e.Bounds.Y, $badgeWidth, $e.Bounds.Height)
[System.Windows.Forms.TextRenderer]::DrawText(
$e.Graphics, $itemName, $src.Font, $nameRect, $nameColor,
([System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
)
if (-not [string]::IsNullOrWhiteSpace($badgeText)) {
[System.Windows.Forms.TextRenderer]::DrawText(
$e.Graphics, $badgeText, $dnsBadgeFont, $badgeRect, $badgeColor,
([System.Windows.Forms.TextFormatFlags]::Right -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::SingleLine -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
)
}
}.GetNewClosure())
$chkDoH = New-Object System.Windows.Forms.CheckBox
$chkDoH.Text = "Enforce Native DNS-over-HTTPS (DoH)"
$chkDoH.Location = New-Object System.Drawing.Point(15, 280)
$chkDoH.Size = New-Object System.Drawing.Size(235, 22)
$chkDoH.Font = $dnsCheckFont
$chkDoH.ForeColor = [System.Drawing.Color]::LightGray
$chkDoH.Checked = $true
$chkIPv6 = New-Object System.Windows.Forms.CheckBox
$chkIPv6.Text = "Configure IPv6 DNS"
$chkIPv6.Location = New-Object System.Drawing.Point(255, 280)
$chkIPv6.Size = New-Object System.Drawing.Size(135, 22)
$chkIPv6.Font = $dnsCheckFont
$chkIPv6.ForeColor = [System.Drawing.Color]::LightGray
$chkIPv6.Checked = $false
$syncDnsControls = ({
$selName    = [string]$comboDNS.SelectedItem
$isStatic   = ($selName -ne "Default (DHCP)")
$cfg        = if ($dnsCatalogRef.Contains($selName)) { $dnsCatalogRef[$selName] } else { $null }
$supportsV6 = ($null -ne $cfg -and @($cfg.IPv6).Count -gt 0)
$chkDoH.Enabled  = $isStatic
$chkIPv6.Enabled = ($isStatic -and $supportsV6)
if (-not $supportsV6) { $chkIPv6.Checked = $false }
}.GetNewClosure())
$comboDNS.Add_SelectedIndexChanged({
& $syncDnsControls
$dnsUiState.LastPreview = [string]$comboDNS.SelectedItem
Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
}.GetNewClosure())
$comboDNS.Add_DropDownClosed({
$dnsUiState.LastPreview = [string]$comboDNS.SelectedItem
Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
}.GetNewClosure())
$comboDNS.Add_MouseEnter({
Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
}.GetNewClosure())
$comboDNS.Add_MouseLeave({
if (-not $comboDNS.DroppedDown) { Restore-Log }
}.GetNewClosure())
$btnApplyDNS = New-UltixButton -Parent $tabSec -X 285 -Y 247 -Width 100 -Height 28 -RGB @(45, 85, 125) `
-Text "Apply DNS" `
-OnClick ({
Set-CustomDNS -Provider ([string]$comboDNS.SelectedItem) -EnableDoH $chkDoH.Checked -EnableIPv6 $chkIPv6.Checked -ControlsToDisable $allTabButtons.ToArray()
}.GetNewClosure())
$btnApplyDNS.Add_MouseEnter({
Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
}.GetNewClosure())
$global:lblCurrentDNS = New-Object System.Windows.Forms.Label
$global:lblCurrentDNS.Text = "Current DNS: Reading from active route..."
$global:lblCurrentDNS.UseMnemonic = $false
$global:lblCurrentDNS.Location = New-Object System.Drawing.Point(15, 305)
$global:lblCurrentDNS.Size = New-Object System.Drawing.Size(370, 34)
$global:lblCurrentDNS.Font = $dnsLabelFont
$global:lblCurrentDNS.ForeColor = [System.Drawing.Color]::LightSkyBlue
$global:lblCurrentDNS.Add_MouseEnter({
if (-not [string]::IsNullOrWhiteSpace($this.AccessibleDescription)) {
Show-Description $this.AccessibleDescription
}
})
$global:lblCurrentDNS.Add_MouseLeave({ Restore-Log })
$lblClassic = New-Object System.Windows.Forms.Label
$lblClassic.Text = "Classic Win32 Control & Admin Applets"
$lblClassic.AccessibleName = "SectionHeader"
$lblClassic.UseMnemonic = $false
$lblClassic.Location = New-Object System.Drawing.Point(15, 345)
$lblClassic.Size = New-Object System.Drawing.Size(370, 20)
$lblClassic.ForeColor = [System.Drawing.Color]::DarkGray
$lblClassic.Font = Get-UltixFont -Role "SectionHeader"
$btnNetCpl = New-UltixButton -Parent $tabSec -X 15 -Y 370 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Network Adapters (ncpa)" `
-Description "Direct launch of the classic Win32 Network Connections applet (ncpa.cpl)." `
-OnClick { Start-ClassicNet }
$btnSndCpl = New-UltixButton -Parent $tabSec -X 205 -Y 370 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Sound Devices (mmsys)" `
-Description "Direct launch of playback/recording devices and sample rate properties (mmsys.cpl)." `
-OnClick { Start-ClassicSound }
$btnAppCpl = New-UltixButton -Parent $tabSec -X 15 -Y 420 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Programs & Features" `
-Description "Direct launch of the classic Win32 MSI/InstallShield software uninstaller (appwiz.cpl)." `
-OnClick { Start-ClassicApps }
$btnPrnCpl = New-UltixButton -Parent $tabSec -X 205 -Y 420 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Devices and Printers" `
-Description "Bypasses Windows 11 Settings redirect to open the raw Win32 Devices and Printers shell folder." `
-OnClick { Start-ClassicPrinters }
$btnSysCpl = New-UltixButton -Parent $tabSec -X 15 -Y 470 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "System Properties (Env)" `
-Description "Opens Advanced System Properties (Pagefile, Performance Flags, and Environment Variables)." `
-OnClick { Start-ClassicSysProp }
$btnPwrCpl = New-UltixButton -Parent $tabSec -X 205 -Y 470 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Power Plans (powercfg)" `
-Description "Opens the classic Power Options applet to inspect unhidden CPPC parameters." `
-OnClick { Start-ClassicPower }
$btnGpoCpl = New-UltixButton -Parent $tabSec -X 15 -Y 520 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Group Policy / RegEdit" `
-Description "Opens Local Group Policy Editor (gpedit.msc) or falls back to Registry Editor (regedit.exe) on Home SKUs." `
-OnClick { Start-ClassicGpoOrReg }
$btnMgmtCpl = New-UltixButton -Parent $tabSec -X 205 -Y 520 -Width 180 -Height 40 -RGB @(55, 58, 64) `
-Text "Computer Mgmt (MSC)" `
-Description "Opens Computer Management (compmgmt.msc) for Disk Management, Local Users, Event Viewer, and Device Manager." `
-OnClick { Start-ClassicCompMgmt }
foreach ($row in @($rowPrivacy, $rowBoot, $rowUsbGuard)) {
$allTabButtons.AddRange($row.Controls)
}
$allTabButtons.AddRange([System.Windows.Forms.Control[]]@(
$btnRegSRP, $btnAddSRP, $btnClrSRP, $btnAudSRP,
$comboDNS, $chkDoH, $chkIPv6, $btnApplyDNS,
$btnNetCpl, $btnSndCpl, $btnAppCpl, $btnPrnCpl, $btnSysCpl, $btnPwrCpl, $btnGpoCpl, $btnMgmtCpl
))
$tabSec.Controls.AddRange(@(
$lblDNS, $comboDNS, $chkDoH, $chkIPv6, $global:lblCurrentDNS, $lblClassic
))
$TabControl.Controls.Add($tabSec)
}
function Confirm-Z6Operation {
param(
[Parameter(Mandatory=$true)][string]$Title,
[Parameter(Mandatory=$true)][string]$Message,
[System.Windows.Forms.MessageBoxIcon]$Icon = [System.Windows.Forms.MessageBoxIcon]::Question
)
$ans = if ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired) {
[System.Windows.Forms.MessageBox]::Show($global:form, $Message, "WinUltix - $Title", [System.Windows.Forms.MessageBoxButtons]::YesNo, $Icon)
} else {
[System.Windows.Forms.MessageBox]::Show($Message, "WinUltix - $Title", [System.Windows.Forms.MessageBoxButtons]::YesNo, $Icon)
}
return ($ans -eq [System.Windows.Forms.DialogResult]::Yes)
}
function Start-ExternalConsoleAsync {
param(
[Parameter(Mandatory=$true)][string]$Title,
[Parameter(Mandatory=$true)][string]$CommandChain,
[AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @()
)
$validControls = @($ControlsToDisable | Where-Object { $null -ne $_ })
Write-GUI " -> Launching external maintenance console: $Title..."
Update-Progress 20
Invoke-AsyncTask -ControlsToDisable $validControls -ScriptBlock {
param($CmdTitle, $CmdChain)
$cbsRebootKey      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
$hadRebootBefore   = Test-Path -LiteralPath $cbsRebootKey
$safeTitle         = $CmdTitle -replace '["&|<>^]', ''
$fullArgs          = "/v:on /c `"title $safeTitle & color 0A & set WUX_ERR=0 & set WUX_REBOOT=0 & $CmdChain & if !WUX_ERR! EQU 0 (if !WUX_REBOOT! EQU 1 (set WUX_ERR=3010) else (if !ERRORLEVEL! NEQ 0 set WUX_ERR=!ERRORLEVEL!)) & echo. & if !WUX_REBOOT! EQU 1 (echo [!] Servicing flagged Reboot Required [3010].) & echo Operation finished (Exit Code: !WUX_ERR!). Press any key to close... & pause >nul & exit /b !WUX_ERR!`""
Write-UltixExpertCommand -CommandText "cmd.exe $fullArgs" -Module "Z6_Integrity"
$exitCode = -1
$proc = Start-Process -FilePath "cmd.exe" -ArgumentList $fullArgs -PassThru -ErrorAction Stop
try {
$proc.WaitForExit()
$exitCode = $proc.ExitCode
} finally {
$proc.Dispose()
}
$rebootLatched = ($exitCode -eq 3010) -or (-not $hadRebootBefore -and (Test-Path -LiteralPath $cbsRebootKey))
Write-UltixExpertResult -OutputText "External maintenance console [$CmdTitle] closed (RebootPending=$rebootLatched)" -ExitCode $exitCode -Module "Z6_Integrity"
return [PSCustomObject]@{
Title          = $CmdTitle
ExitCode       = $exitCode
RebootRequired = $rebootLatched
}
} -Arguments @($Title, $CommandChain) -OnComplete ({
param($res)
Update-Progress 0
if ($null -ne $res) {
$code = [int]$res.ExitCode
if ($res.RebootRequired) {
Set-UltixRebootRequired -Reason "Servicing/DISM"
}
if ($code -eq 0) {
Write-GUI " -> [$($res.Title)] completed successfully (Exit Code: 0).`n"
} elseif ($code -eq 3010) {
Write-GUI " -> [$($res.Title)] completed (Exit Code: 3010 - Reboot Required to finalize changes).`n"
} else {
$hexCode = "0x{0:X8}" -f $code
$rbNote  = if ($res.RebootRequired) { " | Reboot Required flag was also latched by CBS/DISM." } else { "" }
Write-GUI " -> [!] [$($res.Title)] finished with non-zero Exit Code: $code ($hexCode).$rbNote`n"
}
}
}.GetNewClosure())
}
function Get-WinSxSState {
if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName               = "dism.exe"
$psi.Arguments              = "/Online /Cleanup-Image /AnalyzeComponentStore /English"
$psi.UseShellExecute        = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError  = $true
$psi.RedirectStandardInput  = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
$psi.CreateNoWindow         = $true
$sbOutput       = [System.Text.StringBuilder]::new()
$dismStderr     = ""
$exitCode       = -1
$proc           = $null
$stderrTask     = $null
$loggedFinalize = $false
$hasTableEnd    = $false
$launchError    = ""
Write-UltixExpertCommand -CommandText "dism.exe /Online /Cleanup-Image /AnalyzeComponentStore /English" -Module "Z6_Integrity"
try {
$proc = [System.Diagnostics.Process]::Start($psi)
if ($null -ne $proc) {
try { $proc.StandardInput.Close() } catch { }
$stderrTask = $proc.StandardError.ReadToEndAsync()
$charBuf  = New-Object char[] 1024
$readTask = $proc.StandardOutput.ReadAsync($charBuf, 0, $charBuf.Length)
$idleTicksAfterTable = 0
while ($true) {
if ($readTask.Wait(250)) {
$charsRead = $readTask.Result
if ($charsRead -le 0) { break }
$chunk = [string]::new($charBuf, 0, $charsRead)
[void]$sbOutput.Append($chunk)
$pctMatches = [regex]::Matches($chunk, '(\d{1,3})\.\d+%')
if ($pctMatches.Count -gt 0) {
$lastPct = [int]$pctMatches[$pctMatches.Count - 1].Groups[1].Value
if ($null -ne $UltixSync) {
$UltixSync.Progress = [math]::Max(5, [math]::Min(99, $lastPct))
if ($lastPct -ge 100 -and -not $loggedFinalize) {
$loggedFinalize = $true
$UltixSync.Logs.Enqueue("  [*] 100% scan reached - waiting for CBS (TiWorker) to finalize WinSxS size table...")
}
}
}
$readTask = $proc.StandardOutput.ReadAsync($charBuf, 0, $charBuf.Length)
$idleTicksAfterTable = 0
} else {
$curText = $sbOutput.ToString()
$hasTableEnd = (
$curText -match '(?s)\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}.*?:\s*\d+\s*\r?\n[^\r\n:]+:\s*\S+' -or
$curText -match '(?im)Recommended.*?:\s*\S+'
)
if ($proc.HasExited) {
$idleTicksAfterTable++
if ($idleTicksAfterTable -ge 2) { break }
} elseif ($hasTableEnd) {
$idleTicksAfterTable++
if ($idleTicksAfterTable -ge 6) { break }
}
}
}
[void]$proc.WaitForExit(3000)
if ($proc.HasExited) {
$exitCode = $proc.ExitCode
} elseif ($hasTableEnd) {
$exitCode = 0
} else {
$exitCode = -1
}
if ($null -ne $stderrTask -and $stderrTask.Wait(1000)) {
$dismStderr = ($stderrTask.Result -replace '\x00', '').Trim()
}
}
} catch {
$launchError = $_.Exception.Message
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue(" [!] DISM component store analysis failed: $launchError")
}
} finally {
if ($null -ne $proc) { $proc.Dispose() }
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
$dismOutput = $sbOutput.ToString()
$errorMessage = ""
if ($exitCode -ne 0) {
if (-not [string]::IsNullOrWhiteSpace($dismStderr)) {
$errorMessage = ($dismStderr -replace '\s+', ' ').Trim()
} elseif ($dismOutput -match '(?im)(Error:\s*[^\r\n]+(?:\r?\n[^\r\n]+)?)') {
$errorMessage = ($matches[1] -replace '\s+', ' ').Trim()
} elseif (-not [string]::IsNullOrWhiteSpace($launchError)) {
$errorMessage = $launchError
} else {
$errorMessage = ($dismOutput -replace '\s+', ' ').Trim()
}
if ($errorMessage.Length -gt 220) { $errorMessage = $errorMessage.Substring(0, 217) + "..." }
}
$sizeMatches = @([regex]::Matches($dismOutput, '(?im):\s*([\d\.,]+\s*(?:[TGMK]B|Bytes))\b'))
$actualSize  = if ($exitCode -ne 0) {
"Unavailable (DISM Error)"
} elseif ($sizeMatches.Count -ge 2) {
$sizeMatches[1].Groups[1].Value.Trim()
} elseif ($sizeMatches.Count -eq 1) {
$sizeMatches[0].Groups[1].Value.Trim()
} else {
"Unknown"
}
$reclaimableCount = 0
if ($exitCode -eq 0 -and $dismOutput -match '(?s)\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\s*\r?\n[^\r\n:]+:\s*(\d+)\b') {
$reclaimableCount = [int]$matches[1]
}
$recommended = ($exitCode -eq 0) -and (
$reclaimableCount -gt 0 -or
($dismOutput -match "(?im)Recommended.*?:\s*(Yes|True|1)\b")
)
$rebootPending = Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
if ($exitCode -eq 0) {
Write-UltixExpertResult -OutputText "Actual Size: $actualSize | Reclaimable Packages: $reclaimableCount | Cleanup Recommended: $recommended" -ExitCode 0 -Module "Z6_Integrity"
} else {
Write-UltixExpertResult -OutputText "DISM AnalyzeComponentStore failed: $errorMessage" -ExitCode $exitCode -Module "Z6_Integrity"
}
return [PSCustomObject]@{
UIDisplayName = "WinSxS Payload (Actual Size: $actualSize)"
IsDetected    = $recommended
ActionData    = $actualSize
RebootPending = $rebootPending
ExitCode      = $exitCode
ErrorMessage  = $errorMessage
}
}
function Optimize-WinSXS {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
$rebootPending = Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
$msg = "This operation runs 'DISM /StartComponentCleanup /ResetBase' in an external console:`n`n" +
"  - Permanently deletes superseded Windows Update backup layers (cannot be uninstalled afterward).`n" +
"  - Causes heavy disk/CPU I/O and typically takes 5 to 20 minutes.`n"
if ($rebootPending) {
$msg += "`n[!] WARNING: A pending CBS servicing reboot was detected. Running /ResetBase before rebooting may fail with error 0x800f0806.`n"
}
$msg += "`nDo you want to proceed?"
if (-not (Confirm-Z6Operation -Title "WinSxS ResetBase" -Message $msg -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning))) {
Write-GUI " -> WinSxS ResetBase cancelled by user.`n"
return
}
$cmd = "echo Aggressive WinSxS compression in progress [ResetBase]... & dism /online /cleanup-image /startcomponentcleanup /resetbase & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 set WUX_ERR=!STEP_EC!)"
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
Start-ExternalConsoleAsync -Title "WinUltix - WinSxS ResetBase" -CommandChain $cmd -ControlsToDisable $ControlsToDisable
}
function Invoke-SystemHealthAudit {
param([AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @())
Write-GUI "--- AUDIT: OS Image, CBS & NTFS Volume Health (Background Thread) ---"
Update-Progress 15
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
$UltixSync.Progress = 35
$dismExit = Invoke-UltixExe -FilePath "dism.exe" -Arguments @("/Online", "/Cleanup-Image", "/CheckHealth", "/English") -Module "Z6_Integrity"
$cbsKey     = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing"
$cbsProps   = Get-ItemProperty -LiteralPath $cbsKey -Name "CorruptionFlags", "StoreCorrupt", "UnavailableRepairCount" -ErrorAction SilentlyContinue
$hasRegCorr = ($null -ne $cbsProps) -and (
($null -ne $cbsProps.CorruptionFlags -and $cbsProps.CorruptionFlags -ne 0) -or
($null -ne $cbsProps.StoreCorrupt -and $cbsProps.StoreCorrupt -ne 0) -or
($null -ne $cbsProps.UnavailableRepairCount -and $cbsProps.UnavailableRepairCount -gt 0)
)
$isHealthy = ($dismExit -eq 0 -and -not $hasRegCorr)
$UltixSync.Progress = 70
$sysDrive  = $env:SystemDrive.TrimEnd('\')
$dirtyCode = -1
try {
$dirtyCode = Invoke-UltixStep -Command "[WinUltix.NativeMethods]::IsVolumeDirty('$sysDrive') (FSCTL_IS_VOLUME_DIRTY)" -Action {
$dc = [WinUltix.NativeMethods]::IsVolumeDirty($sysDrive)
if ($dc -lt 0) {
throw "CreateFileW/DeviceIoControl failed (returned -1)"
}
return $dc
} -Module "Z6_Integrity"
} catch {
$dirtyCode = -1
}
$isDirty = ($dirtyCode -eq 1)
$UltixSync.Progress = 90
$cbsReboot = Test-Path -LiteralPath "$cbsKey\RebootPending"
$sfcPend   = Test-Path -LiteralPath "$cbsKey\PackagesPending"
$UltixSync.Progress = 100
return [PSCustomObject]@{
ImageHealthy  = $isHealthy
DismExitCode  = [int]$dismExit
NtfsDirty     = $isDirty
NtfsDirtyCode = [int]$dirtyCode
DriveName     = $sysDrive
CbsReboot     = $cbsReboot
SfcPending    = $sfcPend
}
} -OnComplete ({
param($res)
Update-Progress 0
if ($null -ne $res) {
if ($res.ImageHealthy) {
Write-GUI "  [OK] DISM CheckHealth: No component store corruption detected (CBS Store Clean)."
} else {
$dHex = "0x{0:X8}" -f ([int]$res.DismExitCode)
Write-GUI "  [!] WARNING: DISM/CBS flagged store corruption or query error (DISM Exit: $($res.DismExitCode) / $dHex)! Run 'Scan System' repair."
}
if ($res.NtfsDirtyCode -eq 0) {
Write-GUI "  [OK] NTFS Volume ($($res.DriveName)): Clean (VolumeDirty = False)."
} elseif ($res.NtfsDirtyCode -eq 1) {
Write-GUI "  [!] WARNING: NTFS Volume ($($res.DriveName)) has Dirty Bit set! Run 'Scan System' repair."
} else {
Write-GUI "  [!] Could not query NTFS dirty bit on $($res.DriveName) (FSCTL_IS_VOLUME_DIRTY returned -1)."
}
if ($res.CbsReboot -or $res.SfcPending) {
Write-GUI "  [!] CBS Servicing Status: Pending reboot / package repair detected.`n"
} else {
Write-GUI "  [OK] CBS Servicing Queue: Clean (Zero pending repairs).`n"
}
}
}.GetNewClosure())
}
function Repair-SystemIntegrity {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
$sysDrive = $env:SystemDrive.TrimEnd('\')
$msg = "This operation will open an external maintenance console and execute:`n`n" +
"  1. Online CheckDisk Scan (chkdsk $sysDrive /scan)`n" +
"  2. DISM Image Repair (DISM /Online /Cleanup-Image /RestoreHealth)`n" +
"  3. System File Checker (sfc /scannow)`n`n" +
"Full verification typically takes 5 to 15 minutes. Do you want to proceed?"
if (-not (Confirm-Z6Operation -Title "System Integrity Repair" -Message $msg)) {
Write-GUI " -> System Integrity Repair cancelled by user.`n"
return
}
$cmd = "echo [1/3] Running Online CheckDisk Scan... & chkdsk $sysDrive /scan & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 1 [ChkDisk] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!)) & echo. & echo [2/3] Running DISM RestoreHealth... & dism /online /cleanup-image /restorehealth & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 2 [DISM] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!)) & echo. & echo [3/3] Running SFC Scan... & sfc /scannow & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 3 [SFC] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!))"
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
Start-ExternalConsoleAsync -Title "WinUltix - System Integrity Repair" -CommandChain $cmd -ControlsToDisable $ControlsToDisable
}
function Clear-NetworkStack {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
$msg = "This operation will flush DNS/ARP caches, reset WinHTTP proxy, reset the Winsock catalog, and reset the TCP/IPv4 & IPv6 stack.`n`n" +
"  - Active downloads, VPN tunnels, and remote sessions may drop immediately.`n" +
"  - A system reboot is recommended afterward to finalize Winsock changes.`n`n" +
"Do you want to proceed?"
if (-not (Confirm-Z6Operation -Title "Refresh Network Stack" -Message $msg -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning))) {
Write-GUI " -> Network Stack refresh cancelled by user.`n"
return
}
Write-GUI " -> Initiating Full Network Stack Refresh (Background Thread)..."
Update-Progress 10
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
try {
$failedSteps     = [System.Collections.Generic.List[string]]::new()
$rebootTriggered = $false
$UltixSync.Progress = 25
$UltixSync.Logs.Enqueue(" -> [1/4] Flushing DNS Resolver Cache (ipconfig /flushdns)...")
$ecDns = Invoke-UltixExe -FilePath "ipconfig.exe" -Arguments @("/flushdns") -Module "Z6_Integrity"
if ($ecDns -ne 0) {
$failedSteps.Add("ipconfig /flushdns (Exit $ecDns)")
$UltixSync.Logs.Enqueue("    [!] ipconfig /flushdns failed (Exit Code: $ecDns).")
}
$UltixSync.Progress = 50
$UltixSync.Logs.Enqueue(" -> [2/4] Clearing ARP routing tables & resetting WinHTTP proxy...")
$ecArp = Invoke-UltixExe -FilePath "arp.exe" -Arguments @("-d", "*") -Module "Z6_Integrity"
if ($ecArp -ne 0) {
$failedSteps.Add("arp -d * (Exit $ecArp)")
$UltixSync.Logs.Enqueue("    [!] arp -d * returned non-zero Exit Code: $ecArp.")
}
$ecProxy = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winhttp", "reset", "proxy") -Module "Z6_Integrity"
if ($ecProxy -ne 0) {
$failedSteps.Add("netsh winhttp reset proxy (Exit $ecProxy)")
$UltixSync.Logs.Enqueue("    [!] netsh winhttp reset proxy failed (Exit Code: $ecProxy).")
}
$UltixSync.Progress = 75
$UltixSync.Logs.Enqueue(" -> [3/4] Resetting Winsock Catalog (netsh winsock reset)...")
$ecWinsock = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winsock", "reset") -Module "Z6_Integrity"
if ($ecWinsock -eq 0) {
Set-UltixRebootRequired -Reason "Winsock"
$rebootTriggered = $true
} else {
$failedSteps.Add("netsh winsock reset (Exit $ecWinsock)")
$UltixSync.Logs.Enqueue("    [!] netsh winsock reset failed (Exit Code: $ecWinsock).")
}
$UltixSync.Progress = 95
$UltixSync.Logs.Enqueue(" -> [4/4] Resetting TCP/IPv4 & IPv6 Stack (netsh int ip/ipv6 reset)...")
$ecIp4 = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("int", "ip", "reset") -Module "Z6_Integrity"
if ($ecIp4 -ne 0) {
$failedSteps.Add("netsh int ip reset (Exit $ecIp4)")
$UltixSync.Logs.Enqueue("    [!] netsh int ip reset failed (Exit Code: $ecIp4).")
}
$ecIp6 = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("int", "ipv6", "reset") -Module "Z6_Integrity"
if ($ecIp6 -ne 0) {
$failedSteps.Add("netsh int ipv6 reset (Exit $ecIp6)")
$UltixSync.Logs.Enqueue("    [!] netsh int ipv6 reset failed (Exit Code: $ecIp6).")
}
if (-not $rebootTriggered -and ($ecIp4 -eq 0 -or $ecIp6 -eq 0)) {
Set-UltixRebootRequired -Reason "TCP/IP Stack"
$rebootTriggered = $true
}
$UltixSync.Progress = 100
if ($failedSteps.Count -eq 0) {
$UltixSync.Logs.Enqueue(" -> [OK] Network stack refreshed (6/6 commands succeeded; reboot recommended to finalize Winsock/TCP-IP reset).")
} elseif ($failedSteps.Count -lt 6) {
$rbNote = if ($rebootTriggered) { " Reboot recommended to finalize succeeded stack resets." } else { "" }
$UltixSync.Logs.Enqueue(" -> [!] Network stack refresh completed with $($failedSteps.Count)/6 error(s): $($failedSteps -join ', ').$rbNote")
} else {
$UltixSync.Logs.Enqueue(" -> [ERROR] Network stack refresh failed (all 6 commands returned non-zero exit codes).")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] Network stack refresh failed: $($_.Exception.Message)")
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Repair-PrintSubsystem {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
Write-GUI " -> Initiating Print Subsystem First-Aid (Background Thread)..."
Update-Progress 10
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
try {
$errCount = 0
$UltixSync.Progress = 20
$spoolReg = "HKLM:\SYSTEM\CurrentControlSet\Services\Spooler"
$curStart = (Get-ItemProperty -LiteralPath $spoolReg -Name "Start" -ErrorAction SilentlyContinue).Start
if ($curStart -eq 4) {
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
Set-ProtectedServiceStart -ServiceName "Spooler" -StartValue 2 -Module "Z6_Integrity"
$UltixSync.Logs.Enqueue(" -> Re-enabled Print Spooler service (Was locked to Disabled by Gaming Profile).")
}
$spoolStopped = Stop-UltixService -ServiceName "Spooler" -Module "Z6_Integrity" -PassThru
$spoolKill    = Stop-UltixProcess -Name "spoolsv" -Module "Z6_Integrity" -PassThru
if (-not $spoolStopped -and -not $spoolKill.AllTerminated) {
$errCount++
$UltixSync.Logs.Enqueue(" -> [!] Print Spooler / spoolsv.exe could not be fully stopped (queue files may remain locked).")
} elseif ($spoolKill.Killed -gt 0) {
$UltixSync.Logs.Enqueue(" -> Terminated $($spoolKill.Killed) locked spoolsv.exe process(es).")
} else {
$UltixSync.Logs.Enqueue(" -> Stopped Print Spooler service.")
}
Start-Sleep -Milliseconds 800
$UltixSync.Progress = 50
$spoolPath = "$env:windir\System32\spool\PRINTERS"
if (Test-Path -LiteralPath $spoolPath) {
$queueState = @{ Purged = 0; Locked = [System.Collections.Generic.List[string]]::new() }
try {
[void](Invoke-UltixStep -Command "Remove-Item '$spoolPath\*.SHD,*.SPL,*.TMP' -Force" -Action {
foreach ($f in @(Get-ChildItem -Path "$spoolPath\*" -Include "*.SHD", "*.SPL", "*.TMP" -File -Force -ErrorAction SilentlyContinue)) {
try {
$f.Attributes = 'Normal'
Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
$queueState.Purged++
} catch {
$queueState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
}
}
if ($queueState.Locked.Count -gt 0) {
throw "Purged $($queueState.Purged) file(s), but $($queueState.Locked.Count) locked: $(($queueState.Locked | Select-Object -First 4) -join '; ')"
}
return "Purged $($queueState.Purged) orphaned print queue file(s)"
} -SuccessOutput "Purged orphaned print queue files" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue(" -> Purged $($queueState.Purged) orphaned .SHD/.SPL/.TMP print queue file(s).")
} catch {
$errCount++
$UltixSync.Logs.Enqueue(" -> [!] Print queue cleanup partial/failed: $($_.Exception.Message)")
}
}
$UltixSync.Progress = 80
$printWorkflow = @(Get-Service -Name "PrintWorkflowUserSvc_*" -ErrorAction SilentlyContinue)
if ($printWorkflow.Count -gt 0) {
$wfNames = [System.Collections.Generic.List[string]]::new()
try {
foreach ($wfSvc in $printWorkflow) {
if ($null -ne $wfSvc -and $wfSvc.Status -ne 'Stopped') { $wfNames.Add($wfSvc.Name) }
}
} finally {
foreach ($wfSvc in $printWorkflow) {
if ($null -ne $wfSvc) { $wfSvc.Dispose() }
}
}
if ($wfNames.Count -gt 0) {
$wfStopped = Stop-UltixService -ServiceName "PrintWorkflowUserSvc" -IncludePerUserInstances -Module "Z6_Integrity" -PassThru
if (-not $wfStopped) {
$errCount++
$UltixSync.Logs.Enqueue("    [!] One or more PrintWorkflowUserSvc instances could not be stopped cleanly.")
}
$wfStarted = 0
foreach ($wfName in $wfNames) {
try {
[void](Invoke-UltixStep -Command "Start-Service -Name '$wfName'" -Action {
Start-Service -Name $wfName -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "Started $wfName" -Module "Z6_Integrity")
$wfStarted++
} catch {
$errCount++
$UltixSync.Logs.Enqueue("    [!] Failed to restart ${wfName}: $($_.Exception.Message)")
}
}
if ($wfStarted -eq $wfNames.Count) {
$UltixSync.Logs.Enqueue(" -> Restarted $wfStarted active PrintWorkflowUserSvc instance(s).")
} else {
$UltixSync.Logs.Enqueue(" -> [!] Restarted $wfStarted/$($wfNames.Count) active PrintWorkflowUserSvc instance(s).")
}
}
}
[void](Invoke-UltixStep -Command "Start-Service -Name 'Spooler'" -Action {
Start-Service -Name "Spooler" -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "Print Spooler service started" -Module "Z6_Integrity")
$UltixSync.Progress = 100
if ($errCount -eq 0) {
$UltixSync.Logs.Enqueue(" -> [OK] Print Spooler service is back online.")
} else {
$UltixSync.Logs.Enqueue(" -> [!] Print Spooler is back online, but $errCount warning(s)/error(s) occurred during reset (see log above).")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] Failed to reset print subsystem: $($_.Exception.Message)")
try {
[void](Invoke-UltixStep -Command "Start-Service -Name 'Spooler' (Recovery)" -Action {
Start-Service -Name "Spooler" -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "Recovered Print Spooler service" -Module "Z6_Integrity")
} catch {
$UltixSync.Logs.Enqueue(" [!] Spooler recovery start also failed: $($_.Exception.Message)")
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Repair-WindowsUpdateSubsystem {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
$msg = "This operation will stop Windows Update / BITS / CryptSvc services, purge pending BITS queues (qmgr*.dat), clear Catroot2 & SoftwareDistribution\DataStore (update history), and re-register 21 core COM DLLs.`n`n" +
"Do you want to proceed?"
if (-not (Confirm-Z6Operation -Title "Reset Windows Update & CryptSvc" -Message $msg)) {
Write-GUI " -> Windows Update subsystem reset cancelled by user.`n"
return
}
Write-GUI " -> Initiating Windows Update & Cryptographic First-Aid (Background Thread)..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$wuServices    = @("dosvc", "bits", "wuauserv", "cryptSvc", "msiserver")
$unstoppedSvcs = [System.Collections.Generic.List[string]]::new()
$regFailList   = [System.Collections.Generic.List[string]]::new()
$stageErrors   = 0
try {
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
$UltixSync.Progress = 15
$UltixSync.Logs.Enqueue(" -> [1/5] Stopping wuauserv, cryptSvc, bits, dosvc, and msiserver...")
foreach ($svc in $wuServices) {
$stopped = Stop-UltixService -ServiceName $svc -Module "Z6_Integrity" -PassThru
if (-not $stopped) {
$unstoppedSvcs.Add($svc)
$UltixSync.Logs.Enqueue("    [!] Service '$svc' did not reach Stopped state (cache files may remain locked).")
}
}
Start-Sleep -Milliseconds 500
$UltixSync.Progress = 35
$bitsPaths = @(
"$env:ProgramData\Microsoft\Network\Downloader",
"$env:ALLUSERSPROFILE\Application Data\Microsoft\Network\Downloader"
) | Select-Object -Unique
$qmgrState = @{ Purged = 0; Locked = [System.Collections.Generic.List[string]]::new() }
try {
[void](Invoke-UltixStep -Command "Remove-Item '$env:ProgramData\Microsoft\Network\Downloader\qmgr*' -Force" -Action {
foreach ($bPath in $bitsPaths) {
if (Test-Path -LiteralPath $bPath) {
foreach ($f in @(Get-ChildItem -Path "$bPath\qmgr*" -File -Force -ErrorAction SilentlyContinue)) {
try {
$f.Attributes = 'Normal'
Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
$qmgrState.Purged++
} catch {
$qmgrState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
}
}
}
}
if ($qmgrState.Locked.Count -gt 0) {
throw "Purged $($qmgrState.Purged) file(s), but $($qmgrState.Locked.Count) locked: $(($qmgrState.Locked | Select-Object -First 4) -join '; ')"
}
return "Purged $($qmgrState.Purged) BITS transfer queue file(s)"
} -SuccessOutput "Purged BITS transfer queue files" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue(" -> [2/5] Purged $($qmgrState.Purged) corrupted BITS transfer queue file(s) (qmgr*.dat).")
} catch {
$stageErrors++
$UltixSync.Logs.Enqueue(" -> [2/5] [!] BITS queue cleanup partial/failed: $($_.Exception.Message)")
}
$UltixSync.Progress = 55
$catroot2  = "$env:windir\System32\catroot2"
$dataStore = "$env:windir\SoftwareDistribution\DataStore"
$cacheState = @{ Removed = 0; Locked = [System.Collections.Generic.List[string]]::new() }
try {
[void](Invoke-UltixStep -Command "Remove-Item '$catroot2\*', '$dataStore\*' -Recurse -Force" -Action {
foreach ($targetDir in @($catroot2, $dataStore)) {
if (Test-Path -LiteralPath $targetDir) {
$dirTag = Split-Path -Path $targetDir -Leaf
foreach ($entry in @(Get-ChildItem -LiteralPath $targetDir -Force -ErrorAction Stop)) {
try {
if (-not $entry.PSIsContainer) { $entry.Attributes = 'Normal' }
Remove-Item -LiteralPath $entry.FullName -Recurse -Force -ErrorAction Stop
$cacheState.Removed++
} catch {
$cacheState.Locked.Add("$dirTag\$($entry.Name) ($($_.Exception.Message))")
}
}
}
}
if ($cacheState.Locked.Count -gt 0) {
throw "Removed $($cacheState.Removed) object(s), but $($cacheState.Locked.Count) locked/failed: $(($cacheState.Locked | Select-Object -First 4) -join '; ')"
}
return "Flushed $($cacheState.Removed) item(s) across Catroot2 and DataStore"
} -SuccessOutput "Flushed Catroot2 catalog cache and WU DataStore" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue(" -> [3/5] Flushed Catroot2 cryptographic catalog cache and WU DataStore ($($cacheState.Removed) object(s)).")
} catch {
$stageErrors++
$UltixSync.Logs.Enqueue(" -> [3/5] [!] Catroot2/DataStore flush partial/failed: $($_.Exception.Message)")
}
$UltixSync.Progress = 75
$modernDlls = @(
"atl.dll", "urlmon.dll", "jscript.dll", "vbscript.dll", "scrrun.dll",
"msxml3.dll", "msxml6.dll", "actxprxy.dll", "softpub.dll", "wintrust.dll",
"dssenh.dll", "rsaenh.dll", "cryptdlg.dll", "oleaut32.dll", "ole32.dll",
"shell32.dll", "wuapi.dll", "wuaueng.dll", "wups.dll", "wups2.dll", "qmgr.dll"
)
$regOkCount   = 0
$regSkipCount = 0
foreach ($dll in $modernDlls) {
$dllFull = "$env:windir\System32\$dll"
if ([System.IO.File]::Exists($dllFull)) {
$ecReg = Invoke-UltixExe -FilePath "regsvr32.exe" -Arguments @("/s", $dllFull) -Module "Z6_Integrity"
if ($ecReg -eq 0) {
$regOkCount++
} elseif ($ecReg -eq 4) {
$regSkipCount++
} else {
$regFailList.Add("$dll (Exit $ecReg)")
}
}
}
$regApplicable = $regOkCount + $regFailList.Count
$skipNote      = if ($regSkipCount -gt 0) { " ($regSkipCount N/A on this OS build)" } else { "" }
if ($regFailList.Count -eq 0) {
$UltixSync.Logs.Enqueue(" -> [4/5] Re-registered $regOkCount/$regApplicable self-registering Cryptographic & WU COM DLL(s)$skipNote.")
} else {
$UltixSync.Logs.Enqueue(" -> [4/5] [!] Re-registered $regOkCount/$regApplicable COM DLL(s)$skipNote; $($regFailList.Count) failed: $($regFailList -join ', ').")
}
} catch {
$stageErrors++
$UltixSync.Logs.Enqueue(" [!] Error during Windows Update subsystem repair: $($_.Exception.Message)")
} finally {
$UltixSync.Progress = 95
$svcDefaults   = [ordered]@{ "cryptSvc" = 2; "bits" = 3; "wuauserv" = 3; "dosvc" = 2; "msiserver" = 3 }
$restoreErrors = [System.Collections.Generic.List[string]]::new()
foreach ($svc in $svcDefaults.Keys) {
try {
$sPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
if (-not (Test-Path -LiteralPath $sPath)) { continue }
$curSt     = (Get-ItemProperty -LiteralPath $sPath -Name "Start" -ErrorAction SilentlyContinue).Start
$wasLocked = ($curSt -eq 4)
$targetSt  = if ($null -eq $curSt -or $wasLocked) { $svcDefaults[$svc] } else { [int]$curSt }
$startNow  = ($svc -in @("cryptSvc", "bits", "wuauserv", "dosvc"))
Set-ProtectedServiceStart -ServiceName $svc -StartValue $targetSt -StartService:$startNow -Module "Z6_Integrity"
if ($wasLocked -and $svc -eq "dosvc") {
Set-UltixRebootRequired -Reason "Services (TI)"
$UltixSync.Logs.Enqueue("    [*] Unlocked TI-protected DoSvc from Start=4 -> $targetSt (Reboot recommended to finalize SCM state).")
}
if ($startNow) {
$scObj = $null
try {
$scObj = Get-Service -Name $svc -ErrorAction Stop
for ($waitIdx = 0; $waitIdx -lt 5 -and $scObj.Status -eq 'StartPending'; $waitIdx++) {
Start-Sleep -Milliseconds 300
$scObj.Refresh()
}
if ($scObj.Status -ne 'Running') {
$restoreErrors.Add("$svc (Status: $($scObj.Status))")
$UltixSync.Logs.Enqueue("    [!] Service '$svc' is not running after restore (Current: $($scObj.Status)).")
}
} finally {
if ($null -ne $scObj) { $scObj.Dispose() }
}
}
} catch {
$restoreErrors.Add("$svc ($($_.Exception.Message))")
$UltixSync.Logs.Enqueue("    [!] Failed to restore service '$svc': $($_.Exception.Message)")
}
}
$UltixSync.Progress = 100
if ($restoreErrors.Count -eq 0 -and $stageErrors -eq 0 -and $regFailList.Count -eq 0 -and $unstoppedSvcs.Count -eq 0) {
$UltixSync.Logs.Enqueue(" -> [5/5] [OK] Windows Update, Delivery Optimization & Cryptographic services restored and online.")
} elseif ($restoreErrors.Count -gt 0) {
$UltixSync.Logs.Enqueue(" -> [5/5] [!] Service restoration completed with $($restoreErrors.Count) failure(s): $($restoreErrors -join '; ').")
} else {
$UltixSync.Logs.Enqueue(" -> [5/5] [!] Services restored and online, but earlier repair stages reported warnings/errors (Unstopped=$($unstoppedSvcs.Count), CacheErr=$stageErrors, ComErr=$($regFailList.Count)).")
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Invoke-WMIAudit {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
Write-GUI "--- AUDIT: WMI / CIM Repository Health (Background Thread) ---"
Update-Progress 20
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$UltixSync.Progress = 40
$verifyOut = ""
$verifyOk  = $false
try {
$verifyOut = Invoke-UltixStep -Command "winmgmt.exe /verifyrepository" -Action {
$outText = (& winmgmt.exe /verifyrepository 2>&1 | Out-String).Trim()
$ec = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 1 }
if ($ec -ne 0) {
throw "Exit Code ${ec}: $outText"
}
return $outText
} -Module "Z6_Integrity"
$verifyOk = $true
} catch {
$verifyOut = $_.Exception.Message
$verifyOk  = $false
}
$UltixSync.Progress = 75
$cimHealthy = $false
try {
[void](Invoke-UltixStep -Command "Test-CimNamespaces (root\cimv2, root\StandardCimv2)" -Action {
$null = Get-CimInstance -Namespace "root\cimv2" -ClassName Win32_OperatingSystem -Property Caption -ErrorAction Stop
$null = Get-CimInstance -Namespace "root\StandardCimv2" -ClassName MSFT_NetAdapter -ErrorAction Stop
} -SuccessOutput "Core CIM namespaces responded normally" -Module "Z6_Integrity")
$cimHealthy = $true
} catch {
$cimHealthy = $false
}
$UltixSync.Progress = 100
return [PSCustomObject]@{
VerifyOutput  = $verifyOut
VerifyHealthy = $verifyOk
CimHealthy    = $cimHealthy
}
} -OnComplete {
param($res)
Update-Progress 0
if ($null -ne $res) {
if ($res.VerifyHealthy) {
Write-GUI "  [OK] winmgmt /verifyrepository: $($res.VerifyOutput)"
} else {
Write-GUI "  [!] WARNING: winmgmt /verifyrepository failed: $($res.VerifyOutput)"
}
if ($res.CimHealthy) {
Write-GUI "  [OK] Core CIM namespaces (root\cimv2 & root\StandardCimv2) responded normally.`n"
} else {
Write-GUI "  [!] WARNING: CIM namespace query failed! Run 'Verify & Salvage WMI Repository' immediately.`n"
}
}
}
}
function Repair-WMIRepository {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
Write-GUI " -> Initiating WMI / CIM Repository Salvage (Background Thread)..."
Update-Progress 15
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
try {
$salvageFailed = $false
$wmiReg        = "HKLM:\SYSTEM\CurrentControlSet\Services\Winmgmt"
$wmiStart      = (Get-ItemProperty -LiteralPath $wmiReg -Name "Start" -ErrorAction SilentlyContinue).Start
if ($wmiStart -eq 4) {
Set-ProtectedServiceStart -ServiceName "Winmgmt" -StartValue 2 -StartService -Module "Z6_Integrity"
} else {
[void](Invoke-UltixStep -Command "Start-Service -Name 'Winmgmt'" -Action {
Start-Service -Name "Winmgmt" -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "Winmgmt service running" -Module "Z6_Integrity")
}
$UltixSync.Progress = 25
$UltixSync.Logs.Enqueue(" -> [1/3] Running winmgmt /verifyrepository...")
try {
$verifyOut = Invoke-UltixStep -Command "winmgmt.exe /verifyrepository" -Action {
$outText = (& winmgmt.exe /verifyrepository 2>&1 | Out-String).Trim()
$ec = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 1 }
if ($ec -ne 0) {
throw "Exit Code ${ec}: $outText"
}
return $outText
} -Module "Z6_Integrity"
$UltixSync.Logs.Enqueue("    [*] Status: $verifyOut")
} catch {
$UltixSync.Logs.Enqueue("    [!] Verification flagged repository error (proceeding to salvage): $($_.Exception.Message)")
}
$UltixSync.Progress = 55
$UltixSync.Logs.Enqueue(" -> [2/3] Executing non-destructive winmgmt /salvagerepository...")
try {
$salvageOut = Invoke-UltixStep -Command "winmgmt.exe /salvagerepository" -Action {
$outText = (& winmgmt.exe /salvagerepository 2>&1 | Out-String).Trim()
$ec = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 1 }
if ($ec -ne 0) {
throw "Exit Code ${ec}: $outText"
}
return $outText
} -Module "Z6_Integrity"
$UltixSync.Logs.Enqueue("    [*] Result: $salvageOut")
} catch {
$salvageFailed = $true
$UltixSync.Logs.Enqueue("    [!] winmgmt /salvagerepository failed: $($_.Exception.Message)")
}
$UltixSync.Progress = 85
$UltixSync.Logs.Enqueue(" -> [3/3] Refreshing WMI Performance Adapter (wmiadap /f)...")
$ecAdap = Invoke-UltixExe -FilePath "wmiadap.exe" -Arguments @("/f") -Module "Z6_Integrity"
if ($ecAdap -ne 0) {
$UltixSync.Logs.Enqueue("    [!] wmiadap.exe /f returned non-zero Exit Code: $ecAdap.")
}
$UltixSync.Progress = 100
if (-not $salvageFailed -and $ecAdap -eq 0) {
$UltixSync.Logs.Enqueue(" -> [OK] WMI Repository verification and salvage routine finished cleanly.")
} else {
$UltixSync.Logs.Enqueue(" -> [!] WMI Repository salvage completed with errors (SalvageFailed=$salvageFailed, wmiadap Exit=$ecAdap).")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] WMI repair failed: $($_.Exception.Message)")
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Clear-ShellIconCache {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
Write-GUI " -> Initiating Shell Icon & Thumbnail Cache First-Aid (Background Thread)..."
Update-Progress 15
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
$purgeState = @{ Icons = 0; Thumbs = 0; Locked = [System.Collections.Generic.List[string]]::new() }
$ieExit     = -1
$errCount   = 0
try {
$UltixSync.Progress = 20
$UltixSync.Logs.Enqueue(" -> [1/4] Stopping Explorer shell to release memory-mapped .db handles...")
$expStop = Stop-UltixProcess -Name "explorer" -Module "Z6_Integrity" -PassThru
if (-not $expStop.AllTerminated) {
$errCount++
$UltixSync.Logs.Enqueue("    [!] $($expStop.Failed) explorer.exe instance(s) could not be terminated (some .db files may remain locked).")
}
Start-Sleep -Milliseconds 600
$UltixSync.Progress = 50
$explorerCacheDir = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
try {
[void](Invoke-UltixStep -Command "Remove-Item '$explorerCacheDir\iconcache*.db,thumbcache*.db' -Force" -Action {
if (Test-Path -LiteralPath $explorerCacheDir) {
foreach ($f in @(Get-ChildItem -Path "$explorerCacheDir\iconcache*.db" -File -Force -ErrorAction SilentlyContinue)) {
try {
$f.Attributes = 'Normal'
Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
$purgeState.Icons++
} catch {
$purgeState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
}
}
foreach ($f in @(Get-ChildItem -Path "$explorerCacheDir\thumbcache*.db" -File -Force -ErrorAction SilentlyContinue)) {
try {
$f.Attributes = 'Normal'
Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
$purgeState.Thumbs++
} catch {
$purgeState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
}
}
}
$legacyIconDb = "$env:LOCALAPPDATA\IconCache.db"
if (Test-Path -LiteralPath $legacyIconDb) {
try {
$item = Get-Item -LiteralPath $legacyIconDb -Force -ErrorAction Stop
if ($null -ne $item) { $item.Attributes = 'Normal' }
Remove-Item -LiteralPath $legacyIconDb -Force -ErrorAction Stop
$purgeState.Icons++
} catch {
$purgeState.Locked.Add("IconCache.db ($($_.Exception.Message))")
}
}
if ($purgeState.Locked.Count -gt 0) {
throw "Purged $($purgeState.Icons) icon + $($purgeState.Thumbs) thumb DB(s), but $($purgeState.Locked.Count) locked: $(($purgeState.Locked | Select-Object -First 4) -join '; ')"
}
return "Purged $($purgeState.Icons) iconcache and $($purgeState.Thumbs) thumbcache DB(s)"
} -SuccessOutput "Purged icon and thumbnail cache databases" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue(" -> [2/4] Purged $($purgeState.Icons) iconcache_*.db and $($purgeState.Thumbs) thumbcache_*.db file(s).")
} catch {
$errCount++
$UltixSync.Logs.Enqueue(" -> [2/4] [!] Icon/Thumbnail DB purge partial/failed: $($_.Exception.Message)")
}
$UltixSync.Progress = 75
$UltixSync.Logs.Enqueue(" -> [3/4] Restarting Explorer shell before triggering ie4uinit.exe rebuild...")
$expProcs = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
if ($expProcs.Count -eq 0) {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell restarted" -Module "Z6_Integrity")
} else {
foreach ($ep in $expProcs) { if ($null -ne $ep) { $ep.Dispose() } }
}
Start-Sleep -Milliseconds 1000
$UltixSync.Progress = 90
$ieExit = Invoke-UltixExe -FilePath "ie4uinit.exe" -Arguments @("-show") -Module "Z6_Integrity"
if ($ieExit -ne 0) {
$errCount++
$UltixSync.Logs.Enqueue("    [!] ie4uinit.exe -show returned non-zero Exit Code: $ieExit.")
}
$UltixSync.Progress = 100
if ($errCount -eq 0) {
$UltixSync.Logs.Enqueue(" -> [4/4] [OK] Shell Icon & Thumbnail caches rebuilt cleanly.")
} else {
$UltixSync.Logs.Enqueue(" -> [4/4] [!] Icon/Thumbnail cache rebuild finished with warnings (Locked DBs: $($purgeState.Locked.Count), ie4uinit Exit: $ieExit).")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] Failed to rebuild Icon/Thumbnail cache: $($_.Exception.Message)")
} finally {
$expCheck = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
if ($expCheck.Count -eq 0) {
try {
[void](Invoke-UltixStep -Command "Start-Process 'explorer.exe' (Safety Net)" -Action {
Start-Process -FilePath "explorer.exe" -ErrorAction Stop
} -SuccessOutput "Explorer shell restored" -Module "Z6_Integrity")
} catch {
$UltixSync.Logs.Enqueue(" [!] Failed to restore explorer.exe: $($_.Exception.Message)")
}
} else {
foreach ($ep in $expCheck) { if ($null -ne $ep) { $ep.Dispose() } }
}
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Repair-TimeSynchronization {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
Write-GUI " -> Initiating Time & NTP Clock Synchronization First-Aid (Background Thread)..."
Update-Progress 10
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
try {
$stepErrors = [System.Collections.Generic.List[string]]::new()
$UltixSync.Progress = 25
$UltixSync.Logs.Enqueue(" -> [1/4] Re-registering Windows Time service (W32Time) & unlocking SCM configuration...")
$w32Stopped = Stop-UltixService -ServiceName "W32Time" -Module "Z6_Integrity" -PassThru
if (-not $w32Stopped) {
$UltixSync.Logs.Enqueue("    [!] W32Time did not reach Stopped state before re-registration.")
}
$ecUnreg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/unregister") -Module "Z6_Integrity"
if ($ecUnreg -ne 0) {
$stepErrors.Add("w32tm /unregister (Exit $ecUnreg)")
$UltixSync.Logs.Enqueue("    [!] w32tm /unregister returned Exit Code $ecUnreg (continuing with /register).")
}
Start-Sleep -Milliseconds 300
$ecReg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/register") -Module "Z6_Integrity"
if ($ecReg -ne 0) {
$stepErrors.Add("w32tm /register (Exit $ecReg)")
$UltixSync.Logs.Enqueue("    [!] w32tm /register failed (Exit Code: $ecReg).")
}
Set-ProtectedServiceStart -ServiceName "W32Time" -StartValue 3 -Module "Z6_Integrity"
$UltixSync.Progress = 55
$UltixSync.Logs.Enqueue(" -> [2/4] Starting Windows Time service & configuring resilient NTP pool (Cloudflare / Pool.ntp / MS)...")
[void](Invoke-UltixStep -Command "Start-Service -Name 'W32Time'" -Action {
Start-Service -Name "W32Time" -WarningAction SilentlyContinue -ErrorAction Stop
} -SuccessOutput "W32Time service started" -Module "Z6_Integrity")
$ntpPeers = "pool.ntp.org,0x8 time.cloudflare.com,0x8 time.windows.com,0x9"
$ecCfg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/config", "/manualpeerlist:$ntpPeers", "/syncfromflags:manual", "/reliable:yes", "/update") -Module "Z6_Integrity"
if ($ecCfg -ne 0) {
$stepErrors.Add("w32tm /config (Exit $ecCfg)")
$UltixSync.Logs.Enqueue("    [!] w32tm /config failed (Exit Code: $ecCfg).")
}
$UltixSync.Progress = 85
$UltixSync.Logs.Enqueue(" -> [3/4] Triggering immediate NTP clock resynchronization (w32tm /resync /rediscover)...")
$ecResync = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/resync", "/rediscover") -Module "Z6_Integrity"
if ($ecResync -ne 0) {
$stepErrors.Add("w32tm /resync (Exit $ecResync)")
$UltixSync.Logs.Enqueue("    [!] w32tm /resync /rediscover failed (Exit Code: $ecResync; check internet/UDP 123).")
}
$srcOut = ""
$srcOk  = $false
try {
$srcOut = Invoke-UltixStep -Command "w32tm.exe /query /source" -Action {
$outText = (& w32tm.exe /query /source 2>&1 | Out-String).Trim()
$ec = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 1 }
if ($ec -ne 0) {
throw "Exit Code ${ec}: $outText"
}
return $outText
} -Module "Z6_Integrity"
$srcOk = $true
} catch {
$srcOut = $_.Exception.Message
$stepErrors.Add("w32tm /query /source")
$UltixSync.Logs.Enqueue("    [!] Failed to query active NTP source: $srcOut")
}
$hasValidNtpPeer = ($srcOut -match '(?i)([a-z0-9-]+\.[a-z0-9.-]+|:[0-9a-f]*:)')
$isLocalFallback = (
[string]::IsNullOrWhiteSpace($srcOut) -or
$srcOut -match '(?i)(Local CMOS Clock|Free-running System Clock)' -or
(-not $hasValidNtpPeer)
)
$UltixSync.Progress = 100
if ($ecResync -ne 0 -or -not $srcOk -or $isLocalFallback) {
$reason = if ($isLocalFallback -and $srcOk) {
"Clock fell back to local hardware oscillator ($srcOut) - no external NTP sync achieved"
} else {
"Active NTP sync failed (Source: $srcOut)"
}
$UltixSync.Logs.Enqueue(" -> [4/4] [!] $reason. Verify internet connectivity and outbound UDP port 123.")
if ($stepErrors.Count -gt 0) {
$UltixSync.Logs.Enqueue("    [!] Reported errors: $($stepErrors -join ', ').")
}
} elseif ($stepErrors.Count -eq 0) {
$UltixSync.Logs.Enqueue(" -> [4/4] [OK] System clock synchronized (Active NTP Source: $srcOut).")
} else {
$UltixSync.Logs.Enqueue(" -> [4/4] [!] System clock synchronized (Active NTP Source: $srcOut), with $($stepErrors.Count) earlier warning(s): $($stepErrors -join ', ').")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] Time synchronization repair failed: $($_.Exception.Message)")
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Repair-UwpGamingRuntime {
param([System.Windows.Forms.Control[]]$ControlsToDisable)
$msg = "This operation will unlock core Store/Xbox services, close running Microsoft Store & WinGet processes, reset WinHTTP/WinINet proxy settings, re-register Store/WinGet/Xbox manifests, and refresh the WinGet source index (source2.msix).`n`n" +
"Do you want to proceed?"
if (-not (Confirm-Z6Operation -Title "Repair UWP, Store & Gaming Services" -Message $msg)) {
Write-GUI " -> UWP & Gaming Services repair cancelled by user.`n"
return
}
Write-GUI " -> Initiating UWP, Store, WinGet & Xbox Gaming Services First-Aid (Background Thread)..."
Update-Progress 10
Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
try {
$errCount       = 0
$errorNotes     = [System.Collections.Generic.List[string]]::new()
$skippedOffline = $false
Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
$UltixSync.Progress = 15
$UltixSync.Logs.Enqueue(" -> [1/4] Unlocking & starting UWP, Delivery Optimization (DoSvc) & Xbox Gaming Services...")
$svcMap = [ordered]@{
"AppXSvc"             = 3
"ClipSVC"             = 3
"StateRepository"     = 3
"LicenseManager"      = 3
"InstallService"      = 3
"TokenBroker"         = 3
"wlidsvc"             = 3
"NlaSvc"              = 2
"netprofm"            = 3
"Wcmsvc"              = 2
"WinHttpAutoProxySvc" = 3
"dosvc"               = 2
"bits"                = 3
"wuauserv"            = 3
"GamingServices"      = 3
"GamingServicesNet"   = 3
}
$svcErrs = 0
foreach ($svc in $svcMap.Keys) {
$sPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
if (-not (Test-Path -LiteralPath $sPath)) { continue }
try {
$curSt     = (Get-ItemProperty -LiteralPath $sPath -Name "Start" -ErrorAction SilentlyContinue).Start
$wasLocked = ($curSt -eq 4)
$targetSt  = if ($wasLocked -or $svc -eq "dosvc") { $svcMap[$svc] } else { [int]$curSt }
Set-ProtectedServiceStart -ServiceName $svc -StartValue $targetSt -StartService -Module "Z6_Integrity"
if ($wasLocked -and $svc -eq "dosvc") {
Set-UltixRebootRequired -Reason "Services (TI)"
$UltixSync.Logs.Enqueue("    [*] Unlocked TI-protected DoSvc from Start=4 -> $targetSt (Reboot recommended to finalize SCM state).")
}
} catch {
$svcErrs++
$errCount++
$UltixSync.Logs.Enqueue("    [!] Service '$svc' unlock/start failed: $($_.Exception.Message)")
}
}
if ($svcErrs -gt 0) {
$errorNotes.Add("Services ($svcErrs failed)")
}
$deprovRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned"
if (Test-Path -LiteralPath $deprovRoot) {
foreach ($deprovKey in @(Get-ChildItem -LiteralPath $deprovRoot -ErrorAction SilentlyContinue | Where-Object {
$_.PSChildName -match '(?i)(Winget|DesktopAppInstaller|WindowsStore|StorePurchaseApp|Xbox|GamingServices|VCLibs|UI\.Xaml|WindowsAppRuntime)'
})) {
try {
Remove-UltixRegItem -Path "$deprovRoot\$($deprovKey.PSChildName)" -IgnoreMissing -Module "Z6_Integrity"
} catch {
$errCount++
$UltixSync.Logs.Enqueue("    [!] Could not remove Deprovisioned lock '$($deprovKey.PSChildName)': $($_.Exception.Message)")
}
}
}
$UltixSync.Progress = 35
$UltixSync.Logs.Enqueue(" -> [2/4] Flushing corrupted Microsoft Store LocalCache & running wsreset -i...")
$procRes = Stop-UltixProcess -Name @("WinStore.App", "StoreExperienceHost", "WindowsPackageManagerServer", "winget") -Module "Z6_Integrity" -PassThru
if (-not $procRes.AllTerminated) {
$errCount++
$errorNotes.Add("Store process stop")
$UltixSync.Logs.Enqueue("    [!] $($procRes.Failed) Store/WinGet process(es) could not be terminated.")
}
$storeCache = @(Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_*\LocalCache" -Directory -ErrorAction SilentlyContinue)
if ($storeCache.Count -gt 0) {
$cacheState = @{ Removed = 0; Locked = [System.Collections.Generic.List[string]]::new() }
try {
[void](Invoke-UltixStep -Command "Remove-Item '$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_*\LocalCache\*' -Recurse -Force" -Action {
foreach ($dir in $storeCache) {
foreach ($entry in @(Get-ChildItem -LiteralPath $dir.FullName -Force -ErrorAction Stop)) {
try {
if (-not $entry.PSIsContainer) { $entry.Attributes = 'Normal' }
Remove-Item -LiteralPath $entry.FullName -Recurse -Force -ErrorAction Stop
$cacheState.Removed++
} catch {
$cacheState.Locked.Add("$($entry.Name) ($($_.Exception.Message))")
}
}
}
if ($cacheState.Locked.Count -gt 0) {
throw "Removed $($cacheState.Removed) item(s), but $($cacheState.Locked.Count) locked: $(($cacheState.Locked | Select-Object -First 4) -join '; ')"
}
return "Purged $($cacheState.Removed) Microsoft Store LocalCache item(s)"
} -SuccessOutput "Flushed Microsoft Store LocalCache" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue("    [*] Purged $($cacheState.Removed) Microsoft Store LocalCache item(s).")
} catch {
$errCount++
$errorNotes.Add("Store LocalCache")
$UltixSync.Logs.Enqueue("    [!] Store LocalCache cleanup partial/failed: $($_.Exception.Message)")
}
}
try {
[void](Invoke-UltixStep -Command "wsreset.exe -i" -Action {
$wsProc = Start-Process -FilePath "wsreset.exe" -ArgumentList "-i" -WindowStyle Hidden -PassThru -ErrorAction Stop
try {
$exited = $wsProc.WaitForExit(10000)
if (-not $exited) {
throw "Timed out after 10s waiting for wsreset.exe -i"
}
$wsExit = $wsProc.ExitCode
if ($wsExit -ne 0) {
throw "wsreset.exe -i exited with code $wsExit"
}
} finally {
$wsProc.Dispose()
}
} -SuccessOutput "Microsoft Store reset (wsreset -i) completed (Exit Code: 0)" -Module "Z6_Integrity")
} catch {
$errCount++
$errorNotes.Add("wsreset -i")
$UltixSync.Logs.Enqueue("    [!] wsreset.exe -i warning/failure: $($_.Exception.Message)")
}
$UltixSync.Progress = 50
$UltixSync.Logs.Enqueue(" -> [3/4] Re-registering Store, WinGet (DesktopAppInstaller) & Xbox manifests...")
$corePattern = "^(?i).*(WindowsStore|StorePurchaseApp|DesktopAppInstaller|Winget\.Source|XboxIdentityProvider|XboxGameCallableUI|GamingServices)$"
$targetPkgs  = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $corePattern })
$reRegCount = 0
$reRegFails = 0
$pkgTotal   = [math]::Max(1, $targetPkgs.Count)
$pkgIdx     = 0
foreach ($pkg in $targetPkgs) {
$pkgIdx++
$UltixSync.Progress = 50 + [int](($pkgIdx / $pkgTotal) * 25)
if (-not [string]::IsNullOrWhiteSpace($pkg.InstallLocation)) {
$manifest = Join-Path $pkg.InstallLocation "AppxManifest.xml"
if ([System.IO.File]::Exists($manifest)) {
try {
[void](Invoke-UltixStep -Command "Add-AppxPackage -DisableDevelopmentMode -Register '$manifest'" -Action {
Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop
} -SuccessOutput "Registered $($pkg.Name)" -Module "Z6_Integrity")
$reRegCount++
} catch {
$reRegFails++
$errCount++
$UltixSync.Logs.Enqueue("    [!] Failed to re-register $($pkg.Name): $($_.Exception.Message)")
}
}
}
}
if ($reRegFails -eq 0) {
$UltixSync.Logs.Enqueue("    [OK] Re-registered $reRegCount Store, WinGet & Xbox manifest(s).")
} else {
$errorNotes.Add("Appx manifests ($reRegFails failed)")
$UltixSync.Logs.Enqueue("    [!] Re-registered $reRegCount manifest(s), but $reRegFails failed (see warnings above).")
}
$UltixSync.Progress = 80
$UltixSync.Logs.Enqueue(" -> [4/4] Resetting WinHTTP proxy locks & repairing WinGet source index (source2.msix)...")
$ecProxy = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winhttp", "reset", "proxy") -Module "Z6_Integrity"
if ($ecProxy -ne 0) {
$errCount++
$errorNotes.Add("winhttp proxy reset (Exit $ecProxy)")
$UltixSync.Logs.Enqueue("    [!] netsh winhttp reset proxy failed (Exit Code: $ecProxy).")
}
Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -Name "ProxyEnable" -Value 0 -Type DWord -Module "Z6_Integrity"
$tmpMsix    = Join-Path $env:TEMP "WinUltix_WingetSource2.msix"
$sourceUrl  = "https://cdn.winget.microsoft.com/cache/source2.msix"
$activeNics = @(Get-UltixActiveNetworkAdapters)
if ($activeNics.Count -eq 0 -or -not [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
$skippedOffline = $true
$UltixSync.Logs.Enqueue("    [*] Offline environment detected (no routed gateway) - skipping remote WinGet source2.msix download.")
} else {
try {
$dlBytes = Invoke-UltixStep -Command "HttpWebRequest GET '$sourceUrl' (Timeout: 10s/15s) -> '$tmpMsix'" -Action {
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
$req = [System.Net.HttpWebRequest]::Create($sourceUrl)
$req.Method           = "GET"
$req.Timeout          = 10000
$req.ReadWriteTimeout = 15000
$rawVer = if (-not [string]::IsNullOrWhiteSpace($AppVersion)) { $AppVersion } elseif (-not [string]::IsNullOrWhiteSpace($Global:AppVersion)) { $Global:AppVersion } else { "3.33" }
$req.UserAgent        = "WinUltix-Integrity/$($rawVer -replace '^v', '')"
$resp = $null
$inStream = $null
$outStream = $null
try {
$resp      = $req.GetResponse()
$inStream  = $resp.GetResponseStream()
$outStream = [System.IO.File]::Create($tmpMsix)
$inStream.CopyTo($outStream)
$outStream.Flush()
return [int64]$outStream.Length
} finally {
if ($null -ne $outStream) { $outStream.Dispose() }
if ($null -ne $inStream)  { $inStream.Dispose() }
if ($null -ne $resp)      { $resp.Dispose() }
}
} -Module "Z6_Integrity"
$UltixSync.Progress = 92
if ([System.IO.File]::Exists($tmpMsix) -and $dlBytes -gt 1048576) {
[void](Invoke-UltixStep -Command "Add-AppxPackage -Path '$tmpMsix' -ForceApplicationShutdown" -Action {
Add-AppxPackage -Path $tmpMsix -ForceApplicationShutdown -ErrorAction Stop
} -SuccessOutput "Installed WinGet v2 index package (source2.msix)" -Module "Z6_Integrity")
$UltixSync.Logs.Enqueue("    [OK] Installed fresh WinGet v2 index package (source2.msix).")
} else {
$errCount++
$errorNotes.Add("source2.msix skipped (<=1 MB)")
$UltixSync.Logs.Enqueue("    [!] Skipped WinGet source2.msix installation: downloaded payload is missing or below 1 MB safety threshold ($dlBytes bytes).")
}
} catch {
$errCount++
$errorNotes.Add("source2.msix refresh")
$UltixSync.Logs.Enqueue("    [!] WinGet source2.msix refresh failed/skipped: $($_.Exception.Message)")
} finally {
if (Test-Path -LiteralPath $tmpMsix) {
Remove-Item -LiteralPath $tmpMsix -Force -ErrorAction SilentlyContinue
}
}
}
$UltixSync.Progress = 100
if ($errCount -eq 0 -and -not $skippedOffline) {
$UltixSync.Logs.Enqueue(" -> [OK] Store, WinGet & Xbox Gaming runtime repair completed with zero errors.")
} elseif ($errCount -eq 0 -and $skippedOffline) {
$UltixSync.Logs.Enqueue(" -> [OK] Local Store, WinGet & Xbox repair completed (offline mode: remote source2.msix refresh skipped).")
} else {
$UltixSync.Logs.Enqueue(" -> [!] Store, WinGet & Xbox Gaming runtime repair finished with $errCount error(s)/warning(s): $($errorNotes -join ', ').")
}
} catch {
$UltixSync.Logs.Enqueue(" [!] UWP & Gaming runtime repair failed: $($_.Exception.Message)")
}
} -OnComplete {
param($nullOut)
Update-Progress 0
Write-GUI ""
}
}
function Initialize-Z6UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tabWinSXS = New-Object System.Windows.Forms.TabPage
$tabWinSXS.Text = "Integrity"
$tabWinSXS.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
$rowCheckSystem = New-UltixActionRow -Parent $tabWinSXS -Y 20 -MainRGB @(55, 58, 64) `
-Text "Scan System (ChkDisk + SFC + DISM)" `
-Description "System First-Aid: Scans core Windows OS files for corruption and replaces damaged components using ChkDisk, DISM RestoreHealth, and SFC." `
-AuditDescription "AUDIT: Runs a fast (<3s) DISM /CheckHealth scan, checks the NTFS dirty bit via native FSCTL_IS_VOLUME_DIRTY, and inspects CBS pending repair flags." `
-OnClick ({ Repair-SystemIntegrity -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({ Invoke-SystemHealthAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$rowWinSxS = New-UltixActionRow -Parent $tabWinSXS -Y 70 -MainRGB @(135, 50, 50) `
-Text "WinSxS Store Compression (ResetBase)" `
-Description "WinSxS Deep Clean: Permanently deletes superseded Windows Update backup layers (/ResetBase) to reclaim gigabytes of disk space." `
-AuditDescription "AUDIT: Streams real-time DISM AnalyzeComponentStore progress in a background Runspace and checks for pending CBS reboots." `
-OnClick ({ Optimize-WinSXS -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({
Write-GUI "--- AUDIT: CBS Component Store (Background Thread) ---"
Write-GUI " -> Analyzing CBS Component Store (WinSxS)... Expect heavy I/O."
Update-Progress 5
$sb = (Get-Command -Name Get-WinSxSState).ScriptBlock
Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable $allTabButtons.ToArray() -OnComplete ({
param($output)
Update-Progress 0
$auditResult = $output | Select-Object -First 1
if ($null -ne $auditResult) {
if ($auditResult.ExitCode -ne 0) {
$hexCode = "0x{0:X8}" -f ([int]$auditResult.ExitCode)
Write-GUI "  [ERROR] DISM AnalyzeComponentStore failed (Exit Code: $($auditResult.ExitCode) / $hexCode)."
if (-not [string]::IsNullOrWhiteSpace($auditResult.ErrorMessage)) {
Write-GUI "  [!] DISM Details: $($auditResult.ErrorMessage)"
}
if ($auditResult.RebootPending) {
Write-GUI "  [!] WARNING: Pending CBS reboot detected - reboot first and re-run the audit."
}
Write-GUI ""
return
}
Write-GUI "  [*] Actual Store Size: $($auditResult.ActionData)"
if ($auditResult.RebootPending) {
Write-GUI "  [!] WARNING: Pending CBS reboot detected! Reboot before running ResetBase to avoid 0x800f0806."
}
if ($auditResult.IsDetected) {
Write-GUI "  [!] Cleanup Recommended by OS."
} else {
Write-GUI "  [OK] CBS reports no mandatory cleanup, though I can still force ResetBase payload amputation."
}
Write-GUI ""
}
}.GetNewClosure())
}.GetNewClosure())
$rowWMI = New-UltixActionRow -Parent $tabWinSXS -Y 120 -MainRGB @(55, 58, 64) `
-Text "Verify & Salvage WMI Repository" `
-Description "WMI First-Aid: Verifies CIM repository consistency, runs non-destructive 'winmgmt /salvagerepository', and refreshes WMI performance counters." `
-AuditDescription "AUDIT: Runs 'winmgmt /verifyrepository' and tests live CIM queries against root\cimv2 and root\StandardCimv2." `
-OnClick ({ Repair-WMIRepository -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
-OnAudit ({ Invoke-WMIAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnFixWU = New-UltixButton -Parent $tabWinSXS -X 15 -Y 170 -RGB @(55, 58, 64) `
-Text "Reset Windows Update & CryptSvc" `
-Description "WU First-Aid: Stops wuauserv/bits/cryptSvc, purges corrupted qmgr*.dat queues, resets Catroot2 & DataStore, and batch re-registers 21 core COM DLLs." `
-OnClick ({ Repair-WindowsUpdateSubsystem -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnNetFix = New-UltixButton -Parent $tabWinSXS -X 15 -Y 220 -RGB @(55, 58, 64) `
-Text "Refresh Network Stack (DNS / Winsock)" `
-Description "Network First-Aid: Flushes DNS cache, clears ARP tables, resets WinHTTP proxy, resets Winsock catalog, and resets TCP/IPv4 & IPv6 stack." `
-OnClick ({ Clear-NetworkStack -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnFixPrinters = New-UltixButton -Parent $tabWinSXS -X 15 -Y 270 -RGB @(55, 58, 64) `
-Text "Reset Print Subsystem (Spooler)" `
-Description "Printer First-Aid: Auto-unlocks Spooler if disabled, kills deadlocked spoolsv.exe, purges stuck .SPL/.SHD files, and restarts PrintWorkflowUserSvc." `
-OnClick ({ Repair-PrintSubsystem -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnFixIcons = New-UltixButton -Parent $tabWinSXS -X 15 -Y 320 -RGB @(55, 58, 64) `
-Text "Rebuild Shell Icon & Thumbnail Cache" `
-Description "Shell First-Aid: Gracefully cycles Explorer, purges corrupted iconcache_*.db and thumbcache_*.db files, and forces a clean rebuild via ie4uinit." `
-OnClick ({ Clear-ShellIconCache -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnFixTime = New-UltixButton -Parent $tabWinSXS -X 15 -Y 370 -RGB @(55, 58, 64) `
-Text "Repair Time & NTP Clock Sync (w32time)" `
-Description "Time First-Aid: Re-registers W32Time service, configures resilient Cloudflare/NTP.org peers, and forces immediate clock resynchronization." `
-OnClick ({ Repair-TimeSynchronization -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
$btnFixUwp = New-UltixButton -Parent $tabWinSXS -X 15 -Y 420 -RGB @(45, 85, 125) `
-Text "Repair UWP, Store & Gaming Services" `
-Description "UWP, WinGet & Gaming First-Aid: Unlocks ClipSVC/AppXSvc/InstallService/DoSvc, runs silent wsreset -i, and re-registers Shell, Store, WinGet & Xbox manifests." `
-OnClick ({ Repair-UwpGamingRuntime -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())
foreach ($row in @($rowCheckSystem, $rowWinSxS, $rowWMI)) {
$allTabButtons.AddRange($row.Controls)
}
$allTabButtons.AddRange([System.Windows.Forms.Control[]]@(
$btnFixWU, $btnNetFix, $btnFixPrinters, $btnFixIcons, $btnFixTime, $btnFixUwp
))
$TabControl.Controls.Add($tabWinSXS)
}
function New-PreFlightShortcut {
$appDataFolder = "$env:LOCALAPPDATA\WinUltix"
if (-not (Test-Path -LiteralPath $appDataFolder)) {
try { New-Item -Path $appDataFolder -ItemType Directory -Force -ErrorAction Stop | Out-Null }
catch {
Write-GUI "    [!] Failed to create WinUltix AppData directory '$appDataFolder': $($_.Exception.Message)"
[void][System.Windows.Forms.MessageBox]::Show("Failed to create WinUltix AppData directory.`r`n`r`nError: $($_.Exception.Message)", "Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
return
}
}
$ps1Path = "$appDataFolder\PreFlight.ps1"
$icoPath = "$appDataFolder\WinUltix.ico"
if (-not (Test-Path -LiteralPath $icoPath)) {
if (-not [string]::IsNullOrWhiteSpace($ScriptDir)) {
$parentDir = Split-Path -Path $ScriptDir -Parent
foreach ($cand in @((Join-Path $ScriptDir "assets\WinUltix.ico"), (Join-Path $parentDir "assets\WinUltix.ico"))) {
if (Test-Path -LiteralPath $cand) {
Copy-Item -LiteralPath $cand -Destination $icoPath -Force -ErrorAction SilentlyContinue
break
}
}
}
if (-not (Test-Path -LiteralPath $icoPath)) {
Initialize-WinUltixIcon
if ($null -ne $global:UltixAppIcon) {
try {
$fs = [System.IO.File]::Create($icoPath)
try { $global:UltixAppIcon.Save($fs) } finally { $fs.Dispose() }
} catch { }
}
}
}
$topo = Get-CPUTopologyProfile
$maskInt64 = $topo.Mask.ToInt64()
$affState  = if ($topo.IsSupported) { "`$true" } else { "`$false" }
$affString = if ($topo.IsSupported) { "Affinity Lasso ($($topo.CoreDesc))" } else { "Affinity Lasso (Unsupported CPU - Disabled)" }
$affColor  = if ($topo.IsSupported) { "White" } else { "DarkGray" }
$code = @"
`$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not `$isAdmin) {
    `$argList = '-NoProfile -ExecutionPolicy Bypass -File "' + `$PSCommandPath + '"'
    Start-Process powershell.exe -ArgumentList `$argList -Verb RunAs -WindowStyle Minimized
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ([System.Management.Automation.PSTypeName]'WinUltix.PreFlightNative').Type) {
    Add-Type -TypeDefinition @'
    using System;
    using System.Runtime.InteropServices;
    namespace WinUltix {
        public static class PreFlightNative {
            [DllImport("dwmapi.dll", PreserveSig = true)]
            private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

            [DllImport("user32.dll", SetLastError = true)]
            private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

            public static void EnableDarkTitleBar(IntPtr handle) {
                if (handle == IntPtr.Zero) return;
                int useDark = 1;
                if (DwmSetWindowAttribute(handle, 20, ref useDark, sizeof(int)) != 0) {
                    DwmSetWindowAttribute(handle, 19, ref useDark, sizeof(int));
                }
            }

            public static void EnableGdiDpiScaling() {
                try { SetProcessDpiAwarenessContext(new IntPtr(-5)); } catch { }
            }
        }
    }
'@ -ErrorAction SilentlyContinue
}

[WinUltix.PreFlightNative]::EnableGdiDpiScaling()
[System.Windows.Forms.Application]::EnableVisualStyles()

`$c = 'HKCU:\Software\WinUltix\AffinityLasso'
`$p = 'HKLM:\SOFTWARE\WinUltix\CPPC'
function Get-Pcfg (`$g) {
    `$out = powercfg.exe /qh SCHEME_CURRENT SUB_PROCESSOR `$g 2>`$null
    if (-not `$out) { return `$null }
    `$hexLines = @(`$out -match ':\s*(0x[0-9a-fA-F]+)\s*`$')
    if (`$hexLines.Count -ge 2 -and `$hexLines[-2] -match '(0x[0-9a-fA-F]+)\s*`$') {
        return [convert]::ToInt32(`$matches[1], 16)
    } elseif (`$hexLines.Count -eq 1 -and `$hexLines[0] -match '(0x[0-9a-fA-F]+)\s*`$') {
        return [convert]::ToInt32(`$matches[1], 16)
    }
    return `$null
}

`$curEpp = Get-Pcfg '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'
`$failsafeTask = Get-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -ErrorAction SilentlyContinue
`$isEngaged = ((`$null -ne `$failsafeTask) -or (`$curEpp -eq 0))
`$eppDisp = if (`$null -ne `$curEpp) { "`$curEpp%" } else { "N/A" }

`$frm = New-Object System.Windows.Forms.Form
`$frm.Text = "WinUltix - Pre-Flight Game Mode"
`$frm.Size = New-Object System.Drawing.Size(370, 215)
`$frm.StartPosition = "CenterScreen"
`$frm.FormBorderStyle = "FixedDialog"
`$frm.MaximizeBox = `$false
`$frm.MinimizeBox = `$false
`$frm.TopMost = `$true
`$frm.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
`$frm.ForeColor = [System.Drawing.Color]::White
`$frm.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
`$icoFile = "`$env:LOCALAPPDATA\WinUltix\WinUltix.ico"
if (Test-Path -LiteralPath `$icoFile) {
    try { `$frm.Icon = New-Object System.Drawing.Icon(`$icoFile, 32, 32) } catch { }
}
`$frm.Add_HandleCreated({ [WinUltix.PreFlightNative]::EnableDarkTitleBar(`$this.Handle) })

`$lblStatus = New-Object System.Windows.Forms.Label
`$lblStatus.Location = New-Object System.Drawing.Point(20, 12)
`$lblStatus.Size = New-Object System.Drawing.Size(320, 22)
`$lblStatus.Font = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
if (`$isEngaged) {
    `$lblStatus.Text = "STATUS: ENGAGED [EPP: `$eppDisp | ARMED]"
    `$lblStatus.ForeColor = [System.Drawing.Color]::LightGreen
} else {
    `$lblStatus.Text = "STATUS: RELEASED [EPP: `$eppDisp | STANDBY]"
    `$lblStatus.ForeColor = [System.Drawing.Color]::LightSkyBlue
}

`$chkAff = New-Object System.Windows.Forms.CheckBox
`$chkAff.Text = "$affString"
`$chkAff.Location = New-Object System.Drawing.Point(20, 42)
`$chkAff.Size = New-Object System.Drawing.Size(320, 25)
`$chkAff.Checked = $affState
`$chkAff.Enabled = $affState
`$chkAff.ForeColor = [System.Drawing.Color]::$affColor

`$chkCPPC = New-Object System.Windows.Forms.CheckBox
`$chkCPPC.Text = "Max CPPC (EPP 0%, Disable C-States)"
`$chkCPPC.Location = New-Object System.Drawing.Point(20, 72)
`$chkCPPC.Size = New-Object System.Drawing.Size(320, 25)
`$chkCPPC.Checked = `$true

`$btnEngage = New-Object System.Windows.Forms.Button
`$btnEngage.Text = "ENGAGE"
`$btnEngage.Location = New-Object System.Drawing.Point(20, 118)
`$btnEngage.Size = New-Object System.Drawing.Size(100, 32)
`$btnEngage.BackColor = [System.Drawing.Color]::FromArgb(255, 135, 50, 50)
`$btnEngage.FlatStyle = "Flat"
`$btnEngage.DialogResult = "Yes"

`$btnRelease = New-Object System.Windows.Forms.Button
`$btnRelease.Text = "RELEASE"
`$btnRelease.Location = New-Object System.Drawing.Point(128, 118)
`$btnRelease.Size = New-Object System.Drawing.Size(100, 32)
`$btnRelease.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
`$btnRelease.FlatStyle = "Flat"
`$btnRelease.DialogResult = "No"

`$btnCancel = New-Object System.Windows.Forms.Button
`$btnCancel.Text = "Cancel"
`$btnCancel.Location = New-Object System.Drawing.Point(236, 118)
`$btnCancel.Size = New-Object System.Drawing.Size(100, 32)
`$btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
`$btnCancel.FlatStyle = "Flat"
`$btnCancel.DialogResult = "Cancel"

`$frm.Controls.AddRange(@(`$lblStatus, `$chkAff, `$chkCPPC, `$btnEngage, `$btnRelease, `$btnCancel))
`$frm.CancelButton = `$btnCancel
`$res = `$frm.ShowDialog()
`$doAff  = `$chkAff.Checked
`$doCppc = `$chkCPPC.Checked
if (`$null -ne `$frm.Icon) { `$frm.Icon.Dispose() }
`$frm.Dispose()

if (`$res -eq "Yes") {
    if (`$doAff -and (Test-Path -LiteralPath `$c)) { 
        (Get-ItemProperty -LiteralPath `$c).PSObject.Properties | Where-Object { `$_.Name -match '\.exe`$' } | ForEach-Object { 
            `$n = `$_.Name -replace '\.exe`$',''
            foreach (`$proc in @(Get-Process -Name `$n -ErrorAction SilentlyContinue)) {
                try {
                    `$proc.ProcessorAffinity = [System.IntPtr]([int64]$maskInt64)
                    `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
                } catch {} finally {
                    `$proc.Dispose()
                }
            }
        } 
    }
    
    if (`$doCppc) {
        if (-not (Test-Path -LiteralPath `$p)) { New-Item -Path `$p -Force | Out-Null }
        `$e  = Get-Pcfg '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'
        `$d  = Get-Pcfg '4b92d758-5a24-4851-a470-815d78aee119'
        `$pr = Get-Pcfg '7b224883-b3cc-4d79-819f-8374152cbe7c'
        
        if (`$null -ne `$e -and `$null -ne `$d -and `$null -ne `$pr -and -not (`$e -eq 0 -and `$d -eq 100 -and `$pr -eq 100) -and -not (`$e -eq 0 -and `$d -eq 0 -and `$pr -eq 0)) {
            Set-ItemProperty -LiteralPath `$p -Name 'EPP' -Value `$e -Type DWord -Force
            Set-ItemProperty -LiteralPath `$p -Name 'Demote' -Value `$d -Type DWord -Force
            Set-ItemProperty -LiteralPath `$p -Name 'Promote' -Value `$pr -Type DWord -Force
        }
        
        `$tsCmd = "`$bp='HKLM:\SOFTWARE\WinUltix\CPPC'; if(Test-Path -LiteralPath `$bp){ `$r=Get-ItemProperty -LiteralPath `$bp; if(`$null -ne `$r.EPP){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP}; if(`$null -ne `$r.Demote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote}; if(`$null -ne `$r.Promote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote}; powercfg.exe /setactive SCHEME_CURRENT }; Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Confirm:`$false -ErrorAction SilentlyContinue"
        `$tsAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command `"`$tsCmd`""
        `$tsTriggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogon))
        `$tsPrincipal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Action `$tsAction -Trigger `$tsTriggers -Principal `$tsPrincipal -Force | Out-Null

        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 0; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 0
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 100; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 100
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c 100; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c 100; powercfg.exe /setactive SCHEME_CURRENT
    }
} elseif (`$res -eq "No") {
    if (`$doAff) { 
        `$lpCount = [Environment]::ProcessorCount
        `$fullMaskVal = if (`$lpCount -ge 64) { -1 } else { ([int64]1 -shl `$lpCount) - 1 }
        `$sys = [System.IntPtr]`$fullMaskVal
        if (Test-Path -LiteralPath `$c) { 
            (Get-ItemProperty -LiteralPath `$c).PSObject.Properties | Where-Object { `$_.Name -match '\.exe`$' } | ForEach-Object { 
                `$n = `$_.Name -replace '\.exe`$',''
                foreach (`$proc in @(Get-Process -Name `$n -ErrorAction SilentlyContinue)) {
                    try {
                        `$proc.ProcessorAffinity = `$sys
                        `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal
                    } catch {} finally {
                        `$proc.Dispose()
                    }
                }
            } 
        } 
    }
    
    if (`$doCppc) {
        `$e = 50; `$d = 40; `$pr = 60
        if (Test-Path -LiteralPath `$p) { 
            `$reg = Get-ItemProperty -LiteralPath `$p -ErrorAction SilentlyContinue
            if (`$null -ne `$reg.EPP -and `$null -ne `$reg.Demote -and `$null -ne `$reg.Promote) {
                if (`$reg.EPP -eq 0 -and `$reg.Demote -eq 0 -and `$reg.Promote -eq 0) {
                    Remove-ItemProperty -LiteralPath `$p -Name 'EPP', 'Demote', 'Promote' -Force -ErrorAction SilentlyContinue
                } else {
                    `$e = `$reg.EPP; `$d = `$reg.Demote; `$pr = `$reg.Promote
                }
            }
        }
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$e; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$e
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$d; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$d
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$pr; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$pr; powercfg.exe /setactive SCHEME_CURRENT
        
        Unregister-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Confirm:`$false -ErrorAction SilentlyContinue | Out-Null
    }
}
"@
try {
$desktop = [Environment]::GetFolderPath("Desktop")
$lnkPath = "$desktop\WinUltix Pre-Flight Mode.lnk"
[void](Invoke-UltixStep -Command "New-PreFlightShortcut '$lnkPath'" -Action {
Set-Content -LiteralPath $ps1Path -Value $code -Encoding UTF8 -ErrorAction Stop
$WshShell = $null
$Shortcut = $null
try {
$WshShell = New-Object -ComObject WScript.Shell -ErrorAction Stop
$Shortcut = $WshShell.CreateShortcut($lnkPath)
$Shortcut.TargetPath = "powershell.exe"
$Shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$ps1Path`""
$Shortcut.WindowStyle = 7
$Shortcut.IconLocation = if (Test-Path -LiteralPath $icoPath) { "$icoPath, 0" } else { "shell32.dll, 137" }
$Shortcut.Save()
} finally {
if ($null -ne $Shortcut) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($Shortcut) } catch {} }
if ($null -ne $WshShell) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($WshShell) } catch {} }
}
} -SuccessOutput "Generated PreFlight.ps1 & Desktop shortcut ($($topo.Label))" -Module "Z7_Hardware")
Write-GUI " -> Generated Pre-Flight shortcut on Desktop ($($topo.Label))."
[void][System.Windows.Forms.MessageBox]::Show("Pre-Flight Shortcut generated on Desktop.", "Success", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
} catch {
Write-GUI "    [!] Failed to generate Pre-Flight shortcut: $($_.Exception.Message)"
[void][System.Windows.Forms.MessageBox]::Show("Failed to construct COM object or write file.`r`n`r`nError: $($_.Exception.Message)", "Shortcut Generation Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
}
}
function Get-KernelInterruptSnapshot {
param([uint32[]]$PreviousCounts = $null)
[uint32[]]$currentCounts = [WinUltix.NtDll]::GetProcessorDpcCounts()
if ($null -eq $currentCounts -or $currentCounts.Count -eq 0) {
return $null
}
[int64[]]$coreMasks = Get-UltixPhysicalCoreMasks
$coreCount = $coreMasks.Count
[int64]$core0Mask = if ($coreCount -ge 1) { $coreMasks[0] } else { [int64]3 }
[uint64[]]$bootByCore  = New-Object uint64[] $coreCount
[uint64[]]$deltaByCore = New-Object uint64[] $coreCount
[uint64]$bootTotal    = 0
[uint64]$bootCore0    = 0
[uint64]$bootPeakVal  = 0
$bootPeakThread       = 0
[uint64]$deltaTotal   = 0
[uint64]$deltaCore0   = 0
[uint64]$deltaPeakVal = 0
$deltaPeakThread      = 0
$hasValidDelta = ($null -ne $PreviousCounts -and $PreviousCounts.Count -eq $currentCounts.Count)
for ($i = 0; $i -lt $currentCounts.Count; $i++) {
$threadBit = ([int64]1 -shl $i)
$isCore0Thread = (($core0Mask -band $threadBit) -ne 0)
$curVal = [uint64]$currentCounts[$i]
$bootTotal += $curVal
if ($isCore0Thread) { $bootCore0 += $curVal }
if ($curVal -gt $bootPeakVal) {
$bootPeakVal    = $curVal
$bootPeakThread = $i
}
[uint64]$diff = 0
if ($hasValidDelta) {
$prevVal = [uint64]$PreviousCounts[$i]
$diff = if ($curVal -ge $prevVal) { $curVal - $prevVal } else { 0 }
$deltaTotal += $diff
if ($isCore0Thread) { $deltaCore0 += $diff }
if ($diff -gt $deltaPeakVal) {
$deltaPeakVal    = $diff
$deltaPeakThread = $i
}
}
for ($c = 0; $c -lt $coreCount; $c++) {
if (($coreMasks[$c] -band $threadBit) -ne 0) {
$bootByCore[$c] += $curVal
if ($hasValidDelta) { $deltaByCore[$c] += $diff }
break
}
}
}
$bootCore0Pct = if ($bootTotal -gt 0) { [math]::Round(($bootCore0 / $bootTotal) * 100.0, 1) } else { 0.0 }
$bootPeakPct  = if ($bootTotal -gt 0) { [math]::Round(($bootPeakVal / $bootTotal) * 100.0, 1) } else { 0.0 }
if ($hasValidDelta -and $deltaTotal -gt 0) {
$liveCore0Pct = [math]::Round(($deltaCore0 / $deltaTotal) * 100.0, 1)
$hotPct       = [math]::Round(($deltaPeakVal / $deltaTotal) * 100.0, 1)
$hotThreadIdx = $deltaPeakThread
$hasLiveDelta = $true
} else {
$liveCore0Pct = $bootCore0Pct
$hotPct       = $bootPeakPct
$hotThreadIdx = $bootPeakThread
$hasLiveDelta = $false
}
$bootCorePcts = New-Object double[] $coreCount
$liveCorePcts = New-Object double[] $coreCount
$bootParts    = [System.Collections.Generic.List[string]]::new()
$liveParts    = [System.Collections.Generic.List[string]]::new()
for ($c = 0; $c -lt $coreCount; $c++) {
$bPct = if ($bootTotal -gt 0) { [math]::Round(($bootByCore[$c] / $bootTotal) * 100.0, 1) } else { 0.0 }
$lPct = if ($hasLiveDelta -and $deltaTotal -gt 0) { [math]::Round(($deltaByCore[$c] / $deltaTotal) * 100.0, 1) } else { $bPct }
$bootCorePcts[$c] = $bPct
$liveCorePcts[$c] = $lPct
$bootParts.Add(("C{0}:{1,2:0}%" -f $c, [math]::Round($bPct, 0)))
$liveParts.Add(("C{0}:{1,2:0}%" -f $c, [math]::Round($lPct, 0)))
}
return [PSCustomObject]@{
RawCounts      = $currentCounts
HasLiveDelta   = $hasLiveDelta
CoreCount      = $coreCount
Core0SharePct  = $liveCore0Pct
HotThread      = $hotThreadIdx
HotThreadPct   = $hotPct
DpcRatePerSec  = $deltaTotal
BootCore0Pct   = $bootCore0Pct
BootPeakThread = $bootPeakThread
BootPeakPct    = $bootPeakPct
BootTotalDpc   = $bootTotal
BootCorePcts   = $bootCorePcts
LiveCorePcts   = $liveCorePcts
BootCoreLine   = ($bootParts -join " ")
LiveCoreLine   = ($liveParts -join " ")
}
}
function Update-UltixDpcMonitorUI {
param(
[Parameter(Mandatory=$true)][System.Windows.Forms.Label]$TargetLabel,
[Parameter(Mandatory=$true)][hashtable]$State,
[switch]$CompactMode
)
if ($TargetLabel.IsDisposed) { return }
$snap = Get-KernelInterruptSnapshot -PreviousCounts $State.PrevCounts
if ($null -eq $snap) {
$TargetLabel.Text = "BOOT BASELINE | Kernel interrupt telemetry unavailable.`r`nLIVE 1s DELTA | N/A`r`nPER-CORE MAP  | N/A"
return
}
$State.PrevCounts = $snap.RawCounts
$State.LastSnap   = $snap
if ($CompactMode) {
$line1 = "BOOT AVG | C0: $($snap.BootCore0Pct)% | Peak: LP#$($snap.BootPeakThread) ($($snap.BootPeakPct)%)"
if (-not $State.IsRunning) {
$line2 = "LIVE 1s  | [Paused - Click Start below for 1Hz stream]"
$line3 = "CORES AVG| $($snap.BootCoreLine)"
} elseif ($snap.HasLiveDelta) {
$line2 = "LIVE 1s  | C0: $($snap.Core0SharePct)% | Hot : LP#$($snap.HotThread) ($($snap.HotThreadPct)%) | $($snap.DpcRatePerSec)/s"
$line3 = "CORES 1s | $($snap.LiveCoreLine)"
} else {
$line2 = "LIVE 1s  | Sampling 1000ms kernel interrupt delta..."
$line3 = "CORES AVG| $($snap.BootCoreLine)"
}
} else {
$line1 = "BOOT BASELINE | Core 0 Share: $($snap.BootCore0Pct)% | Peak: LP#$($snap.BootPeakThread) ($($snap.BootPeakPct)%) | Total: $($snap.BootTotalDpc.ToString('N0')) DPCs"
if ($snap.HasLiveDelta) {
$line2 = "LIVE 1s DELTA | Core 0 Share: $($snap.Core0SharePct)% | Hot : LP#$($snap.HotThread) ($($snap.HotThreadPct)%) | Rate : $($snap.DpcRatePerSec) DPC/s"
$line3 = "PER-CORE (1s) | $($snap.LiveCoreLine)"
} else {
$line2 = "LIVE 1s DELTA | Sampling kernel interrupt counters (1s window)..."
$line3 = "PER-CORE (AVG)| $($snap.BootCoreLine)"
}
}
$TargetLabel.Text = "$line1`r`n$line2`r`n$line3"
$activeC0 = if (($State.IsRunning -or -not $CompactMode) -and $snap.HasLiveDelta) { $snap.Core0SharePct } else { $snap.BootCore0Pct }
if ($activeC0 -ge 55.0) {
$TargetLabel.ForeColor = [System.Drawing.Color]::OrangeRed
} elseif ($activeC0 -ge 30.0) {
$TargetLabel.ForeColor = [System.Drawing.Color]::Yellow
} else {
$TargetLabel.ForeColor = [System.Drawing.Color]::LightGreen
}
}
function Write-UltixDpcReport {
param([PSCustomObject]$Snapshot = $null)
if ($null -eq $Snapshot -or -not $Snapshot.HasLiveDelta) {
Write-GUI " -> Sampling kernel interrupt counters over a 1000ms window..."
$s1 = Get-KernelInterruptSnapshot
Start-Sleep -Milliseconds 1000
$Snapshot = Get-KernelInterruptSnapshot -PreviousCounts $s1.RawCounts
}
if ($null -eq $Snapshot) { return }
[int64[]]$masks = Get-UltixPhysicalCoreMasks
Write-GUI "=== KERNEL DPC & INTERRUPT DISTRIBUTION REPORT ==="
Write-GUI " -> Global DPC Rate (1s) : $($Snapshot.DpcRatePerSec) DPC/s (Boot: $($Snapshot.BootTotalDpc.ToString('N0')))"
Write-GUI " -> Physical Core 0 Load : $($Snapshot.Core0SharePct)% Live | $($Snapshot.BootCore0Pct)% Boot Avg"
Write-GUI " -> Hottest Thread       : LP#$($Snapshot.HotThread) ($($Snapshot.HotThreadPct)% Live | Boot Peak: LP#$($Snapshot.BootPeakThread))"
Write-GUI " -> Per-Core Map (C# = Physical Core | LP# = Logical Threads):"
for ($c = 0; $c -lt $Snapshot.CoreCount; $c++) {
$m = $masks[$c]
$lpNums = [System.Collections.Generic.List[string]]::new()
for ($b = 0; $b -lt 64; $b++) {
if (($m -band ([int64]1 -shl $b)) -ne 0) { $lpNums.Add(("{0:D2}" -f $b)) }
}
$lpStr = "LP#" + ($lpNums -join ",")
$roleTag = if ($c -eq 0) { "[OS Timer / Default IRQ]" } elseif ($c -eq 1) { "[Core 0 Offload Target]" } else { "[Prime Gaming Core]" }
Write-GUI ("  * C{0} ({1,-8}) | 1s:{2,5:0.0}% | Boot:{3,5:0.0}% {4}" -f $c, $lpStr, $Snapshot.LiveCorePcts[$c], $Snapshot.BootCorePcts[$c], $roleTag)
}
Write-GUI " -> [LEGEND]: Green (<30% C0) = Optimal | Yellow (30-54%) = Moderate"
Write-GUI "    Red (>=55% C0) = Bottleneck (Offload $([char]0x2605) GPU/NIC to C1 in MSI Modal)`n"
}
function Get-HardwareState_WHEA {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$nativeCores = @([WinUltix.CpuTopology]::GetProcessorCores())
[int64[]]$coreMasks = if ($nativeCores.Count -gt 0) {
@($nativeCores | ForEach-Object { [int64]$_.Mask })
} else {
$lpTotal = [Environment]::ProcessorCount
$fbList = [System.Collections.Generic.List[int64]]::new()
for ($i = 0; $i -lt $lpTotal; $i += 2) {
$m = ([int64]1 -shl $i)
if (($i + 1) -lt $lpTotal) { $m = $m -bor ([int64]1 -shl ($i + 1)) }
$fbList.Add($m)
}
@($fbList)
}
$coreCount = $coreMasks.Count
$apicToLp = @{}
$cpuRegRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("HARDWARE\DESCRIPTION\System\CentralProcessor", $false)
if ($null -ne $cpuRegRoot) {
try {
foreach ($lpKeyName in $cpuRegRoot.GetSubKeyNames()) {
if ($lpKeyName -notmatch '^\d+$') { continue }
$lpSub = $cpuRegRoot.OpenSubKey($lpKeyName, $false)
if ($null -ne $lpSub) {
try {
$hwApic = $lpSub.GetValue("~ApicId", $null)
if ($null -eq $hwApic) { $hwApic = $lpSub.GetValue("InitialApicId", $null) }
if ($null -eq $hwApic) { $hwApic = $lpSub.GetValue("ApicId", $null) }
if ($null -ne $hwApic) {
$apicToLp[[int]$hwApic] = [int]$lpKeyName
}
} finally {
$lpSub.Dispose()
}
}
}
} finally {
$cpuRegRoot.Dispose()
}
}
try {
if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
$events = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 500 -ErrorAction Stop)
$totalEvents = $events.Count
$idx = 0
foreach ($evt in $events) {
$idx++
if ($null -ne $UltixSync -and $totalEvents -gt 0 -and ($idx % 10 -eq 0 -or $idx -eq $totalEvents)) {
$UltixSync.Progress = 25 + [int](($idx / $totalEvents) * 75)
}
$apicId   = "N/A"
$coreInfo = ""
$msg      = $evt.Message
$id       = $evt.Id
try {
$xml = [xml]$evt.ToXml()
$xmlApic = ($xml.Event.EventData.Data | Where-Object { $_.Name -match '^(APICId|ProcessorId)$' } | Select-Object -First 1).'#text'
if ($xmlApic -match '^\d+$') { $apicId = $xmlApic }
elseif ($xmlApic -match '^0x([0-9a-fA-F]+)$') { $apicId = [convert]::ToInt32($matches[1], 16).ToString() }
} catch {}
if ($apicId -eq "N/A" -and $msg -match "APIC ID:\s*(\d+)") {
$apicId = $matches[1]
}
if ($apicId -match '^\d+$') {
$rawApic = [int]$apicId
$lpIdx = if ($apicToLp.ContainsKey($rawApic)) { $apicToLp[$rawApic] } else { $rawApic }
$matchedCore = -1
if ($lpIdx -ge 0 -and $lpIdx -lt 64) {
$threadBit = ([int64]1 -shl $lpIdx)
for ($c = 0; $c -lt $coreCount; $c++) {
if (($coreMasks[$c] -band $threadBit) -ne 0) {
$matchedCore = $c
break
}
}
}
if ($matchedCore -ge 0) {
$coreInfo = "(Core $matchedCore / LP#$lpIdx)"
} else {
$coreInfo = "(LP#$lpIdx)"
}
}
$humanReadable = "Unknown Hardware Error"
if ($id -eq 18) {
$humanReadable = "[CPU] Cache/Core Error -> Vcore too low or Curve Optimizer too aggressive!"
} elseif ($id -eq 19) {
$humanReadable = "[IF/SoC] Interconnect Error -> FCLK unstable or VSOC/VDDG too low!"
} elseif ($id -eq 47) {
$humanReadable = "[RAM] Memory Controller -> tREFI/tRFC too tight or VDDQ too low!"
} elseif ($id -in @(1, 17)) {
$humanReadable = "[PCIe] Bus/Link Error -> Check GPU/NVMe PCIe Gen speed, riser, or ASPM!"
} else {
if ($msg -match "Error Type:\s*(.+?)\r?\n") { $humanReadable = $matches[1] }
}
$time = $evt.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")
$results.Add([PSCustomObject]@{
UIDisplayName = "WHEA ID $id | APIC: $apicId"
IsDetected    = $true
Time          = $time
EventID       = $id
ApicID        = "$apicId $coreInfo".Trim()
ErrorType     = $humanReadable
RawMessage    = $msg
})
}
} catch {}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Clear-WHEALogs {
Write-GUI " -> Clearing System Event Log (WHEA Records)..."
try {
$ec = Invoke-UltixExe -FilePath "wevtutil.exe" -Arguments @("cl", "System") -Module "Z7_Hardware"
if ($ec -ne 0) { throw "wevtutil exited with code $ec" }
Write-GUI "    [OK] System log successfully wiped."
return $true
} catch {
Write-GUI "    [!] Failed to clear System log: $($_.Exception.Message)"
return $false
}
}
function Show-WHEAModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(900, 640); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.KeyPreview = $true; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(860, 560)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 10); [void]$localFonts.Add($fDesc)
$fList      = New-Object System.Drawing.Font("Consolas", 10); [void]$localFonts.Add($fList)
$fRawHdr    = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Bold); [void]$localFonts.Add($fRawHdr)
$fRawBox    = New-Object System.Drawing.Font("Consolas", 9.0); [void]$localFonts.Add($fRawBox)
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(725, 40); $lblDesc.Font = $fDesc; $lblDesc.Anchor = 'Top, Left, Right'
$btnRefresh = New-UltixButton -Parent $modal -Text "Scan Now" -X 755 -Y 15 -Width 115 -Height 35 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Top, Right'
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 60)
$listView.Size = New-Object System.Drawing.Size(855, 290)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listView.BorderStyle = "FixedSingle"
$listView.Font = $fList
$listView.Anchor = 'Top, Bottom, Left, Right'
$listView.View = [System.Windows.Forms.View]::Details
$listView.FullRowSelect = $true
$listView.MultiSelect = $false
$listView.GridLines = $false
Enable-UltixDoubleBuffer -Control $listView
$listView.Columns.Add("Time", 170) | Out-Null
$listView.Columns.Add("Event ID", 85) | Out-Null
$listView.Columns.Add("APIC ID", 155) | Out-Null
$listView.Columns.Add("Error Source / Details", 425) | Out-Null
$lblRawHdr = New-Object System.Windows.Forms.Label
$lblRawHdr.Text = "Raw WHEA Event Details (MCA Bank / Transaction Type / Error Source):"
$lblRawHdr.Location = New-Object System.Drawing.Point(15, 358)
$lblRawHdr.Size = New-Object System.Drawing.Size(855, 20)
$lblRawHdr.Font = $fRawHdr
$lblRawHdr.ForeColor = [System.Drawing.Color]::LightSkyBlue
$lblRawHdr.Anchor = 'Bottom, Left, Right'
$txtRawWhea = New-Object System.Windows.Forms.TextBox
$txtRawWhea.Location = New-Object System.Drawing.Point(15, 380)
$txtRawWhea.Size = New-Object System.Drawing.Size(855, 160)
$txtRawWhea.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$txtRawWhea.ForeColor = [System.Drawing.Color]::FromArgb(255, 205, 220, 235)
$txtRawWhea.BorderStyle = "FixedSingle"
$txtRawWhea.Multiline = $true
$txtRawWhea.ReadOnly = $true
$txtRawWhea.WordWrap = $true
$txtRawWhea.ScrollBars = "Vertical"
$txtRawWhea.Font = $fRawBox
$txtRawWhea.Text = "Click any WHEA record above to inspect full raw Event Viewer payload (Ctrl+C to copy)."
$txtRawWhea.Anchor = 'Bottom, Left, Right'
$listView.Add_SelectedIndexChanged({
if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
$rec = $listView.SelectedItems[0].Tag
$rawBody = if (-not [string]::IsNullOrWhiteSpace($rec.RawMessage)) { $rec.RawMessage.Trim() } else { "(No raw Event Viewer message payload attached.)" }
$txtRawWhea.Text = "Time: $($rec.Time) | Event ID: $($rec.EventID) | APIC: $($rec.ApicID)`r`nVerdict: $($rec.ErrorType)`r`n--------------------------------------------------------------------------------`r`n$rawBody"
}
}.GetNewClosure())
$btnClear = New-UltixButton -Parent $modal -Text "Wipe Logs (Prepare for Test)" -X 15 -Y 550 -Width 255 -Height 38 -RGB @(150, 60, 60)
$btnClear.Anchor = 'Bottom, Left'
$btnCopyRaw = New-UltixButton -Parent $modal -Text "Copy Raw Log" -X 280 -Y 550 -Width 155 -Height 38 -RGB @(45, 85, 125)
$btnCopyRaw.Anchor = 'Bottom, Left'
$btnCopyRaw.Add_Click({
if (-not [string]::IsNullOrWhiteSpace($txtRawWhea.Text)) {
try { [System.Windows.Forms.Clipboard]::SetText($txtRawWhea.Text) } catch { }
}
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 750 -Y 550 -Width 120 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Right'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$modal.Add_KeyDown({
param($src, $e)
if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C -and $listView.Focused -and -not [string]::IsNullOrWhiteSpace($txtRawWhea.Text)) {
try { [System.Windows.Forms.Clipboard]::SetText($txtRawWhea.Text) } catch { }
$e.SuppressKeyPress = $true
}
}.GetNewClosure())
$refreshData = ({
$uiModal    = $modal
$uiListView = $listView
$uiRawBox   = $txtRawWhea
$bgEven     = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd      = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$bgAlert    = [System.Drawing.Color]::FromArgb(255, 50, 26, 28)
$uiListView.Items.Clear()
$loadingItem = New-Object System.Windows.Forms.ListViewItem("Scanning...")
[void]$loadingItem.SubItems.Add("---")
[void]$loadingItem.SubItems.Add("---")
[void]$loadingItem.SubItems.Add("Parsing System WHEA Event Log in background Runspace...")
$loadingItem.BackColor = $bgEven
$loadingItem.ForeColor = [System.Drawing.Color]::LightSkyBlue
[void]$uiListView.Items.Add($loadingItem)
$uiRawBox.Text = "Scanning System Event Log for WHEA-Logger records..."
$sb = (Get-Command -Name Get-HardwareState_WHEA).ScriptBlock
$onScanError = ({
param([string]$ErrMsg)
if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }
$uiListView.Items.Clear()
$errItem = New-Object System.Windows.Forms.ListViewItem("ERROR")
[void]$errItem.SubItems.Add("---")
[void]$errItem.SubItems.Add("---")
[void]$errItem.SubItems.Add("WHEA scan failed: $ErrMsg")
$errItem.BackColor = $bgAlert
$errItem.ForeColor = [System.Drawing.Color]::OrangeRed
[void]$uiListView.Items.Add($errItem)
$uiRawBox.Text = "[ERROR] WHEA scan failed:`r`n$ErrMsg"
}.GetNewClosure())
Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable @($btnRefresh, $btnClear) -OnError $onScanError -OnComplete ({
param($output)
Update-Progress 0
if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }
$uiListView.BeginUpdate()
$uiListView.Items.Clear()
[array]$auditData = @($output | Where-Object { $null -ne $_ })
if ($auditData.Count -gt 0) {
$rIdx = 0
foreach ($item in $auditData) {
$rowBg = if (($rIdx % 2) -eq 0) { $bgEven } else { $bgOdd }
$lvItem = New-Object System.Windows.Forms.ListViewItem([string]$item.Time)
$lvItem.BackColor = $rowBg
$lvItem.Tag = $item
$idSub = $lvItem.SubItems.Add([string]$item.EventID)
$idSub.BackColor = $rowBg
$apicSub = $lvItem.SubItems.Add([string]$item.ApicID)
$apicSub.BackColor = $rowBg
if ($item.ApicID -ne "N/A") {
$lvItem.UseItemStyleForSubItems = $false
$apicSub.ForeColor = [System.Drawing.Color]::FromArgb(255, 255, 150, 150)
$apicSub.BackColor = $bgAlert
}
$errSub = $lvItem.SubItems.Add([string]$item.ErrorType)
$errSub.BackColor = $rowBg
$errSub.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
[void]$uiListView.Items.Add($lvItem)
$rIdx++
}
$uiListView.EndUpdate()
$uiListView.Items[0].Selected = $true
} else {
$lvItem = New-Object System.Windows.Forms.ListViewItem("---")
[void]$lvItem.SubItems.Add("---")
[void]$lvItem.SubItems.Add("---")
[void]$lvItem.SubItems.Add("No WHEA errors found. Hardware is perfectly stable.")
$lvItem.BackColor = $bgEven
$lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 145, 230, 165)
[void]$uiListView.Items.Add($lvItem)
$uiListView.EndUpdate()
$uiRawBox.Text = "Zero Microsoft-Windows-WHEA-Logger records found in the System Event Log.`r`nCPU Curve Optimizer, FCLK, DDR5 memory controller, and PCIe links show no logged hardware faults."
}
}.GetNewClosure())
}.GetNewClosure())
&$refreshData
$btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())
$btnClear.Add_Click({
if (Clear-WHEALogs) {
&$refreshData
[void][System.Windows.Forms.MessageBox]::Show("System Event Log wiped. Ready for next stability test.", "Logs Cleared", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
} else {
[void][System.Windows.Forms.MessageBox]::Show("Failed to clear the System Event Log (wevtutil returned an error).`r`n`r`nCheck the Main Log or Expert Console for details.", "Clear Logs Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
}
}.GetNewClosure())
$modal.Controls.AddRange(@($lblDesc, $listView, $lblRawHdr, $txtRawWhea))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Get-UsbTopologyMap {
param([bool]$IncludeRawHubs = $false)
$controllers = [System.Collections.Generic.List[PSCustomObject]]::new()
$nativeCores = @([WinUltix.CpuTopology]::GetProcessorCores())
[uint64[]]$coreMasksU64 = if ($nativeCores.Count -gt 0) {
@($nativeCores | ForEach-Object { [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$_.Mask), 0) })
} else {
@([uint64]3, [uint64]12)
}
[uint64]$core0Mask = if ($coreMasksU64.Count -ge 1) { $coreMasksU64[0] } else { [uint64]3 }
$pciRoot  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
$enumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
if ($null -eq $pciRoot) {
if ($null -ne $enumRoot) { $enumRoot.Dispose() }
return @()
}
try {
foreach ($venName in $pciRoot.GetSubKeyNames()) {
$venKey = $pciRoot.OpenSubKey($venName, $false)
if ($null -eq $venKey) { continue }
try {
foreach ($instName in $venKey.GetSubKeyNames()) {
$instKey = $venKey.OpenSubKey($instName, $false)
if ($null -eq $instKey) { continue }
try {
$svcVal = [string]$instKey.GetValue("Service", "")
if ($svcVal -notmatch '^(?i)(USBXHCI|USB4|usbehci)$') { continue }
$instanceId = "PCI\$venName\$instName"
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }
$rawDescAttr = [string]$instKey.GetValue("DeviceDesc", "")
$rawFriendly = [string]$instKey.GetValue("FriendlyName", "")
$rawCtrlName = if ($rawDescAttr -match '^@usbxhci\.inf,') { $rawDescAttr } elseif (-not [string]::IsNullOrWhiteSpace($rawFriendly)) { $rawFriendly } else { $rawDescAttr }
$ctrlName    = Format-UltixDeviceName -RawName $rawCtrlName
$locInfo = [string]$instKey.GetValue("LocationInformation", "")
$bdfTag  = ""
if ($locInfo -match '\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)\)\s*$' -or $locInfo -match '(\d+)\D+(\d+)\D+(\d+)\s*$') {
$bdfTag = ("B{0:X2}:{1:X2}.{2}" -f [int]$matches[1], [int]$matches[2], [int]$matches[3])
}
$parents = @([WinUltix.PnpTree]::GetParentChain($instanceId))
$pciBridgeHops = @($parents | Where-Object { $_ -like "PCI\*" }).Count
$hopLabel = if ($pciBridgeHops -eq 1) { "1 PCIe Hop" } else { "$pciBridgeHops PCIe Hops" }
$routeRank = 2
$routingBadge = if ($venName -match 'DEV_43[A-F0-9]{2}' -or $ctrlName -match '(?i)Chipset') {
$routeRank = 2
if ($pciBridgeHops -ge 3) { "[CHIPSET PCH (Daisy-Chained / $pciBridgeHops Hops)]" }
else { "[CHIPSET PCH ($hopLabel)]" }
} elseif ($venName -match 'VEN_8086' -and $pciBridgeHops -eq 0 -and $ctrlName -notmatch '(?i)(USB4|Thunderbolt)') {
$routeRank = 1
"[INTEL PCH INTEGRATED (DMI Link - 0 Bridge Hops)]"
} elseif ($pciBridgeHops -le 1) {
$routeRank = 0
$hopTxt = if ($pciBridgeHops -eq 1) { "1 PCIe Hop" } else { "0 Bridge Hops" }
"[CPU DIRECT SoC LANES ($hopTxt - Lowest Latency)]"
} else {
$routeRank = 2
"[SECONDARY / PCH BRIDGE ($hopLabel)]"
}
$msiOn = $false
$msiKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\MessageSignaledInterruptProperties", $false)
if ($null -ne $msiKey) {
try { $msiOn = ($msiKey.GetValue("MSISupported", $null) -eq 1) } finally { $msiKey.Dispose() }
}
$irqTag = "Core 0 (Default)"
$affKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\Affinity Policy", $false)
if ($null -ne $affKey) {
try {
$devPol = $affKey.GetValue("DevicePolicy", $null)
$rawMaskObj = $affKey.GetValue("AssignmentSetOverride", $null)
if ($devPol -eq 5) {
$irqTag = "Spread (All Cores)"
} elseif ($devPol -eq 4 -and $null -ne $rawMaskObj) {
[uint64]$mVal = 0
if ($rawMaskObj -is [byte[]]) {
for ($b = 0; $b -lt [math]::Min(8, $rawMaskObj.Length); $b++) {
$mVal = $mVal -bor ([uint64]$rawMaskObj[$b] -shl ($b * 8))
}
} elseif ($rawMaskObj -is [int] -or $rawMaskObj -is [long] -or $rawMaskObj -is [uint32] -or $rawMaskObj -is [uint64]) {
$mVal = [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$rawMaskObj), 0)
}
if ($mVal -gt 0) {
$cHint = ""
for ($cIdx = 0; $cIdx -lt $coreMasksU64.Count; $cIdx++) {
$cm = $coreMasksU64[$cIdx]
if (($mVal -band $cm) -eq $mVal) {
$cHint = if ($cIdx -eq 0) { " (C0)" } else { " (C$cIdx Offloaded)" }
break
}
}
if ([string]::IsNullOrEmpty($cHint)) {
$hitCores = [System.Collections.Generic.List[string]]::new()
for ($cIdx = 0; $cIdx -lt $coreMasksU64.Count; $cIdx++) {
if (($mVal -band $coreMasksU64[$cIdx]) -ne 0) { $hitCores.Add("C$cIdx") }
}
if ($hitCores.Count -gt 0) {
$offSuffix = if (($mVal -band $core0Mask) -eq 0) { " Offloaded" } else { "" }
$cHint = " ($($hitCores -join '+')$offSuffix)"
}
}
$irqTag = "0x$($mVal.ToString('X'))$cHint"
}
}
} finally {
$affKey.Dispose()
}
}
$descendants  = @([WinUltix.PnpTree]::GetDescendants($instanceId))
$endpoints    = [System.Collections.Generic.List[PSCustomObject]]::new()
$hubNames     = [System.Collections.Generic.List[string]]::new()
$hasMouse            = $false
$hasAudio            = $false
$hasCam              = $false
$hasStorage          = $false
$hasVr               = $false
$hasThrottledStorage = $false
$throttledLabel      = ""
$mouseLabel          = ""
$mouseIsHighSpeed    = $false
$audioLabel          = ""
$storageLabel        = ""
$conflictList        = [System.Collections.Generic.List[string]]::new()
$seenEpKeys          = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$rootHubInfo  = $null
$hubSpeedMap  = @{}
$physDevices  = [System.Collections.Generic.List[PSCustomObject]]::new()
$currentPhys  = $null
foreach ($entry in $descendants) {
$parts = $entry -split '\|', 2
if ($parts.Count -lt 2) { continue }
$depth = [int]$parts[0]
$devId = $parts[1]
foreach ($staleDepth in @($hubSpeedMap.Keys)) {
if ($staleDepth -ge $depth) {
[void]$hubSpeedMap.Remove($staleDepth)
}
}
if ($devId -match '^(?i)(BTHENUM|BTHLE|SWD|MMDEVAPI)\\') { continue }
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($devId) -ne 0) { continue }
if ($devId -match '^USB\\ROOT_HUB') {
$rootHubInfo = [WinUltix.UsbProberV2]::ProbeHub($devId)
$hubSpeedMap[$depth] = if ($null -ne $rootHubInfo -and $null -ne $rootHubInfo.PortSpeeds) { $rootHubInfo.PortSpeeds } else { @{} }
continue
}
if ($null -eq $enumRoot) { continue }
$dKey = $enumRoot.OpenSubKey($devId, $false)
if ($null -eq $dKey) { continue }
$dRawDesc = ""
$dFriend  = ""
$dSvc     = ""
$dCls     = ""
$dLoc     = ""
$dAddrObj = $null
try {
$dRawDesc = [string]$dKey.GetValue("DeviceDesc", "")
$dFriend  = [string]$dKey.GetValue("FriendlyName", "")
$dSvc     = [string]$dKey.GetValue("Service", "")
$dCls     = [string]$dKey.GetValue("Class", "")
$dLoc     = [string]$dKey.GetValue("LocationInformation", "")
$dAddrObj = $dKey.GetValue("Address", $null)
} finally {
$dKey.Dispose()
}
$rawDName = if ($dRawDesc -match '^@(usb|input|keyboard|msmouse|usbhub3|hidclass|hidserv)\.inf,') { $dRawDesc } elseif (-not [string]::IsNullOrWhiteSpace($dFriend)) { $dFriend } else { $dRawDesc }
$dName    = Format-UltixDeviceName -RawName $rawDName
$busDesc  = if ($devId -match '^USB\\') { [WinUltix.UsbProberV2]::GetBusReportedDesc($devId) } else { "" }
if ($dSvc -match '^(?i)(USBHUB3|usbhub)$') {
$subHub = [WinUltix.UsbProberV2]::ProbeHub($devId)
$hubSpeedMap[$depth] = if ($null -ne $subHub -and $null -ne $subHub.PortSpeeds) { $subHub.PortSpeeds } else { @{} }
}
$parentHubDepth = $depth - 1
$isDirectChildOfHub = $hubSpeedMap.ContainsKey($parentHubDepth)
$isPhysicalUsbNode  = (
$isDirectChildOfHub -and
$devId -match '^USB\\(?!ROOT_HUB)[^\\]+\\[^\\]+$' -and
$devId -notmatch '(?i)&MI_' -and
(-not [string]::IsNullOrWhiteSpace($dSvc))
)
if ($isPhysicalUsbNode) {
$rawAddr = 0L
if ($null -ne $dAddrObj) {
try { $rawAddr = [int64]$dAddrObj } catch { $rawAddr = 0L }
}
$portNum = if ($rawAddr -ge 1 -and $rawAddr -le 255) {
[int]$rawAddr
} elseif ($dLoc -match 'Port_#0*(\d+)') {
[int]$matches[1]
} else { 0 }
$negSpeed = ""
$parentSpeedTable = $hubSpeedMap[$parentHubDepth]
if ($portNum -gt 0 -and $null -ne $parentSpeedTable -and $parentSpeedTable.ContainsKey($portNum)) {
$negSpeed = [string]$parentSpeedTable[$portNum]
}
$currentPhys = [PSCustomObject]@{
Depth       = $depth
DevId       = $devId
PortNumber  = $portNum
LinkSpeed   = $negSpeed
BusName     = $busDesc
BaseName    = $dName
BaseService = $dSvc
BaseClass   = $dCls
Children    = [System.Collections.Generic.List[PSCustomObject]]::new()
}
$physDevices.Add($currentPhys)
} elseif ($null -ne $currentPhys -and $depth -gt $currentPhys.Depth) {
$currentPhys.Children.Add([PSCustomObject]@{
Depth   = $depth
DevId   = $devId
Name    = $dName
BusName = $busDesc
Service = $dSvc
Class   = $dCls
})
}
}
foreach ($phys in $physDevices) {
$epInfo    = Resolve-UltixUsbEndpointInfo -PhysDevice $phys
$bestName  = $epInfo.BestName
$role      = $epInfo.Role
$activeSvc = $epInfo.ActiveService
$isHub     = $epInfo.IsHub
if ($epInfo.IsStorage) {
$hasStorage = $true
if ([string]::IsNullOrEmpty($storageLabel)) { $storageLabel = $bestName }
$conflictList.Add("Storage: $bestName")
if ($epInfo.IsThrottledStorage) {
$hasThrottledStorage = $true
$throttledLabel = "$bestName ($($phys.LinkSpeed))"
}
} elseif ($epInfo.IsVr) {
$hasVr = $true
} elseif ($epInfo.IsAudio) {
$hasAudio = $true
if ([string]::IsNullOrEmpty($audioLabel)) { $audioLabel = $bestName }
$conflictList.Add("DAC: $bestName")
} elseif ($epInfo.IsCam) {
$hasCam = $true
$conflictList.Add("Cam: $bestName")
} elseif ($epInfo.IsMouse) {
$hasMouse = $true
$mouseLabel = $bestName
if ($epInfo.MouseIsHighSpeed) { $mouseIsHighSpeed = $true }
}
$portBadge = if ($phys.PortNumber -gt 0) {
$pPrefix = if ($phys.Depth -le 2) { "Port #$($phys.PortNumber)" } else { "Hub Port #$($phys.PortNumber)" }
if ($phys.LinkSpeed) { " [$pPrefix | $($phys.LinkSpeed)]" } else { " [$pPrefix]" }
} else { "" }
if ($isHub) {
$hubNames.Add($bestName)
if (-not $IncludeRawHubs) { continue }
}
$dedupKey = "$role|$bestName|$($phys.PortNumber)|$($phys.Depth)"
if (-not $seenEpKeys.Add($dedupKey)) { continue }
$endpoints.Add([PSCustomObject]@{
Role       = $role
Name       = "$bestName$portBadge"
InstanceId = $phys.DevId
Service    = $activeSvc
Depth      = $phys.Depth
})
}
if (-not $IncludeRawHubs -and $hubNames.Count -gt 0) {
$uniqueHubs = @($hubNames | Select-Object -Unique) -join ", "
$endpoints.Add([PSCustomObject]@{
Role       = "[ONBOARD HUBS]"
Name       = "$($hubNames.Count)x Passive USB 2.0/3.x Port Splitters ($uniqueHubs)"
InstanceId = "HUB_SUMMARY"
Service    = "0% DMA Load"
Depth      = 99
})
}
$portMapSummary = if ($venName -match 'DEV_15B8') {
"1 Internal SoC Line (USB 2.0 480 Mbps - Unrouted on Desktop PCB)"
} elseif ($null -ne $rootHubInfo -and $rootHubInfo.TotalPorts -gt 0) {
$ssLabel = if ($ctrlName -match '(?i)(USB4|40G)' -or $venName -match 'DEV_2426') {
"USB4 40 Gbps"
} elseif ($rootHubInfo.SsPlusPorts -gt 0 -or $ctrlName -match '(?i)(3\.2|3\.1)') {
"USB 3.x SuperSpeed (5/10/20 Gbps)"
} else {
"USB 3.0 SuperSpeed (5 Gbps)"
}
"$($rootHubInfo.TotalPorts) Logical Lines ($($rootHubInfo.Usb3Ports)x $ssLabel + $($rootHubInfo.Usb2Ports)x USB 2.0 High-Speed [480 Mbps] | Active: $($rootHubInfo.ActivePorts))"
} else {
"Root Hub port descriptor unavailable"
}
$isChipsetOrBridge = ($routeRank -eq 2)
$statusAdvice = "Optimal Isolation"
$severity     = "Green"
if ($hasMouse -and ($hasAudio -or $hasCam -or $hasStorage)) {
$confTargets  = ($conflictList | Select-Object -Unique) -join ", "
$statusAdvice = "[!] CONTENTION: Mouse ($mouseLabel) shares XHCI bus with $confTargets!"
$severity     = "Red"
} elseif ($hasAudio -and $hasStorage) {
$statusAdvice = "[*] Notice: Audio DAC ($audioLabel) shares XHCI bus with Storage ($storageLabel) - move Storage to another controller"
$severity     = "Yellow"
} elseif ($hasVr -and $isChipsetOrBridge) {
$statusAdvice = "[*] Notice: VR HMD is on Chipset PCH ($hopLabel) - move to CPU Direct lanes for stable bandwidth"
$severity     = "Yellow"
} elseif ($hasMouse -and $isChipsetOrBridge -and $pciBridgeHops -ge 2) {
$statusAdvice = "[*] Notice: Mouse ($mouseLabel) is on multi-hop Chipset PCH ($hopLabel) - move to CPU Direct lanes"
$severity     = "Yellow"
} elseif ($hasMouse -and $isChipsetOrBridge -and $pciBridgeHops -le 1) {
if ($mouseIsHighSpeed) {
$statusAdvice = "[*] Notice: High-Speed 4K/8KHz-capable Mouse on 1-Hop PCH - CPU Direct lanes preferred"
$severity     = "Yellow"
} else {
$statusAdvice = "Optimal Isolation (1-Hop PCH - Low Latency for 1KHz HID; CPU Direct optional)"
$severity     = "Green"
}
} elseif ($hasThrottledStorage) {
$statusAdvice = "[*] Notice: USB Storage [$throttledLabel] is running at USB 2.0 speed - move to a SuperSpeed port/cable"
$severity     = "Yellow"
} elseif ($endpoints.Count -eq 0) {
if ($venName -match 'DEV_15B8') {
$statusAdvice = "[Internal SoC USB 2.0 Node - Unrouted on Desktop PCB]"
} else {
$statusAdvice = "[Idle Root Hub - Free Ports Available]"
}
$severity = "Gray"
}
$controllers.Add([PSCustomObject]@{
ControllerName     = $ctrlName
BdfTag             = $bdfTag
InstanceId         = $instanceId
RoutingBadge       = $routingBadge
PortSummary        = $portMapSummary
RouteRank          = $routeRank
PciHops            = $pciBridgeHops
MsiEnabled         = $msiOn
IrqAffinity        = $irqTag
Endpoints          = @($endpoints)
Advice             = $statusAdvice
Severity           = $severity
HasAudioStorageMix = ($hasAudio -and $hasStorage -and -not $hasMouse)
AudioLabel         = $audioLabel
StorageLabel       = $storageLabel
})
} catch {
$controllers.Add([PSCustomObject]@{
ControllerName     = "PCI\$venName\$instName"
BdfTag             = ""
InstanceId         = "PCI\$venName\$instName"
RoutingBadge       = "[PROBE WARNING]"
PortSummary        = "Controller probe error: $($_.Exception.Message)"
RouteRank          = 99
PciHops            = 99
MsiEnabled         = $false
IrqAffinity        = "Unknown"
Endpoints          = @()
Advice             = "[!] Failed to enumerate this USB controller node"
Severity           = "Yellow"
HasAudioStorageMix = $false
AudioLabel         = ""
StorageLabel       = ""
})
} finally {
$instKey.Dispose()
}
}
} finally {
$venKey.Dispose()
}
}
} finally {
$pciRoot.Dispose()
if ($null -ne $enumRoot) { $enumRoot.Dispose() }
}
$usableCtrlCount = @($controllers | Where-Object { $_.InstanceId -notmatch 'DEV_15B8' }).Count
if ($usableCtrlCount -le 2) {
foreach ($c in $controllers) {
if ($c.HasAudioStorageMix) {
$c.Advice = "[*] Shared Bus (2-Ctrl Board): Audio DAC ($($c.AudioLabel)) + Storage ($($c.StorageLabel)) - avoid heavy disk I/O during playback"
}
}
}
return @($controllers | Sort-Object RouteRank, PciHops, BdfTag, ControllerName)
}
function Show-UsbTopologyModal {
$modal = New-Object System.Windows.Forms.Form
$modal.Text = "WinUltix - USB XHCI Root-Hub Topology & Contention Mapper"
$modal.Size = New-Object System.Drawing.Size(940, 680)
$modal.MinimumSize = New-Object System.Drawing.Size(940, 580)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "Sizable"
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fUi        = New-Object System.Drawing.Font("Segoe UI", 9.5); [void]$localFonts.Add($fUi)
$fMap       = New-Object System.Drawing.Font("Consolas", 9.8); [void]$localFonts.Add($fMap)
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = "Maps every physical USB XHCI controller back to the PCIe Root Complex. Keep 4K/8KHz mice and VR headsets on [CPU DIRECT SoC LANES] and isolate them from USB Audio DACs or external SSDs."
$lblDesc.Location = New-Object System.Drawing.Point(15, 12)
$lblDesc.Size = New-Object System.Drawing.Size(895, 36)
$lblDesc.Font = $fUi
$lblDesc.Anchor = 'Top, Left, Right'
$rtbMap = New-Object System.Windows.Forms.RichTextBox
$rtbMap.Location = New-Object System.Drawing.Point(15, 52)
$rtbMap.Size = New-Object System.Drawing.Size(895, 525)
$rtbMap.BackColor = [System.Drawing.Color]::FromArgb(255, 18, 18, 18)
$rtbMap.ForeColor = [System.Drawing.Color]::LightGray
$rtbMap.BorderStyle = "FixedSingle"
$rtbMap.ReadOnly = $true
$rtbMap.Font = $fMap
$rtbMap.Anchor = 'Top, Bottom, Left, Right'
$chkShowHubs = New-Object System.Windows.Forms.CheckBox
$chkShowHubs.Text = "Show Raw USB Hub Nodes"
$chkShowHubs.Location = New-Object System.Drawing.Point(440, 595)
$chkShowHubs.Size = New-Object System.Drawing.Size(210, 24)
$chkShowHubs.ForeColor = [System.Drawing.Color]::LightGray
$chkShowHubs.Font = $fUi
$chkShowHubs.Anchor = 'Bottom, Left'
$chkShowHubs.Checked = $false
$appendColored = ({
param([string]$Text, [System.Drawing.Color]$Color)
$rtbMap.SelectionStart  = $rtbMap.TextLength
$rtbMap.SelectionLength = 0
$rtbMap.SelectionColor  = $Color
$rtbMap.AppendText($Text)
}.GetNewClosure())
$btnRefresh = New-UltixButton -Parent $modal -Text "Rescan USB Tree (Live)" -X 15 -Y 590 -Width 200 -Height 35 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Bottom, Left'
$btnExportLog = New-UltixButton -Parent $modal -Text "Print Map to Main Log" -X 225 -Y 590 -Width 200 -Height 35 -RGB @(50, 110, 70)
$btnExportLog.Anchor = 'Bottom, Left'
$btnExportLog.Add_Click({
Write-GUI "=== USB XHCI ROOT-HUB & PCIE TOPOLOGY MAP ==="
foreach ($line in ($rtbMap.Text -split '\r?\n')) {
if (-not [string]::IsNullOrWhiteSpace($line) -and $line -notmatch '^===') {
Write-GUI "  $line"
}
}
Write-GUI ""
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 790 -Y 590 -Width 120 -Height 35 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Right'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$renderTopologyAsync = ({
$ctxModal  = $modal
$ctxRtb    = $rtbMap
$ctxChk    = $chkShowHubs
$ctxAppend = $appendColored
$ctxCtrls  = @($btnRefresh, $btnExportLog, $chkShowHubs)
if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }
$ctxRtb.Clear()
& $ctxAppend "Probing USB XHCI controllers, PCIe bridge hops & IOCTL root-hub port speeds in background..." ([System.Drawing.Color]::LightSkyBlue)
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$sb = (Get-Command -Name Get-UsbTopologyMap).ScriptBlock
$onScanError = ({
param([string]$ErrMsg)
$sw.Stop()
if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }
$ctxRtb.Clear()
& $ctxAppend "[ERROR] USB XHCI Topology scan failed:`r`n$ErrMsg`r`n" ([System.Drawing.Color]::OrangeRed)
}.GetNewClosure())
Invoke-AsyncTask -ScriptBlock $sb -Arguments @($ctxChk.Checked) -ControlsToDisable $ctxCtrls -OnError $onScanError -OnComplete ({
param($output)
$sw.Stop()
Update-Progress 0
if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }
$ctxRtb.Clear()
$scanMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
& $ctxAppend "================================================================================`r`n" ([System.Drawing.Color]::FromArgb(255, 70, 70, 70))
& $ctxAppend ("QUICK WIRING GUIDE & HOW TO READ THIS TOPOLOGY MAP (Scan Time: {0:0.0} ms):`r`n" -f $scanMs) ([System.Drawing.Color]::Gold)
& $ctxAppend "  1. [CPU DIRECT SoC] : Wired straight to CPU silicon (1 Hop). Best for 4K/8KHz Mice & VR.`r`n" ([System.Drawing.Color]::Cyan)
& $ctxAppend "  2. [CHIPSET / DMI]  : Routed via motherboard chipset. Ideal for USB Audio DACs, Keyboards & Drives.`r`n" ([System.Drawing.Color]::LightSkyBlue)
& $ctxAppend "  3. XHCI Isolation   : NEVER share one controller between an 8KHz Mouse and an Audio DAC or USB Drive.`r`n" ([System.Drawing.Color]::LightGreen)
& $ctxAppend "  4. Logical Lines    : Every physical USB 3.x port contains 2 logical lines (1x SuperSpeed + 1x USB 2.0).`r`n" ([System.Drawing.Color]::Silver)
& $ctxAppend "  5. Onboard Hubs/MCU : Passive PCB splitters (ASM107x) & static RGB (AURA) do NOT disturb Audio DACs.`r`n" ([System.Drawing.Color]::DarkGray)
$map = @($output | Where-Object { $null -ne $_ })
if ($map.Count -eq 0) {
& $ctxAppend "`r`n[!] No active USB XHCI/EHCI controllers detected.`r`n" ([System.Drawing.Color]::Orange)
return
}
$idx = 0
foreach ($ctrl in $map) {
$idx++
$hdrColor = if ($ctrl.RoutingBadge -match "CPU DIRECT") { [System.Drawing.Color]::Cyan } else { [System.Drawing.Color]::LightSkyBlue }
& $ctxAppend "================================================================================`r`n" ([System.Drawing.Color]::FromArgb(255, 70, 70, 70))
$bdfHeader = if (-not [string]::IsNullOrWhiteSpace($ctrl.BdfTag)) { " [$($ctrl.BdfTag)]" } else { "" }
& $ctxAppend "CONTROLLER #$idx$bdfHeader : $($ctrl.ControllerName)`r`n" $hdrColor
& $ctxAppend "  PCIe Routing : $($ctrl.RoutingBadge)`r`n" $hdrColor
& $ctxAppend "  PCI ID & IRQ : $($ctrl.InstanceId) | MSI: $(if($ctrl.MsiEnabled){'ON'}else{'OFF'}) | IRQ: $($ctrl.IrqAffinity)`r`n" ([System.Drawing.Color]::Silver)
& $ctxAppend "  Root Hub Map : $($ctrl.PortSummary)`r`n" ([System.Drawing.Color]::LightSkyBlue)
$advColor = switch ($ctrl.Severity) {
"Red"    { [System.Drawing.Color]::OrangeRed; break }
"Yellow" { [System.Drawing.Color]::Gold;      break }
"Green"  { [System.Drawing.Color]::LightGreen; break }
default  { [System.Drawing.Color]::DarkGray;  break }
}
& $ctxAppend "  Assessment   : $($ctrl.Advice)`r`n" $advColor
if ($ctrl.Endpoints.Count -gt 0) {
& $ctxAppend "  Connected Endpoints:`r`n" ([System.Drawing.Color]::White)
foreach ($ep in $ctrl.Endpoints) {
$epColor = switch -Wildcard ($ep.Role) {
"*MOUSE*"   { [System.Drawing.Color]::LightGreen; break }
"*AUDIO*"   { [System.Drawing.Color]::Violet;     break }
"*VR*"      { [System.Drawing.Color]::Cyan;       break }
"*STORAGE*" { [System.Drawing.Color]::Orange;     break }
"*ONBOARD*" { [System.Drawing.Color]::DarkGray;   break }
"*HUB*"     { [System.Drawing.Color]::DarkGray;   break }
default     { [System.Drawing.Color]::LightGray;  break }
}
& $ctxAppend ("    +-- {0,-15} {1} ({2})`r`n" -f $ep.Role, $ep.Name, $ep.Service) $epColor
}
} else {
& $ctxAppend "    +-- (No active external USB endpoints attached)`r`n" ([System.Drawing.Color]::DarkGray)
}
& $ctxAppend "`r`n" ([System.Drawing.Color]::LightGray)
}
$ctxRtb.SelectionStart = 0
$ctxRtb.ScrollToCaret()
}.GetNewClosure())
}.GetNewClosure())
$chkShowHubs.Add_CheckedChanged({ &$renderTopologyAsync }.GetNewClosure())
$btnRefresh.Add_Click({ &$renderTopologyAsync }.GetNewClosure())
$modal.Controls.AddRange(@($lblDesc, $rtbMap, $chkShowHubs))
&$renderTopologyAsync
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Get-HardwareState_IRQ {
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
[int64[]]$coreMasks = Get-UltixPhysicalCoreMasks
[uint64]$core0Mask  = if ($coreMasks.Count -ge 1) { [uint64]$coreMasks[0] } else { 3 }
$pciRoot   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
$enumRoot  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
$svcRoot   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
$classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class", $false)
if ($null -eq $pciRoot) {
if ($null -ne $enumRoot)  { $enumRoot.Dispose() }
if ($null -ne $svcRoot)   { $svcRoot.Dispose() }
if ($null -ne $classRoot) { $classRoot.Dispose() }
return @()
}
$svcBinaryCache = @{}
try {
foreach ($venName in $pciRoot.GetSubKeyNames()) {
$venKey = $pciRoot.OpenSubKey($venName, $false)
if ($null -eq $venKey) { continue }
try {
foreach ($instName in $venKey.GetSubKeyNames()) {
$instanceId = "PCI\$venName\$instName"
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }
$instKey = $venKey.OpenSubKey($instName, $false)
if ($null -eq $instKey) { continue }
try {
$msiKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\MessageSignaledInterruptProperties", $false)
if ($null -eq $msiKey) { continue }
$msiVal = $null
try {
$msiVal = $msiKey.GetValue("MSISupported", $null)
} finally {
$msiKey.Dispose()
}
$rawDescAttr = [string]$instKey.GetValue("DeviceDesc", "")
$rawFriendly = [string]$instKey.GetValue("FriendlyName", "")
$rawDevName  = if ($rawDescAttr -match '^@(usbxhci|hdaudbus|hdaudio|stornvme|mshdc)\.inf,') { $rawDescAttr } elseif (-not [string]::IsNullOrWhiteSpace($rawFriendly)) { $rawFriendly } else { $rawDescAttr }
$devName = Format-UltixDeviceName -RawName $rawDevName
$svcName  = [string]$instKey.GetValue("Service", "")
$devClass = [string]$instKey.GetValue("Class", "")
$clsGuid  = [string]$instKey.GetValue("ClassGUID", "")
$locInfo  = [string]$instKey.GetValue("LocationInformation", "")
$isMsiEnabled = ($msiVal -eq 1)
$bdfTag = ""
if ($locInfo -match '\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)\)\s*$') {
$bdfTag = ("B{0:X2}:{1:X2}.{2}" -f [int]$matches[1], [int]$matches[2], [int]$matches[3])
}
$etwModuleKey = ""
$drvTag       = "N/A (Bus)"
if (-not [string]::IsNullOrWhiteSpace($svcName)) {
$etwModuleKey = $svcName.ToLowerInvariant()
$drvTag       = "$etwModuleKey.sys"
if ($null -ne $svcRoot) {
if (-not $svcBinaryCache.ContainsKey($svcName)) {
$resolvedMod = $svcName.ToLowerInvariant()
$sKey = $svcRoot.OpenSubKey($svcName, $false)
if ($null -ne $sKey) {
try {
$imgPath = [string]$sKey.GetValue("ImagePath", "")
if ($imgPath -match '(?i)([^\\]+\.sys)\b') {
$resolvedMod = [System.IO.Path]::GetFileNameWithoutExtension($matches[1]).ToLowerInvariant()
}
} finally {
$sKey.Dispose()
}
}
$svcBinaryCache[$svcName] = $resolvedMod
}
$etwModuleKey = $svcBinaryCache[$svcName]
$drvTag       = "$etwModuleKey.sys"
}
}
$prioVal   = $null
$policyVal = $null
[byte[]]$maskBytes = $null
$affKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\Affinity Policy", $false)
if ($null -ne $affKey) {
try {
$prioVal   = $affKey.GetValue("InterruptPriority", $null)
$policyVal = $affKey.GetValue("DevicePolicy", $null)
$maskBytes = $affKey.GetValue("AssignmentSetOverride", $null)
} finally {
$affKey.Dispose()
}
}
$prioLabel = switch ($prioVal) {
1 { "Low" }
2 { "Normal" }
3 { "High" }
default { "Default" }
}
$affLabel = "Default"
[uint64]$maskInt = 0
if ($policyVal -eq 4 -and $null -ne $maskBytes -and $maskBytes.Length -ge 1) {
for ($b = 0; $b -lt [math]::Min(8, $maskBytes.Length); $b++) {
$maskInt = $maskInt -bor ([uint64]$maskBytes[$b] -shl ($b * 8))
}
$coreHint = ""
for ($cIdx = 0; $cIdx -lt $coreMasks.Count; $cIdx++) {
$cm = [uint64]$coreMasks[$cIdx]
if ($maskInt -ne 0 -and (($maskInt -band $cm) -eq $maskInt)) {
$coreHint = " (C$cIdx)"
break
}
}
if ([string]::IsNullOrEmpty($coreHint) -and ($maskInt -band $core0Mask) -ne 0) {
$coreHint = " (C0+)"
}
$affLabel = "0x$($maskInt.ToString('X'))$coreHint"
} elseif ($policyVal -eq 5) {
$affLabel = "Spread"
}
$isOnCore0 = ($policyVal -ne 5) -and (($policyVal -ne 4) -or (($maskInt -band $core0Mask) -ne 0))
$isGpu     = ($devClass -match '^(?i)Display$' -or $clsGuid -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(nvlddmkm|amdkmdag|amdwddmg|igfx|igfxn)$' -or $devName -match '(?i)(GeForce|Radeon|Arc |HD Graphics|UHD Graphics|Iris)')
$isNic     = ($devClass -match '^(?i)Net$' -or $clsGuid -match '(?i)4d36e972-e325-11ce-bfc1-08002be10318' -or $devName -match '(?i)(Ethernet|GbE|Network|Wi-Fi|WiFi|Wireless|802\.11|I219|I225|I226|Killer|Realtek PCI|AQtion|ConnectX)')
$isUsb     = ($devClass -match '^(?i)USB$' -or $clsGuid -match '(?i)36fc9e60-c465-11cf-8056-444553540000' -or $svcName -match '^(?i)(USBXHCI|USB4|usbuhci|usbehci)$' -or $devName -match '(?i)(eXtensible Host|Enhanced Host|USB4)')
$isStorage = ($policyVal -eq 5 -or $clsGuid -match '(?i)(4d36e96a|4d36e97b)-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(stornvme|secnvme|storahci|iaStor)' -or $devName -match '(?i)(NVM Express|SATA AHCI)')
$isAudio   = ($devClass -match '^(?i)(MEDIA|Sound)$' -or $clsGuid -match '(?i)4d36e96c-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(HDAudBus|IntcAzAudAddService|IntcOED)$' -or $devName -match '(?i)High Definition Audio')
if ($isStorage -and $null -ne $enumRoot) {
$diskNames = [System.Collections.Generic.List[string]]::new()
foreach ($descEntry in ([WinUltix.PnpTree]::GetDescendants($instanceId))) {
$childId = ($descEntry -split '\|', 2)[1]
if ([string]::IsNullOrWhiteSpace($childId)) { continue }
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($childId) -ne 0) { continue }
$childKey = $enumRoot.OpenSubKey($childId, $false)
if ($null -ne $childKey) {
try {
$cClass = [string]$childKey.GetValue("Class", "")
$cGuid  = [string]$childKey.GetValue("ClassGUID", "")
$cSvc   = [string]$childKey.GetValue("Service", "")
$isDiskNode = (
$cClass  -match '^(?i)(DiskDrive|StorageDisks|NvmeDisk)$' -or
$cGuid   -match '(?i)(4d36e967-e325-11ce-bfc1-08002be10318|75416e63-5912-4dfa-ae8f-3efaccaffb14)' -or
$cSvc    -match '^(?i)(disk|nvmedisk)$' -or
$childId -match '^(?i)(SCSI|IDE|NVME)\\DISK'
)
if (-not $isDiskNode) { continue }
$cName = [string]$childKey.GetValue("FriendlyName", "")
if ([string]::IsNullOrWhiteSpace($cName)) {
$cName = [WinUltix.UsbProberV2]::GetBusReportedDesc($childId)
}
if ([string]::IsNullOrWhiteSpace($cName)) {
$cRawDesc = [string]$childKey.GetValue("DeviceDesc", "")
if ($cRawDesc -notmatch '^(?i)@(disk|nvmedisk)\.inf,') {
$cName = Format-UltixDeviceName -RawName $cRawDesc
}
}
if ([string]::IsNullOrWhiteSpace($cName) -and $childId -match '(?i)(?:VEN_([^&\\]+)&)?PROD_([^&\\]+)') {
$vPart = if ($matches[1]) { ($matches[1] -replace '_', ' ').Trim() } else { "" }
$pPart = ($matches[2] -replace '_', ' ').Trim()
if (-not [string]::IsNullOrWhiteSpace($vPart) -and $vPart -notmatch '^(?i)(NVME|ATA|SCSI)$' -and $pPart -notmatch [regex]::Escape($vPart)) {
$cName = "$vPart $pPart"
} else {
$cName = $pPart
}
}
if (-not [string]::IsNullOrWhiteSpace($cName)) {
$shortDisk = ($cName -replace '(?i)\s*(SCSI Disk Device|NVMe Disk Device|ATA Device|Disk Device)\s*$', '' -replace '\s+', ' ').Trim()
if ($shortDisk.Length -gt 22) { $shortDisk = $shortDisk.Substring(0, 22).Trim() }
if (-not [string]::IsNullOrWhiteSpace($shortDisk) -and -not $diskNames.Contains($shortDisk)) {
$diskNames.Add($shortDisk)
}
}
} finally {
$childKey.Dispose()
}
}
}
$shortCtrl = if ($svcName -match '^(?i)(stornvme|secnvme)$' -or $rawDescAttr -match '^(?i)@stornvme\.inf,') {
"NVMe Controller"
} elseif ($svcName -match '^(?i)(storahci|iaStor)' -or $rawDescAttr -match '^(?i)@mshdc\.inf,') {
"SATA AHCI Controller"
} else {
($devName -replace '^(?i)Standard\s+', '').Trim()
}
if ($diskNames.Count -gt 0) {
$devName = "$shortCtrl [$($diskNames -join ', ')]"
} elseif (-not [string]::IsNullOrEmpty($bdfTag)) {
$devName = "$shortCtrl [Empty $bdfTag]"
} else {
$devName = $shortCtrl
}
} elseif ($isUsb -and -not [string]::IsNullOrEmpty($bdfTag)) {
$shortUsb = ($devName `
-replace '\s*-\s*\d+[\.,]\d+\s*\(Microsoft\)', '' `
-replace '\s*\(Microsoft\)', '' `
-replace '(?i)\(TM\)|\(R\)', '' `
-replace '(?i)xHCI Compliant Host Controller', 'xHCI' `
-replace '(?i)eXtensible Host Controller', 'xHCI' `
-replace '\s+', ' ').Trim()
if ($shortUsb -notmatch '(?i)(xHCI|USB4)' -and $svcName -match '^(?i)USBXHCI$') {
$shortUsb = "$shortUsb xHCI"
}
if ($svcName -match '^(?i)USB4' -or $shortUsb -match '(?i)Host Router') {
$devName = "$shortUsb [$bdfTag]"
} else {
$usbParents = @([WinUltix.PnpTree]::GetParentChain($instanceId))
$usbHops    = @($usbParents | Where-Object { $_ -like "PCI\*" }).Count
$routeTag   = if ($venName -match 'DEV_43[A-F0-9]{2}' -or $devName -match '(?i)Chipset') {
"PCH"
} elseif ($venName -match 'VEN_8086' -and $usbHops -eq 0 -and $devName -notmatch '(?i)(USB4|Thunderbolt)') {
"DMI"
} elseif ($usbHops -le 1) {
"SoC"
} elseif ($venName -match 'DEV_2426' -or $devName -match '(?i)USB4') {
"USB4"
} else {
"Bridge"
}
$devName = "$shortUsb [$bdfTag | $routeTag]"
}
} elseif ($isAudio) {
$codecNames = [System.Collections.Generic.List[string]]::new()
if ($null -ne $enumRoot) {
foreach ($descEntry in ([WinUltix.PnpTree]::GetDescendants($instanceId))) {
$childId = ($descEntry -split '\|', 2)[1]
if ([string]::IsNullOrWhiteSpace($childId)) { continue }
$childKey = $enumRoot.OpenSubKey($childId, $false)
if ($null -ne $childKey) {
try {
$cClass   = [string]$childKey.GetValue("Class", "")
$cDrvRel  = [string]$childKey.GetValue("Driver", "")
$cRawDesc = [string]$childKey.GetValue("DeviceDesc", "")
if ($cClass -notmatch '^(?i)(MEDIA|Sound)$' -and $childId -notmatch '^(?i)(HDAUDIO|INTELAUDIO|ACP)\\') { continue }
$cInfPath  = ""
$cResolved = [string]$childKey.GetValue("FriendlyName", "")
if ($null -ne $classRoot -and -not [string]::IsNullOrWhiteSpace($cDrvRel)) {
$cDrvKey = $classRoot.OpenSubKey($cDrvRel, $false)
if ($null -ne $cDrvKey) {
try {
$cInfPath = [string]$cDrvKey.GetValue("InfPath", "")
if ([string]::IsNullOrWhiteSpace($cResolved)) {
$cResolved = [string]$cDrvKey.GetValue("DriverDesc", "")
}
} finally {
$cDrvKey.Dispose()
}
}
}
if ($cRawDesc -match '^@hdaudio\.inf,' -or [string]::IsNullOrWhiteSpace($cResolved)) {
$cResolved = Format-UltixDeviceName -RawName $cRawDesc
}
$isGenericInbox = ($cRawDesc -match '^(?i)@hdaudio\.inf,' -or $cInfPath -match '^(?i)hdaudio\.inf$')
$cClean = ($cResolved -replace '(?i)\(R\)|\(TM\)', '' -replace '(?i)\s*High Definition Audio(\s+Device|\s+Controller)?', ' HD Audio' -replace '(?i)\s*Audio Device\s*$', ' Audio' -replace '\s+', ' ').Trim()
if ($isGenericInbox -or [string]::IsNullOrWhiteSpace($cClean) -or $cClean -match '^(?i)(HD Audio|Microsoft.*)$') {
$cClean = if ($childId -match 'VEN_10DE')     { "NVIDIA HD Audio" }
elseif ($childId -match 'VEN_10EC')           { "Realtek HD Audio" }
elseif ($childId -match 'VEN_1002')           { "AMD HDMI Audio" }
elseif ($childId -match 'VEN_8086')           { "Intel Display Audio" }
elseif ($childId -match 'VEN_1102')           { "Creative Audio" }
elseif ($childId -match 'VEN_13F6')           { "C-Media Audio" }
elseif ($childId -match 'VEN_14F1')           { "Conexant Audio" }
elseif ($childId -match 'VEN_1106')           { "VIA HD Audio" }
else { "" }
}
if (-not [string]::IsNullOrWhiteSpace($cClean) -and -not $codecNames.Contains($cClean)) {
$codecNames.Add($cClean)
}
} finally {
$childKey.Dispose()
}
}
}
}
if ($codecNames.Count -eq 0) {
$pciAudioVendor = if ($venName -match 'VEN_10DE')                        { "NVIDIA GPU Audio" }
elseif ($venName -match 'VEN_1002')                                      { "AMD HDMI Audio" }
elseif ($venName -match 'VEN_1022&DEV_(1640|1637|15DE)')                 { "AMD Display Audio" }
elseif ($venName -match 'VEN_1022')                                      { "AMD SoC Audio" }
elseif ($venName -match 'VEN_8086')                                      { "Intel PCH Audio" }
elseif ($venName -match 'VEN_1102')                                      { "Creative Audio" }
else                                                                     { "PCI Audio" }
$fallbackLabel = if (-not [string]::IsNullOrEmpty($bdfTag)) { "$pciAudioVendor $bdfTag" } else { $pciAudioVendor }
$codecNames.Add($fallbackLabel)
}
$shortAudio = if ($svcName -match '^(?i)HDAudBus$' -or $rawDevName -match '^(?i)@hdaudbus\.inf,' -or $devName -match '(?i)High Definition Audio') {
"HD Audio"
} else {
$devName.Trim()
}
$joinedCodecs = ($codecNames -join ', ')
if ($shortAudio -notmatch [regex]::Escape($joinedCodecs)) {
$devName = "$shortAudio [$joinedCodecs]"
}
}
$deviceRole    = "Other"
$sortRank      = 50
$adviceText    = "Standard PCI Bus"
$isRecommended = $false
if ($isGpu) {
$deviceRole = "GPU"
if ($isOnCore0) {
$sortRank      = 1
$isRecommended = $true
$adviceText    = "$([char]0x2605) OFFLOAD TO C1 (Heavy GPU DPC)"
} else {
$sortRank   = 3
$adviceText = "$([char]0x2713) Offloaded (Drives dxgkrnl)"
}
} elseif ($isNic) {
$deviceRole = "NIC"
if ($isOnCore0) {
$sortRank      = 2
$isRecommended = $true
$adviceText    = "$([char]0x2605) OFFLOAD TO C1 (Drives tcpip/ndis)"
} else {
$sortRank   = 4
$adviceText = "$([char]0x2713) Offloaded (Drives tcpip/ndis)"
}
} elseif ($isUsb) {
$deviceRole = "USB"
if ($isOnCore0) {
$sortRank   = 10
$adviceText = "Optional C2 (HID via Wdf01000)"
} else {
$sortRank   = 11
$adviceText = "$([char]0x2713) Offloaded (HID via Wdf01000)"
}
} elseif ($isStorage) {
$deviceRole = "Storage"
$sortRank   = 20
$adviceText = "Keep Spread (Multi-Queue I/O)"
} elseif ($isAudio) {
$deviceRole = "Audio"
$sortRank   = 30
$adviceText = "Audio Bus (Keep Default MSI)"
}
$msiBadge     = if ($isMsiEnabled) { "ON" } else { "OFF" }
$instFullPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$instanceId"
$irqMgmtPath  = "$instFullPath\Device Parameters\Interrupt Management"
$results.Add([PSCustomObject]@{
UIDisplayName        = "$devName [MSI: $msiBadge | Prio: $prioLabel | Mask: $affLabel | $adviceText]"
MsiStatus            = $msiBadge
RawDeviceName        = $devName
BdfTag               = $bdfTag
DeviceRole           = $deviceRole
ServiceName          = $etwModuleKey
DriverTag            = $drvTag
PrioLabel            = $prioLabel
AffinityLabel        = $affLabel
AdviceText           = $adviceText
IsDetected           = $isMsiEnabled
IsRecommendedOffload = $isRecommended
SortRank             = $sortRank
Priority             = $prioVal
DevicePolicy         = $policyVal
ActionData           = @{
IrqMgmtPath  = $irqMgmtPath
Path         = "$irqMgmtPath\MessageSignaledInterruptProperties"
AffinityPath = "$irqMgmtPath\Affinity Policy"
DevicePath   = $instFullPath
}
})
} finally {
$instKey.Dispose()
}
}
} finally {
$venKey.Dispose()
}
}
} finally {
$pciRoot.Dispose()
if ($null -ne $enumRoot)  { $enumRoot.Dispose() }
if ($null -ne $svcRoot)   { $svcRoot.Dispose() }
if ($null -ne $classRoot) { $classRoot.Dispose() }
}
$nameCounts = @{}
foreach ($r in $results) {
$n = $r.RawDeviceName
$nameCounts[$n] = if ($nameCounts.ContainsKey($n)) { $nameCounts[$n] + 1 } else { 1 }
}
foreach ($r in $results) {
if ($nameCounts[$r.RawDeviceName] -gt 1 -and -not [string]::IsNullOrEmpty($r.BdfTag) -and $r.RawDeviceName -notmatch [regex]::Escape($r.BdfTag)) {
$r.RawDeviceName = "$($r.RawDeviceName) ($($r.BdfTag))"
$r.UIDisplayName = "$($r.RawDeviceName) [MSI: $($r.MsiStatus) | Prio: $($r.PrioLabel) | Mask: $($r.AffinityLabel) | $($r.AdviceText)]"
}
}
return @($results | Sort-Object SortRank, RawDeviceName)
}
function Get-UltixPciEndpointSummary {
param(
[Parameter(Mandatory=$true)][string]$InstanceId,
[string]$DeviceRole = "Other"
)
$enumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
if ($null -eq $enumRoot) {
return [PSCustomObject]@{ Text = "ATTACHED : Enum registry unavailable."; IsAlert = $false }
}
try {
if ($DeviceRole -eq "USB") {
$descendants = @([WinUltix.PnpTree]::GetDescendants($InstanceId))
$hubDepths   = [System.Collections.Generic.HashSet[int]]::new()
$physDevices = [System.Collections.Generic.List[PSCustomObject]]::new()
$currentPhys = $null
foreach ($entry in $descendants) {
$parts = $entry -split '\|', 2
if ($parts.Count -lt 2) { continue }
$depth = [int]$parts[0]
$devId = $parts[1]
foreach ($stale in @($hubDepths)) {
if ($stale -ge $depth) { [void]$hubDepths.Remove($stale) }
}
if ($devId -match '^(?i)(BTHENUM|BTHLE|SWD|MMDEVAPI)\\') { continue }
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($devId) -ne 0) { continue }
if ($devId -match '^USB\\ROOT_HUB') {
[void]$hubDepths.Add($depth)
continue
}
$dKey = $enumRoot.OpenSubKey($devId, $false)
if ($null -eq $dKey) { continue }
$dRawDesc = ""; $dFriend = ""; $dSvc = ""; $dCls = ""
try {
$dRawDesc = [string]$dKey.GetValue("DeviceDesc", "")
$dFriend  = [string]$dKey.GetValue("FriendlyName", "")
$dSvc     = [string]$dKey.GetValue("Service", "")
$dCls     = [string]$dKey.GetValue("Class", "")
} finally {
$dKey.Dispose()
}
$rawDName = if ($dRawDesc -match '^@(usb|input|keyboard|msmouse|usbhub3|hidclass|hidserv)\.inf,') { $dRawDesc } elseif (-not [string]::IsNullOrWhiteSpace($dFriend)) { $dFriend } else { $dRawDesc }
$dName    = Format-UltixDeviceName -RawName $rawDName
$busDesc  = if ($devId -match '^USB\\') { [WinUltix.UsbProberV2]::GetBusReportedDesc($devId) } else { "" }
if ($dSvc -match '^(?i)(USBHUB3|usbhub)$') {
[void]$hubDepths.Add($depth)
}
$isDirectChild = $hubDepths.Contains($depth - 1)
$isPhysNode    = (
$isDirectChild -and
$devId -match '^USB\\(?!ROOT_HUB)[^\\]+\\[^\\]+$' -and
$devId -notmatch '(?i)&MI_' -and
(-not [string]::IsNullOrWhiteSpace($dSvc))
)
if ($isPhysNode) {
$currentPhys = [PSCustomObject]@{
Depth       = $depth
DevId       = $devId
BusName     = $busDesc
BaseName    = $dName
BaseService = $dSvc
BaseClass   = $dCls
Children    = [System.Collections.Generic.List[PSCustomObject]]::new()
}
$physDevices.Add($currentPhys)
} elseif ($null -ne $currentPhys -and $depth -gt $currentPhys.Depth) {
$currentPhys.Children.Add([PSCustomObject]@{
DevId   = $devId
Name    = $dName
BusName = $busDesc
Service = $dSvc
Class   = $dCls
})
}
}
$labels      = [System.Collections.Generic.List[string]]::new()
$seen        = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$hubCount    = 0
$hasMouse    = $false
$hasHeavy    = $false
foreach ($phys in $physDevices) {
$epInfo = Resolve-UltixUsbEndpointInfo -PhysDevice $phys
if ($epInfo.IsHub)   { $hubCount++; continue }
if ($epInfo.IsMouse) { $hasMouse = $true }
if ($epInfo.IsHeavy) { $hasHeavy = $true }
$entryText = "$($epInfo.ShortTag) $($epInfo.BestName)"
if ($seen.Add($entryText)) { $labels.Add($entryText) }
}
if ($labels.Count -gt 0) {
$joined = $labels -join "  |  "
$isContention = ($hasMouse -and $hasHeavy)
$prefix = if ($isContention) { "ATTACHED [!] CONTENTION : " } else { "ATTACHED : " }
$full = "$prefix$joined"
if ($full.Length -gt 162) { $full = $full.Substring(0, 159).TrimEnd() + "..." }
return [PSCustomObject]@{ Text = $full; IsAlert = $isContention }
}
if ($InstanceId -match 'DEV_15B8') {
return [PSCustomObject]@{ Text = "ATTACHED : Internal SoC USB 2.0 node (unrouted on desktop PCB)"; IsAlert = $false }
}
$hubNote = if ($hubCount -gt 0) { " ($hubCount passive onboard hub(s))" } else { "" }
return [PSCustomObject]@{ Text = "ATTACHED : Idle Root Hub - no active external USB devices$hubNote"; IsAlert = $false }
}
if ($DeviceRole -eq "Storage") {
$driveCounts = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::OrdinalIgnoreCase)
$seenIds     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($entry in ([WinUltix.PnpTree]::GetDescendants($InstanceId))) {
$childId = ($entry -split '\|', 2)[1]
if ([string]::IsNullOrWhiteSpace($childId) -or -not $seenIds.Add($childId)) { continue }
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($childId) -ne 0) { continue }
$cKey = $enumRoot.OpenSubKey($childId, $false)
if ($null -eq $cKey) { continue }
try {
$cClass = [string]$cKey.GetValue("Class", "")
$cGuid  = [string]$cKey.GetValue("ClassGUID", "")
$cSvc   = [string]$cKey.GetValue("Service", "")
$isDisk = ($cClass -match '^(?i)(DiskDrive|StorageDisks|NvmeDisk)$' -or $cGuid -match '(?i)(4d36e967-e325-11ce-bfc1-08002be10318|75416e63-5912-4dfa-ae8f-3efaccaffb14)' -or $cSvc -match '^(?i)(disk|nvmedisk)$' -or $childId -match '^(?i)(SCSI|IDE|NVME)\\DISK')
if (-not $isDisk) { continue }
$name = [string]$cKey.GetValue("FriendlyName", "")
if ([string]::IsNullOrWhiteSpace($name)) { $name = [WinUltix.UsbProberV2]::GetBusReportedDesc($childId) }
if ([string]::IsNullOrWhiteSpace($name) -and $childId -match '(?i)PROD_([^&\\]+)') { $name = ($matches[1] -replace '_', ' ').Trim() }
if (-not [string]::IsNullOrWhiteSpace($name)) {
$driveCounts[$name] = if ($driveCounts.Contains($name)) { $driveCounts[$name] + 1 } else { 1 }
}
} finally {
$cKey.Dispose()
}
}
$driveLabels = [System.Collections.Generic.List[string]]::new()
foreach ($k in $driveCounts.Keys) {
$cnt = $driveCounts[$k]
$driveLabels.Add($(if ($cnt -gt 1) { "${cnt}x $k" } else { $k }))
}
$txt = if ($driveLabels.Count -gt 0) { "DRIVES   : $($driveLabels -join '  |  ')" } else { "DRIVES   : Empty storage controller (no active drives attached)" }
return [PSCustomObject]@{ Text = $txt; IsAlert = $false }
}
if ($DeviceRole -eq "Audio") {
$codecs = [System.Collections.Generic.List[string]]::new()
foreach ($entry in ([WinUltix.PnpTree]::GetDescendants($InstanceId))) {
$childId = ($entry -split '\|', 2)[1]
if ([string]::IsNullOrWhiteSpace($childId)) { continue }
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($childId) -ne 0) { continue }
if ($childId -notmatch '^(?i)(HDAUDIO|INTELAUDIO|ACP)\\') { continue }
$cKey = $enumRoot.OpenSubKey($childId, $false)
if ($null -eq $cKey) { continue }
try {
$fn = [string]$cKey.GetValue("FriendlyName", "")
if ([string]::IsNullOrWhiteSpace($fn)) { $fn = Format-UltixDeviceName -RawName ([string]$cKey.GetValue("DeviceDesc", "")) }
if (-not [string]::IsNullOrWhiteSpace($fn) -and -not $codecs.Contains($fn)) { $codecs.Add($fn) }
} finally {
$cKey.Dispose()
}
}
$txt = if ($codecs.Count -gt 0) { "CODECS   : $($codecs -join '  |  ')" } else { "CODECS   : No active HDAUDIO child codec endpoints" }
return [PSCustomObject]@{ Text = $txt; IsAlert = $false }
}
return [PSCustomObject]@{ Text = "PCI PATH : $InstanceId"; IsAlert = $false }
} finally {
$enumRoot.Dispose()
}
}
function Show-MsiModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(1280, 800); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(1280, 700)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts    = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntDesc       = New-Object System.Drawing.Font("Segoe UI", 10.5)
$fntUiBold95   = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fntUiReg95    = New-Object System.Drawing.Font("Segoe UI", 9.5)
$fntMonoBold90 = New-Object System.Drawing.Font("Consolas", 9.0, [System.Drawing.FontStyle]::Bold)
$fntMonoReg90  = New-Object System.Drawing.Font("Consolas", 9.0)
$localFonts.AddRange([System.Drawing.Font[]]@($fntDesc, $fntUiBold95, $fntUiReg95, $fntMonoBold90, $fntMonoReg90))
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 10); $lblDesc.Size = New-Object System.Drawing.Size(1235, 24); $lblDesc.Font = $fntDesc; $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232); $lblDesc.Anchor = 'Top, Left, Right'
$lblWarning = New-Object System.Windows.Forms.Label; $lblWarning.Text = "[!] System reboot is strictly required to apply new MSI vectors, Interrupt Priority, and Core Affinity."; $lblWarning.Location = New-Object System.Drawing.Point(15, 35); $lblWarning.Size = New-Object System.Drawing.Size(1235, 20); $lblWarning.Font = $fntUiBold95; $lblWarning.ForeColor = [System.Drawing.Color]::Orange; $lblWarning.Anchor = 'Top, Left, Right'
$lblDpcMonitor = New-Object System.Windows.Forms.Label
$lblDpcMonitor.Location = New-Object System.Drawing.Point(15, 58)
$lblDpcMonitor.Size = New-Object System.Drawing.Size(1235, 84)
$lblDpcMonitor.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
$lblDpcMonitor.ForeColor = [System.Drawing.Color]::LightSkyBlue
$lblDpcMonitor.Font = $fntMonoBold90
$lblDpcMonitor.TextAlign = "TopLeft"
$lblDpcMonitor.Padding = New-Object System.Windows.Forms.Padding(6, 5, 6, 4)
$lblDpcMonitor.BorderStyle = "FixedSingle"
$lblDpcMonitor.Anchor = 'Top, Left, Right'
$lblDpcLegend = New-Object System.Windows.Forms.Label
$lblDpcLegend.UseMnemonic = $false
$lblDpcLegend.Text = "METRICS: Avg Load = Session average ($([char]0x00B5)s/s) | Max = Worst single-call spike ($([char]0x00B5)s) | 1s = Last second load ($([char]0x00B5)s/s) | Alerts: Orange (>=350 $([char]0x00B5)s) | Red (>=1000 $([char]0x00B5)s)"
$lblDpcLegend.Location = New-Object System.Drawing.Point(15, 145)
$lblDpcLegend.Size = New-Object System.Drawing.Size(1235, 19)
$lblDpcLegend.Font = $fntMonoBold90
$lblDpcLegend.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 220, 232)
$lblDpcLegend.Anchor = 'Top, Left, Right'
$lblPrio = New-Object System.Windows.Forms.Label
$lblPrio.Text = "Priority:"
$lblPrio.Location = New-Object System.Drawing.Point(15, 169)
$lblPrio.Size = New-Object System.Drawing.Size(52, 22)
$lblPrio.Font = $fntUiBold95
$lblPrio.ForeColor = [System.Drawing.Color]::LightSkyBlue
$comboPrio = New-Object System.Windows.Forms.ComboBox
$comboPrio.Location = New-Object System.Drawing.Point(69, 166)
$comboPrio.Size = New-Object System.Drawing.Size(132, 25)
$comboPrio.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
$comboPrio.ForeColor = [System.Drawing.Color]::White
$comboPrio.DropDownStyle = "DropDownList"
$comboPrio.Font = $fntUiReg95
[void]$comboPrio.Items.AddRange(@("Keep Current", "High (3)", "Normal (2)", "Low (1)", "Undefined (Default)"))
$comboPrio.SelectedIndex = 0
$lblTargetCore = New-Object System.Windows.Forms.Label
$lblTargetCore.Text = "IRQ Core:"
$lblTargetCore.Location = New-Object System.Drawing.Point(209, 169)
$lblTargetCore.Size = New-Object System.Drawing.Size(66, 22)
$lblTargetCore.Font = $fntUiBold95
$lblTargetCore.ForeColor = [System.Drawing.Color]::LightSkyBlue
$targetCoreChoices = [System.Collections.Generic.List[PSCustomObject]]::new()
$targetCoreChoices.Add([PSCustomObject]@{ Label = "Keep Current"; Mode = "Keep"; CoreIndex = -1; Mask = [uint64]0 })
[int64[]]$physCoreMasks = Get-UltixPhysicalCoreMasks
for ($cIdx = 1; $cIdx -lt $physCoreMasks.Count; $cIdx++) {
[uint64]$cMaskU64 = [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$physCoreMasks[$cIdx]), 0)
$targetCoreChoices.Add([PSCustomObject]@{
Label     = "Offload -> C$cIdx (0x$($cMaskU64.ToString('X')))"
Mode      = "Pin"
CoreIndex = $cIdx
Mask      = $cMaskU64
})
}
$targetCoreChoices.Add([PSCustomObject]@{ Label = "Default (Core 0 / Auto)"; Mode = "Default"; CoreIndex = 0; Mask = [uint64]0 })
$comboTargetCore = New-Object System.Windows.Forms.ComboBox
$comboTargetCore.Location = New-Object System.Drawing.Point(277, 166)
$comboTargetCore.Size = New-Object System.Drawing.Size(178, 25)
$comboTargetCore.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
$comboTargetCore.ForeColor = [System.Drawing.Color]::White
$comboTargetCore.DropDownStyle = "DropDownList"
$comboTargetCore.Font = $fntUiReg95
foreach ($choice in $targetCoreChoices) {
[void]$comboTargetCore.Items.Add($choice.Label)
}
$comboTargetCore.SelectedIndex = 0
$chkShowKernel = New-Object System.Windows.Forms.CheckBox
$chkShowKernel.Text = "Show OS Kernel .sys"
$chkShowKernel.Location = New-Object System.Drawing.Point(464, 168)
$chkShowKernel.Size = New-Object System.Drawing.Size(148, 24)
$chkShowKernel.Font = $fntUiReg95
$chkShowKernel.ForeColor = [System.Drawing.Color]::Cyan
$chkShowKernel.Checked = $true
$lblSort = New-Object System.Windows.Forms.Label
$lblSort.Text = "Sort By:"
$lblSort.Location = New-Object System.Drawing.Point(618, 169)
$lblSort.Size = New-Object System.Drawing.Size(54, 22)
$lblSort.Font = $fntUiBold95
$lblSort.ForeColor = [System.Drawing.Color]::LightSkyBlue
$comboSort = New-Object System.Windows.Forms.ComboBox
$comboSort.Location = New-Object System.Drawing.Point(674, 166)
$comboSort.Size = New-Object System.Drawing.Size(236, 25)
$comboSort.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
$comboSort.ForeColor = [System.Drawing.Color]::White
$comboSort.DropDownStyle = "DropDownList"
$comboSort.Font = $fntUiReg95
[void]$comboSort.Items.AddRange(@(
"Default (Offload Advice $([char]0x2605))",
"Avg Driver Load ($([char]0x00B5)s/s) [Reliable]",
"Peak Driver Spike (Max $([char]0x00B5)s)",
"Live 1s Driver Load ($([char]0x00B5)s/s)",
"Device / Subsystem Name (A-Z)",
"Driver Name (.sys)"
))
$comboSort.SelectedIndex = 0
$btnResetStats = New-UltixButton -Parent $modal -Text "Reset Stats" -X 925 -Y 164 -Width 120 -Height 29 -RGB @(65, 70, 78)
$btnResetStats.Anchor = 'Top, Right'
$btnSelRec = New-UltixButton -Parent $modal -Text "Select $([char]0x2605) GPU/NIC" -X 1055 -Y 164 -Width 195 -Height 29 -RGB @(50, 85, 120)
$btnSelRec.Anchor = 'Top, Right'
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 200)
$listView.Size = New-Object System.Drawing.Size(1235, 452)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 230, 236, 242)
$listView.BorderStyle = "FixedSingle"
$listView.Font = $fntMonoReg90
$listView.View = [System.Windows.Forms.View]::Details
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $false
$listView.Anchor = 'Top, Bottom, Left, Right'
Enable-UltixDoubleBuffer -Control $listView
$lblDeviceDetails = New-Object System.Windows.Forms.Label
$lblDeviceDetails.UseMnemonic = $false
$lblDeviceDetails.Location = New-Object System.Drawing.Point(15, 658)
$lblDeviceDetails.Size = New-Object System.Drawing.Size(1235, 42)
$lblDeviceDetails.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 26)
$lblDeviceDetails.ForeColor = [System.Drawing.Color]::FromArgb(255, 185, 215, 238)
$lblDeviceDetails.Font = $fntMonoBold90
$lblDeviceDetails.BorderStyle = "FixedSingle"
$lblDeviceDetails.Padding = New-Object System.Windows.Forms.Padding(8, 4, 8, 2)
$lblDeviceDetails.Anchor = 'Bottom, Left, Right'
$lblDeviceDetails.Text = "SELECTED : Click any PCI device or USB xHCI controller above to inspect connected hardware.`r`nATTACHED : Shows active USB endpoints (Mouse/DAC/KBD/Storage), attached NVMe/SATA drives, and PCI ID."
$endpointDetailCache = @{}
$listView.Add_SelectedIndexChanged({
if ($listView.SelectedItems.Count -eq 0) { return }
$selItem = $listView.SelectedItems[0]
$dev = $selItem.Tag
if ($null -eq $dev) { return }
if ($dev.IsKernelOnly -eq $true) {
$kMask   = $selItem.SubItems[6].Text
$kAdvice = $selItem.SubItems[7].Text
$lblDeviceDetails.ForeColor = [System.Drawing.Color]::FromArgb(255, 135, 195, 225)
$lblDeviceDetails.Text = "SELECTED : $($dev.RawDeviceName)  |  Driver: $($dev.DriverTag)  |  Inherited IRQ: $kMask`r`nDETAIL   : $kAdvice"
return
}
$instId = ([string]$dev.ActionData.DevicePath) -replace '^HKLM:\\SYSTEM\\CurrentControlSet\\Enum\\', ''
if (-not $endpointDetailCache.ContainsKey($instId)) {
$endpointDetailCache[$instId] = Get-UltixPciEndpointSummary -InstanceId $instId -DeviceRole ([string]$dev.DeviceRole)
}
$info = $endpointDetailCache[$instId]
$hdrLine = "SELECTED : $($dev.RawDeviceName)  |  $instId  |  MSI: $($dev.MsiStatus)  |  IRQ: $($dev.AffinityLabel)"
if ($hdrLine.Length -gt 162) { $hdrLine = $hdrLine.Substring(0, 159).TrimEnd() + "..." }
$lblDeviceDetails.ForeColor = if ($info.IsAlert) {
[System.Drawing.Color]::Gold
} else {
[System.Drawing.Color]::FromArgb(255, 185, 220, 240)
}
$lblDeviceDetails.Text = "$hdrLine`r`n$($info.Text)"
}.GetNewClosure())
$bgEven   = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd    = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$bgRec    = [System.Drawing.Color]::FromArgb(255, 44, 38, 22)
$bgWarn   = [System.Drawing.Color]::FromArgb(255, 48, 36, 20)
$bgSpike  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)
$fgPciOk  = [System.Drawing.Color]::FromArgb(255, 225, 232, 240)
$fgMsiOff = [System.Drawing.Color]::FromArgb(255, 165, 205, 245)
$fgRec    = [System.Drawing.Color]::FromArgb(255, 255, 215, 105)
$fgKernel = [System.Drawing.Color]::FromArgb(255, 135, 195, 225)
$fgWarn   = [System.Drawing.Color]::FromArgb(255, 255, 190, 95)
$fgSpike  = [System.Drawing.Color]::FromArgb(255, 255, 150, 150)
$sorter = New-Object WinUltix.ListViewColumnSorter
$listView.ListViewItemSorter = $sorter
[void]$listView.Columns.Add("MSI", 78)
[void]$listView.Columns.Add("PCI Device / OS Subsystem", 265)
[void]$listView.Columns.Add("Driver", 140)
[void]$listView.Columns.Add("Avg ($([char]0x00B5)s/s)", 100)
[void]$listView.Columns.Add("Peak | 1s Load", 220)
[void]$listView.Columns.Add("Priority", 70)
[void]$listView.Columns.Add("IRQ Mask", 95)
[void]$listView.Columns.Add("DPC Assessment", 244)
$styleMsiRow = ({
param(
[System.Windows.Forms.ListViewItem]$LvItem,
[int]$RowIndex,
$LoadRecord = $null
)
$dev = $LvItem.Tag
$targetBg = if (($RowIndex % 2) -eq 0) { $bgEven } else { $bgOdd }
$targetFg = $fgPciOk
if ($null -ne $LoadRecord -and ($LoadRecord.MaxPeakUs -ge 1000.0 -or $LoadRecord.AvgUsPerSec -ge 50000.0)) {
$targetBg = $bgSpike
$targetFg = $fgSpike
} elseif ($null -ne $LoadRecord -and $LoadRecord.MaxPeakUs -ge 350.0) {
$targetBg = $bgWarn
$targetFg = $fgWarn
} elseif ($null -ne $dev) {
if ($dev.IsKernelOnly -eq $true) {
$targetFg = $fgKernel
} elseif ($dev.IsRecommendedOffload) {
$targetBg = $bgRec
$targetFg = $fgRec
} elseif (-not $dev.IsDetected) {
$targetFg = $fgMsiOff
}
}
if ($LvItem.BackColor -ne $targetBg) { $LvItem.BackColor = $targetBg }
if ($LvItem.ForeColor -ne $targetFg) { $LvItem.ForeColor = $targetFg }
}.GetNewClosure())
$reapplyAllRowShading = ({
for ($idx = 0; $idx -lt $listView.Items.Count; $idx++) {
$it = $listView.Items[$idx]
$dev = $it.Tag
$curBg = $it.BackColor
if ($curBg -ne $bgSpike -and $curBg -ne $bgWarn) {
$newBg = if ($null -ne $dev -and $dev.IsRecommendedOffload -and $dev.IsKernelOnly -ne $true) {
$bgRec
} elseif (($idx % 2) -eq 0) {
$bgEven
} else {
$bgOdd
}
if ($it.BackColor -ne $newBg) { $it.BackColor = $newBg }
}
}
}.GetNewClosure())
$listView.Add_ItemCheck({
param($src, $e)
$lvItem = $src.Items[$e.Index]
if ($null -ne $lvItem -and $null -ne $lvItem.Tag -and $lvItem.Tag.IsKernelOnly -eq $true) {
$e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
}
})
$sortSyncGuard = @{ SuppressCombo = $false }
$sortByLive1sLoad = ({
$listView.ListViewItemSorter = $null
$sorted1s = @($listView.Items | Sort-Object -Descending {
$m1s = [regex]::Match($_.SubItems[4].Text, '1s:\s*([0-9]+(?:\.[0-9]+)?)')
if ($m1s.Success) { [double]$m1s.Groups[1].Value } else { -1.0 }
}, {
$mMax = [regex]::Match($_.SubItems[4].Text, 'Max:\s*([0-9]+)')
if ($mMax.Success) { [double]$mMax.Groups[1].Value } else { 0.0 }
})
$orderChanged = ($sorted1s.Count -ne $listView.Items.Count)
if (-not $orderChanged) {
for ($idx = 0; $idx -lt $sorted1s.Count; $idx++) {
if (-not [object]::ReferenceEquals($sorted1s[$idx], $listView.Items[$idx])) {
$orderChanged = $true
break
}
}
}
if ($orderChanged) {
$listView.Items.Clear()
foreach ($si in $sorted1s) { [void]$listView.Items.Add($si) }
}
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::None
$listView.ListViewItemSorter = $sorter
}.GetNewClosure())
$applySortMode = ({
$listView.BeginUpdate()
switch ($comboSort.SelectedIndex) {
0 {
$listView.ListViewItemSorter = $null
$sortedItems = @($listView.Items | Sort-Object { $_.Tag.SortRank }, { $_.Tag.RawDeviceName })
$listView.Items.Clear()
foreach ($si in $sortedItems) { [void]$listView.Items.Add($si) }
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::None
$listView.ListViewItemSorter = $sorter
}
1 { $sorter.ColumnToSort = 3; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending; $listView.Sort() }
2 { $sorter.ColumnToSort = 4; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending; $listView.Sort() }
3 { & $sortByLive1sLoad }
4 { $sorter.ColumnToSort = 1; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending;  $listView.Sort() }
5 { $sorter.ColumnToSort = 2; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending;  $listView.Sort() }
}
& $reapplyAllRowShading
$listView.EndUpdate()
}.GetNewClosure())
$comboSort.Add_SelectedIndexChanged({
if ($sortSyncGuard.SuppressCombo) { return }
if ($comboSort.SelectedIndex -ge 0) {
& $applySortMode
}
}.GetNewClosure())
$chkShowKernel.Add_CheckedChanged({
if (-not $chkShowKernel.Checked) {
$listView.BeginUpdate()
for ($i = $listView.Items.Count - 1; $i -ge 0; $i--) {
if ($listView.Items[$i].Tag.IsKernelOnly -eq $true) {
$listView.Items.RemoveAt($i)
}
}
& $reapplyAllRowShading
$listView.EndUpdate()
} else {
& $applySortMode
}
}.GetNewClosure())
$listView.Add_ColumnClick({
param($src, $e)
$listView.BeginUpdate()
if ($e.Column -eq $sorter.ColumnToSort) {
if ($sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Descending) {
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
} else {
$sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending
}
} else {
$sorter.ColumnToSort = $e.Column
$sorter.OrderOfSort = if ($e.Column -in @(3, 4)) {
[System.Windows.Forms.SortOrder]::Descending
} else {
[System.Windows.Forms.SortOrder]::Ascending
}
}
$listView.Sort()
& $reapplyAllRowShading
$listView.EndUpdate()
$sortSyncGuard.SuppressCombo = $true
$comboSort.SelectedIndex = -1
$sortSyncGuard.SuppressCombo = $false
}.GetNewClosure())
$etwStarted = $false
try { $etwStarted = [WinUltix.DpcDriverProfiler]::Start() } catch { $etwStarted = $false }
$btnResetStats.Add_Click({
if ($etwStarted) {
[WinUltix.DpcDriverProfiler]::ResetStats()
$listView.BeginUpdate()
for ($i = $listView.Items.Count - 1; $i -ge 0; $i--) {
$lvItem = $listView.Items[$i]
$dev = $lvItem.Tag
if ($null -ne $dev -and $dev.IsKernelOnly -eq $true) {
$listView.Items.RemoveAt($i)
continue
}
$lvItem.SubItems[3].Text = "   0.0 $([char]0x00B5)s/s"
$lvItem.SubItems[4].Text = "Max:    0 $([char]0x00B5)s (1s: 0.0)"
}
for ($r = 0; $r -lt $listView.Items.Count; $r++) {
& $styleMsiRow $listView.Items[$r] $r $null
}
$listView.EndUpdate()
}
}.GetNewClosure())
$pciServiceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$roleMaskMap    = @{
"GPU"     = "-> Default"
"NIC"     = "-> Default"
"USB"     = "-> Default"
"Storage" = "-> Spread"
"Audio"   = "-> Default"
"System"  = "All / C0"
}
$kernelRoleCatalog = @{
"dxgkrnl"   = @{ Name = "[OS] DirectX Graphics Kernel";        Role = "GPU";     Advice = "Follows GPU IRQ (nvlddmkm/amdkmdag)" }
"dxgmms2"   = @{ Name = "[OS] DirectX Video Memory Manager";   Role = "GPU";     Advice = "Follows GPU VRAM Paging / IRQ" }
"wdf01000"  = @{ Name = "[OS] KMDF Driver Framework Runtime";  Role = "USB";     Advice = "Aggregates USBXHCI / HID / Audio DPCs" }
"ndis"      = @{ Name = "[OS] NDIS Network Subsystem";         Role = "NIC";     Advice = "Aggregates NIC IRQ (Offload NIC -> C1)" }
"tcpip"     = @{ Name = "[OS] Windows TCP/IP Network Stack";   Role = "NIC";     Advice = "Direct RSS / NIC Stack (Offload NIC -> C1)" }
"usbport"   = @{ Name = "[OS] USB 2.0 EHCI Port Driver";       Role = "USB";     Advice = "Legacy USB 2.0 EHCI Host Wrapper" }
"usbaudio2" = @{ Name = "[OS] USB Audio 2.0 Class Driver";     Role = "USB";     Advice = "Follows USB XHCI Controller Core" }
"portcls"   = @{ Name = "[OS] PortCls Audio Class Driver";     Role = "Audio";   Advice = "Follows HD Audio / PCIe Sound Core" }
"ks"        = @{ Name = "[OS] Kernel Streaming Audio/Video";   Role = "Audio";   Advice = "Audio/Video Kernel Pin Dispatcher" }
"ntoskrnl"  = @{ Name = "[OS] Windows NT Executive & Timer";   Role = "System";  Advice = "OS Scheduler & Timer (Core 0 / All)" }
"hal"       = @{ Name = "[OS] Hardware Abstraction Layer";     Role = "System";  Advice = "Hardware Timer & APIC Routing" }
"acpi"      = @{ Name = "[OS] ACPI Power & Thermal Driver";    Role = "System";  Advice = "BIOS AML / EC Polling (Core 0)" }
"storport"  = @{ Name = "[OS] Storage Port Miniport Driver";   Role = "Storage"; Advice = "Aggregates NVMe / SATA Multi-Queue" }
"classpnp"  = @{ Name = "[OS] Storage Class PnP Driver";       Role = "Storage"; Advice = "Follows Disk / Storage I/O Stack" }
"fltmgr"    = @{ Name = "[OS] Filesystem Filter Manager";      Role = "Storage"; Advice = "Storage I/O Minifilter Stack" }
"ntfs"      = @{ Name = "[OS] NTFS File System Driver";        Role = "Storage"; Advice = "Volume Metadata & File I/O Stack" }
"iorate"    = @{ Name = "[OS] Volume I/O Rate Filter Driver";  Role = "Storage"; Advice = "OS Disk QoS & Storage I/O Limiter" }
"symcryptk" = @{ Name = "[OS] Windows Kernel Crypto Library";  Role = "System";  Advice = "IPsec / SMB / TLS Kernel Crypto" }
"mouclass"  = @{ Name = "[OS] Mouse Class Driver";             Role = "USB";     Advice = "Follows USB XHCI / HID Core" }
"kbdclass"  = @{ Name = "[OS] Keyboard Class Driver";          Role = "USB";     Advice = "Follows USB XHCI / HID Core" }
}
$refreshData = ({
$previouslyChecked = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($chkIt in $listView.CheckedItems) {
if ($null -ne $chkIt.Tag -and $null -ne $chkIt.Tag.ActionData -and $chkIt.Tag.ActionData.DevicePath) {
[void]$previouslyChecked.Add([string]$chkIt.Tag.ActionData.DevicePath)
}
}
if ($comboSort.SelectedIndex -lt 0) {
$sortSyncGuard.SuppressCombo = $true
$comboSort.SelectedIndex = 0
$sortSyncGuard.SuppressCombo = $false
}
$listView.BeginUpdate()
$listView.ListViewItemSorter = $null
$listView.Items.Clear()
$pciServiceKeys.Clear()
$endpointDetailCache.Clear()
$auditData = Get-HardwareState_IRQ
foreach ($rName in @("GPU", "NIC", "USB", "Storage", "Audio")) {
$rItems = @($auditData | Where-Object { $_.DeviceRole -eq $rName })
if ($rItems.Count -eq 0) {
$roleMaskMap[$rName] = if ($rName -eq "Storage") { "-> Spread" } else { "-> Default" }
continue
}
$uMasks = @($rItems | Select-Object -ExpandProperty AffinityLabel -Unique)
if ($uMasks.Count -eq 1) {
$roleMaskMap[$rName] = "-> $($uMasks[0])"
} else {
$customMasks = @($uMasks | Where-Object { $_ -ne "Default" -and $_ -ne "Spread" })
if ($customMasks.Count -gt 0) {
$roleMaskMap[$rName] = "-> $($customMasks[0])*"
} elseif ($uMasks -contains "Spread") {
$roleMaskMap[$rName] = "-> Spread"
} else {
$roleMaskMap[$rName] = "-> Default"
}
}
}
$rIdx = 0
foreach ($item in $auditData) {
if (-not [string]::IsNullOrWhiteSpace($item.ServiceName)) {
[void]$pciServiceKeys.Add($item.ServiceName.ToLowerInvariant())
}
$item | Add-Member -NotePropertyName IsKernelOnly -NotePropertyValue $false -Force
$lvItem = New-Object System.Windows.Forms.ListViewItem($item.MsiStatus)
[void]$lvItem.SubItems.Add($item.RawDeviceName)
[void]$lvItem.SubItems.Add($item.DriverTag)
$initAvg  = if ($etwStarted) { "   0.0 $([char]0x00B5)s/s" } else { "N/A (ETW Busy)" }
$initPeak = if ($etwStarted) { "Max:    0 $([char]0x00B5)s (1s: 0.0)" } else { "N/A" }
[void]$lvItem.SubItems.Add($initAvg)
[void]$lvItem.SubItems.Add($initPeak)
[void]$lvItem.SubItems.Add($item.PrioLabel)
[void]$lvItem.SubItems.Add($item.AffinityLabel)
[void]$lvItem.SubItems.Add($item.AdviceText)
$lvItem.Tag = $item
$lvItem.Checked = $previouslyChecked.Contains([string]$item.ActionData.DevicePath)
& $styleMsiRow $lvItem $rIdx $null
[void]$listView.Items.Add($lvItem)
$rIdx++
}
$listView.ListViewItemSorter = $sorter
$listView.EndUpdate()
& $applySortMode
}.GetNewClosure())
&$refreshData
$dpcState = @{ PrevCounts = $null; IsRunning = $true; LastSnap = $null }
Update-UltixDpcMonitorUI -TargetLabel $lblDpcMonitor -State $dpcState
if ($etwStarted) {
$lblDpcMonitor.Text += "`r`nTOP .SYS (AVG) | Sampling real-time kernel ETW ISR/DPC driver routines..."
} else {
$lblDpcMonitor.Text += "`r`nTOP .SYS (AVG) | [Kernel ETW session occupied by another profiler]"
}
$dpcTimer = New-Object System.Windows.Forms.Timer
$dpcTimer.Interval = 1000
$dpcTimer.Tag = @{
Modal          = $modal
Label          = $lblDpcMonitor
ListView       = $listView
Sorter         = $sorter
ComboSort      = $comboSort
Sort1s         = $sortByLive1sLoad
ChkKernel      = $chkShowKernel
PciKeys        = $pciServiceKeys
KernelCatalog  = $kernelRoleCatalog
RoleMasks      = $roleMaskMap
State          = $dpcState
EtwEnabled     = $etwStarted
StyleRow       = $styleMsiRow
}
$dpcTimer.Add_Tick({
$ctx = $this.Tag
if ($null -eq $ctx -or $ctx.Modal.IsDisposed -or $ctx.Label.IsDisposed) {
$this.Stop()
return
}
Update-UltixDpcMonitorUI -TargetLabel $ctx.Label -State $ctx.State
if (-not $ctx.EtwEnabled) {
$ctx.Label.Text += "`r`nTOP .SYS (AVG) | [Kernel ETW session occupied by another profiler]"
return
}
$drvSamples = @([WinUltix.DpcDriverProfiler]::SampleDriverLoads())
$drvLookup  = @{}
$elapsedSec = 1
foreach ($rec in $drvSamples) {
$drvLookup[$rec.ServiceKey] = $rec
if ($rec.ElapsedSec -gt $elapsedSec) { $elapsedSec = $rec.ElapsedSec }
}
$topDrivers = @($drvSamples | Sort-Object @{Expression="AvgUsPerSec"; Descending=$true}, @{Expression="MaxPeakUs"; Descending=$true} | Select-Object -First 3)
$timeTag = if ($elapsedSec -ge 600) { "{0}m" -f [int]($elapsedSec / 60) } else { "{0}s" -f $elapsedSec }
$hdrTag  = ("TOP .SYS ({0,4})" -f $timeTag)
if ($topDrivers.Count -gt 0) {
$topParts = [System.Collections.Generic.List[string]]::new()
$rank = 1
foreach ($td in $topDrivers) {
$topParts.Add("$rank. $($td.DriverName) (Avg: $($td.AvgUsPerSec) $([char]0x00B5)s/s | Max: $([math]::Round($td.MaxPeakUs, 0)) $([char]0x00B5)s)")
$rank++
}
$ctx.Label.Text += "`r`n$hdrTag | " + ($topParts -join "   ")
} else {
$ctx.Label.Text += "`r`n$hdrTag | Idle (<0.1 $([char]0x00B5)s/s kernel driver ISR/DPC activity)"
}
$lv = $ctx.ListView
$st = $ctx.Sorter
$cbSort = $ctx.ComboSort
if ($null -ne $lv -and -not $lv.IsDisposed) {
$existingKernelRows = @{}
$addedKernelRow     = $false
for ($r = 0; $r -lt $lv.Items.Count; $r++) {
$lvItem = $lv.Items[$r]
$dev = $lvItem.Tag
if ($null -eq $dev) { continue }
$svcKey = if ($dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
if ($dev.IsKernelOnly -eq $true) {
$existingKernelRows[$svcKey] = $lvItem
$kMeta = $ctx.KernelCatalog[$svcKey]
$kRole = if ($null -ne $kMeta -and $kMeta.Role) { $kMeta.Role } else { "System" }
$inheritedMask = if ($ctx.RoleMasks.ContainsKey($kRole)) { $ctx.RoleMasks[$kRole] } else { "All / C0" }
if ($lvItem.SubItems[6].Text -ne $inheritedMask) { $lvItem.SubItems[6].Text = $inheritedMask }
}
$rec = $drvLookup[$svcKey]
if ($null -ne $rec -and ($rec.AvgUsPerSec -gt 0 -or $rec.MaxPeakUs -gt 0)) {
$avgText  = ("{0,6:0.0} $([char]0x00B5)s/s" -f $rec.AvgUsPerSec)
$peakText = ("Max: {0,4:0} $([char]0x00B5)s (1s: {1:0.0})" -f $rec.MaxPeakUs, $rec.UsPerSec)
} else {
$avgText = "   0.0 $([char]0x00B5)s/s"
if ($svcKey -match '^(usbxhci|usb4hostrouter|hdaudbus)$') {
$peakText = "Max:    0 $([char]0x00B5)s (via Wdf01000)"
} elseif ($dev.SortRank -in @(2, 4)) {
$hasTcp = ($drvLookup.ContainsKey("tcpip") -and $drvLookup["tcpip"].AvgUsPerSec -ge 0.5)
$hasNds = ($drvLookup.ContainsKey("ndis")  -and $drvLookup["ndis"].AvgUsPerSec  -ge 0.5)
$viaNet = if ($hasTcp -and -not $hasNds) { "via tcpip.sys" } elseif ($hasNds -and -not $hasTcp) { "via ndis.sys" } else { "via tcpip/ndis" }
$peakText = "Max:    0 $([char]0x00B5)s ($viaNet)"
} elseif ($svcKey -match '^(storahci|stornvme|secnvme|iastor)') {
$peakText = "Max:    0 $([char]0x00B5)s (via storport)"
} else {
$peakText = "Max:    0 $([char]0x00B5)s (1s: 0.0)"
}
}
if ($lvItem.SubItems[3].Text -ne $avgText)  { $lvItem.SubItems[3].Text = $avgText }
if ($lvItem.SubItems[4].Text -ne $peakText) { $lvItem.SubItems[4].Text = $peakText }
& $ctx.StyleRow $lvItem $r $rec
}
if ($ctx.ChkKernel.Checked) {
foreach ($rec in $drvSamples) {
if ($ctx.PciKeys.Contains($rec.ServiceKey)) { continue }
if ($existingKernelRows.ContainsKey($rec.ServiceKey)) { continue }
if ($rec.AvgUsPerSec -lt 1.0 -and $rec.MaxPeakUs -lt 15.0) { continue }
$meta = $ctx.KernelCatalog[$rec.ServiceKey]
$sysTitle  = if ($null -ne $meta) { $meta.Name } else { "[OS] $($rec.DriverName) Subsystem" }
$sysAdvice = if ($null -ne $meta) { $meta.Advice } else { "OS Kernel Driver (Non-PCI)" }
$sysRole   = if ($null -ne $meta -and $meta.Role) { $meta.Role } else { "System" }
$sysMask   = if ($ctx.RoleMasks.ContainsKey($sysRole)) { $ctx.RoleMasks[$sysRole] } else { "All / C0" }
$kItemObj = [PSCustomObject]@{
RawDeviceName        = $sysTitle
ServiceName          = $rec.ServiceKey
DriverTag            = $rec.DriverName
IsDetected           = $true
IsRecommendedOffload = $false
IsKernelOnly         = $true
SortRank             = 90
}
$kLv = New-Object System.Windows.Forms.ListViewItem("KERNEL")
[void]$kLv.SubItems.Add($sysTitle)
[void]$kLv.SubItems.Add($rec.DriverName)
[void]$kLv.SubItems.Add(("{0,6:0.0} $([char]0x00B5)s/s" -f $rec.AvgUsPerSec))
[void]$kLv.SubItems.Add(("Max: {0,4:0} $([char]0x00B5)s (1s: {1:0.0})" -f $rec.MaxPeakUs, $rec.UsPerSec))
[void]$kLv.SubItems.Add("System")
[void]$kLv.SubItems.Add($sysMask)
[void]$kLv.SubItems.Add($sysAdvice)
$kLv.Tag = $kItemObj
& $ctx.StyleRow $kLv $lv.Items.Count $rec
[void]$lv.Items.Add($kLv)
$addedKernelRow = $true
}
}
if ([System.Windows.Forms.Control]::MouseButtons -eq [System.Windows.Forms.MouseButtons]::None) {
if ($null -ne $cbSort -and $cbSort.SelectedIndex -eq 3 -and $null -ne $ctx.Sort1s) {
$lv.BeginUpdate()
& $ctx.Sort1s
for ($r = 0; $r -lt $lv.Items.Count; $r++) {
$it  = $lv.Items[$r]
$dev = $it.Tag
$svcKey = if ($null -ne $dev -and $dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
& $ctx.StyleRow $it $r $drvLookup[$svcKey]
}
$lv.EndUpdate()
} elseif ($st.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None -and
($st.ColumnToSort -in @(3, 4) -or $addedKernelRow)) {
$needsResort = $addedKernelRow
if (-not $needsResort) {
for ($i = 0; $i -lt ($lv.Items.Count - 1); $i++) {
if ($st.Compare($lv.Items[$i], $lv.Items[$i + 1]) -gt 0) {
$needsResort = $true
break
}
}
}
if ($needsResort) {
$lv.BeginUpdate()
$lv.Sort()
for ($r = 0; $r -lt $lv.Items.Count; $r++) {
$it  = $lv.Items[$r]
$dev = $it.Tag
$svcKey = if ($null -ne $dev -and $dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
& $ctx.StyleRow $it $r $drvLookup[$svcKey]
}
$lv.EndUpdate()
}
}
}
}
})
$dpcTimer.Start()
$btnSelRec.Tag = @{
ListView        = $listView
ComboTargetCore = $comboTargetCore
ComboPrio       = $comboPrio
}
$btnSelRec.Add_Click({
$ctx = $this.Tag
$lv  = $ctx.ListView
$matchedRec = 0
$lv.BeginUpdate()
foreach ($lvItem in $lv.Items) {
$dev = $lvItem.Tag
$shouldCheck = ($null -ne $dev -and $dev.IsKernelOnly -ne $true -and [bool]$dev.IsRecommendedOffload)
$lvItem.Checked = $shouldCheck
if ($shouldCheck) { $matchedRec++ }
}
$lv.EndUpdate()
if ($matchedRec -eq 0) {
[System.Windows.Forms.MessageBox]::Show("All primary GPU and Network controllers are already offloaded from Core 0.", "WinUltix - MSI & IRQ Enforcer") | Out-Null
return
}
if ($ctx.ComboTargetCore.SelectedIndex -eq 0 -and $ctx.ComboTargetCore.Items.Count -gt 1) {
$ctx.ComboTargetCore.SelectedIndex = 1
}
if ($ctx.ComboPrio.SelectedIndex -eq 0) { $ctx.ComboPrio.SelectedIndex = 1 }
})
$getCoreMaskBytes = ({
param([uint64]$MaskVal)
$fullBytes = [BitConverter]::GetBytes($MaskVal)
$len = 8
while ($len -gt 1 -and $fullBytes[$len - 1] -eq 0) { $len-- }
[byte[]]$trimmed = New-Object byte[] $len
[Array]::Copy($fullBytes, 0, $trimmed, 0, $len)
return ,$trimmed
}.GetNewClosure())
$getSafeBackupKeyName = ({
param([string]$FullMsiPath)
$relPciPath = $FullMsiPath -replace '^(?i).*?\\Enum\\', '' -replace '(?i)\\Device Parameters\\.*$', ''
$b64Safe = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($relPciPath)).Replace('/', '_')
if ($b64Safe.Length -gt 240) {
$md5 = [System.Security.Cryptography.MD5]::Create()
$hash = [System.BitConverter]::ToString($md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($FullMsiPath))).Replace('-', '')
$md5.Dispose()
return "PCI_$hash"
}
return $b64Safe
}.GetNewClosure())
$btnForceMSI = New-UltixButton -Parent $modal -Text "Apply MSI & Policy" -X 15 -Y 706 -Width 185 -Height 40 -RGB @(150, 60, 60)
$btnForceMSI.Anchor = 'Bottom, Left'
$btnForceMSI.Add_Click({
if ($listView.CheckedItems.Count -eq 0) {
[System.Windows.Forms.MessageBox]::Show("No PCI devices selected. Check the devices you want to configure (or click 'Select $([char]0x2605) GPU/NIC').", "WinUltix - MSI & IRQ Enforcer") | Out-Null
return
}
$changed = 0
$bRoot = "HKLM:\SOFTWARE\WinUltix\MSI_Backup"
$prioSelection = [string]$comboPrio.SelectedItem
$affIdx = $comboTargetCore.SelectedIndex
$affChoice = if ($affIdx -ge 0 -and $affIdx -lt $targetCoreChoices.Count) { $targetCoreChoices[$affIdx] } else { $targetCoreChoices[0] }
[byte[]]$offloadBytes = if ($affChoice.Mode -eq "Pin" -and $affChoice.Mask -gt 0) { &$getCoreMaskBytes $affChoice.Mask } else { $null }
foreach ($lvItem in $listView.CheckedItems) {
$dev = $lvItem.Tag
if ($null -eq $dev -or $dev.IsKernelOnly -eq $true) { continue }
$irqRoot = $dev.ActionData.IrqMgmtPath
$msiPath = $dev.ActionData.Path
$affPath = $dev.ActionData.AffinityPath
$safeKey = &$getSafeBackupKeyName $msiPath
$devBackupKey = "$bRoot\$safeKey"
$createdNewBackup = $false
$isStorageSpread = ($dev.DeviceRole -eq "Storage" -or $dev.DevicePolicy -eq 5)
$applyBlock = {
Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value 1 -Type DWord -Module "Z7_Hardware"
if ($prioSelection -ne "Keep Current") {
switch ($prioSelection) {
"High (3)"            { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 3 -Type DWord -Module "Z7_Hardware" }
"Normal (2)"          { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 2 -Type DWord -Module "Z7_Hardware" }
"Low (1)"             { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 1 -Type DWord -Module "Z7_Hardware" }
"Undefined (Default)" { Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -Module "Z7_Hardware" }
}
}
if ($isStorageSpread) {
if ($dev.DevicePolicy -ne 5) {
Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 5 -Type DWord -Module "Z7_Hardware"
}
Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -Module "Z7_Hardware"
if ($affChoice.Mode -eq "Pin") {
Write-GUI "    [*] Enforced/preserved Multi-Queue 'Spread' (DevicePolicy=5) on storage controller: $($dev.RawDeviceName)"
}
} elseif ($affChoice.Mode -eq "Pin" -and $null -ne $offloadBytes) {
Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 4 -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $affPath -Name "AssignmentSetOverride" -Value $offloadBytes -Type Binary -Module "Z7_Hardware"
} elseif ($affChoice.Mode -eq "Default") {
Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -Module "Z7_Hardware"
}
}
try {
if (-not (Test-Path -LiteralPath $devBackupKey)) {
$createdNewBackup = $true
Set-UltixRegValue -Path $devBackupKey -Name "DeviceName" -Value ([string]$dev.RawDeviceName) -Type String -Module "Z7_Hardware"
$oldMsi = (Get-ItemProperty -LiteralPath $msiPath -Name "MSISupported" -ErrorAction SilentlyContinue).MSISupported
if ($null -eq $oldMsi) { $oldMsi = 255 }
Set-UltixRegValue -Path $devBackupKey -Name "MSISupported" -Value $oldMsi -Type DWord -Module "Z7_Hardware"
if (Test-Path -LiteralPath $affPath) {
Set-UltixRegValue -Path $devBackupKey -Name "AffinityKeyExisted" -Value 1 -Type DWord -Module "Z7_Hardware"
$affProps = Get-ItemProperty -LiteralPath $affPath -ErrorAction SilentlyContinue
$oldPrio  = if ($null -ne $affProps.InterruptPriority) { $affProps.InterruptPriority } else { 255 }
$oldPol   = if ($null -ne $affProps.DevicePolicy) { $affProps.DevicePolicy } else { 255 }
Set-UltixRegValue -Path $devBackupKey -Name "InterruptPriority" -Value $oldPrio -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $devBackupKey -Name "DevicePolicy" -Value $oldPol -Type DWord -Module "Z7_Hardware"
if ($null -ne $affProps.AssignmentSetOverride) {
Set-UltixRegValue -Path $devBackupKey -Name "AssignmentSetOverride" -Value ([byte[]]$affProps.AssignmentSetOverride) -Type Binary -Module "Z7_Hardware"
}
} else {
Set-UltixRegValue -Path $devBackupKey -Name "AffinityKeyExisted" -Value 0 -Type DWord -Module "Z7_Hardware"
}
}
try {
& $applyBlock
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
[void](Invoke-UltixStep -Command "Grant-UltixRegistryKeyAccess '$irqRoot'" -Action {
Grant-UltixRegistryKeyAccess -RegistryPath $irqRoot
Grant-UltixRegistryKeyAccess -RegistryPath $msiPath
if (Test-Path -LiteralPath $affPath) { Grant-UltixRegistryKeyAccess -RegistryPath $affPath }
} -SuccessOutput "Escalated TrustedInstaller ACL on PCI Interrupt Management" -Module "Z7_Hardware")
& $applyBlock
}
Write-GUI " -> Configured IRQ/MSI policy: $($dev.RawDeviceName)"
$changed++
} catch {
$applyErr = $_.Exception.Message
if ($createdNewBackup -and (Test-Path -LiteralPath $devBackupKey)) {
try {
Remove-UltixRegItem -Path $devBackupKey -IgnoreMissing -Module "Z7_Hardware"
} catch {
Write-GUI "    [!] Failed to roll back orphaned MSI_Backup entry for $($dev.RawDeviceName): $($_.Exception.Message)"
}
}
Write-GUI " -> [!] Failed to modify IRQ/MSI policy for $($dev.RawDeviceName): $applyErr"
}
}
&$refreshData
if ($changed -gt 0) {
Set-UltixRebootRequired -Reason "MSI/IRQ"
[System.Windows.Forms.MessageBox]::Show("Successfully configured MSI & IRQ policy for $changed device(s).`nOriginal states backed up.`nPlease reboot your PC.", "Reboot Required") | Out-Null
}
}.GetNewClosure())
$btnRevertMSI = New-UltixButton -Parent $modal -Text "Restore Original State" -X 208 -Y 706 -Width 205 -Height 40 -RGB @(100, 100, 100)
$btnRevertMSI.Anchor = 'Bottom, Left'
$btnRevertMSI.Add_Click({
if ($listView.CheckedItems.Count -eq 0) {
[System.Windows.Forms.MessageBox]::Show("Check the PCI device(s) you want to restore to factory defaults.", "WinUltix - Restore MSI State") | Out-Null
return
}
$bRoot       = "HKLM:\SOFTWARE\WinUltix\MSI_Backup"
$legacyBRoot = "HKCU:\Software\WinUltix\MSI_Backup"
foreach ($lvItem in $listView.CheckedItems) {
$dev = $lvItem.Tag
if ($null -eq $dev -or $dev.IsKernelOnly -eq $true) { continue }
$irqRoot = $dev.ActionData.IrqMgmtPath
$msiPath = $dev.ActionData.Path
$affPath = $dev.ActionData.AffinityPath
$safeKey = &$getSafeBackupKeyName $msiPath
$devBackupKey = if (Test-Path -LiteralPath "$bRoot\$safeKey") { "$bRoot\$safeKey" } elseif (Test-Path -LiteralPath "$legacyBRoot\$safeKey") { "$legacyBRoot\$safeKey" } else { "$bRoot\$safeKey" }
$revertBlock = {
if (Test-Path -LiteralPath $devBackupKey) {
$bProps = Get-ItemProperty -LiteralPath $devBackupKey -ErrorAction SilentlyContinue
if ($null -ne $bProps.MSISupported) {
if ($bProps.MSISupported -eq 255 -or $bProps.MSISupported -eq -1) {
Remove-UltixRegItem -Path $msiPath -Name "MSISupported" -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value $bProps.MSISupported -Type DWord -Module "Z7_Hardware"
}
}
if ($bProps.AffinityKeyExisted -eq 0) {
Remove-UltixRegItem -Path $affPath -IgnoreMissing -Module "Z7_Hardware"
} elseif (Test-Path -LiteralPath $affPath) {
if ($bProps.InterruptPriority -eq 255 -or $null -eq $bProps.InterruptPriority) {
Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value $bProps.InterruptPriority -Type DWord -Module "Z7_Hardware"
}
if ($bProps.DevicePolicy -eq 255 -or $null -eq $bProps.DevicePolicy) {
Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value $bProps.DevicePolicy -Type DWord -Module "Z7_Hardware"
}
if ($null -ne $bProps.AssignmentSetOverride) {
Set-UltixRegValue -Path $affPath -Name "AssignmentSetOverride" -Value ([byte[]]$bProps.AssignmentSetOverride) -Type Binary -Module "Z7_Hardware"
} else {
Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -Module "Z7_Hardware"
}
}
Remove-UltixRegItem -Path $devBackupKey -IgnoreMissing -Module "Z7_Hardware"
} elseif ($dev.DeviceRole -eq "Storage") {
Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value 1 -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 5 -Type DWord -Module "Z7_Hardware"
Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -Module "Z7_Hardware"
} else {
if (Test-Path -LiteralPath $affPath) {
Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -Module "Z7_Hardware"
}
}
}
try {
try {
& $revertBlock
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
[void](Invoke-UltixStep -Command "Grant-UltixRegistryKeyAccess '$irqRoot'" -Action {
Grant-UltixRegistryKeyAccess -RegistryPath $irqRoot
Grant-UltixRegistryKeyAccess -RegistryPath $msiPath
if (Test-Path -LiteralPath $affPath) { Grant-UltixRegistryKeyAccess -RegistryPath $affPath }
} -SuccessOutput "Escalated TrustedInstaller ACL on PCI Interrupt Management" -Module "Z7_Hardware")
& $revertBlock
}
Write-GUI " -> Reverted IRQ/MSI state to factory defaults: $($dev.RawDeviceName)"
Set-UltixRebootRequired -Reason "MSI/IRQ"
} catch {
Write-GUI " -> [!] Failed to revert IRQ/MSI state for $($dev.RawDeviceName): $($_.Exception.Message)"
}
}
&$refreshData
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 421 -Y 706 -Width 95 -Height 40 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$lblIrqLegend = New-Object System.Windows.Forms.Label
$lblIrqLegend.UseMnemonic = $false
$lblIrqLegend.Text = "IRQ MASK : Default = Core 0 | 0x.. (C#) = Hex Mask (e.g. 0xC -> Core 1) | Spread = All Cores`r`nKERNEL   : -> Mask = Inherited from PCI device | -> Mask* = Mixed masks | All / C0 = OS Timer"
$lblIrqLegend.Location = New-Object System.Drawing.Point(524, 706)
$lblIrqLegend.Size = New-Object System.Drawing.Size(726, 40)
$lblIrqLegend.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
$lblIrqLegend.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 220, 232)
$lblIrqLegend.Font = $fntMonoBold90
$lblIrqLegend.BorderStyle = "FixedSingle"
$lblIrqLegend.Padding = New-Object System.Windows.Forms.Padding(8, 4, 4, 2)
$lblIrqLegend.Anchor = 'Bottom, Left, Right'
$modal.Controls.AddRange(@($lblDesc, $lblWarning, $lblDpcMonitor, $lblDpcLegend, $lblPrio, $comboPrio, $lblTargetCore, $comboTargetCore, $chkShowKernel, $lblSort, $comboSort, $listView, $lblDeviceDetails, $lblIrqLegend))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$dpcTimer.Stop()
$dpcTimer.Tag = $null
$dpcTimer.Dispose()
try { [WinUltix.DpcDriverProfiler]::Stop() } catch { }
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
function Get-HardwareState_Network {
if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$globalOffload = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
if ($globalOffload) {
$isGlobalRssOpt = ($globalOffload.ReceiveSideScaling -eq 'Enabled')
$results.Add([PSCustomObject]@{
UIDisplayName = "[Global] TCP Receive-Side Scaling (RSS)"
IsOptimized   = $isGlobalRssOpt
Note          = "[LIVE / NO REBOOT] Enables global TCP Receive-Side Scaling so network DPC processing spreads across multiple CPU cores instead of saturating Core 0."
ActionData    = @{ Type="GlobalRSS" }
})
$isGlobalRscOpt = ($globalOffload.ReceiveSegmentCoalescing -eq 'Disabled')
$results.Add([PSCustomObject]@{
UIDisplayName = "[Global] TCP Recv Segment Coalescing (RSC)"
IsOptimized   = $isGlobalRscOpt
Note          = "[LIVE / NO REBOOT] Disables global TCP Receive Segment Coalescing. Stops Windows from buffering and batching incoming packets, reducing online ping jitter."
ActionData    = @{ Type="GlobalRSC" }
})
}
$adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
$totalAdapters = [math]::Max(1, $adapters.Count)
$adapterIdx = 0
foreach ($adapter in $adapters) {
$adapterIdx++
$baseProg = 15 + [int]((($adapterIdx - 1) / $totalAdapters) * 80)
if ($null -ne $UltixSync) { $UltixSync.Progress = $baseProg }
$name = $adapter.Name
$statusSuffix = if ($adapter.Status -ne 'Up') { " (Offline)" } else { "" }
$adapterDispName = "$name$statusSuffix"
$tcpPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($adapter.InterfaceGuid)"
$tcpNoDelay = (Get-ItemProperty -Path $tcpPath -Name "TCPNoDelay" -ErrorAction SilentlyContinue).TCPNoDelay
$tcpAck = (Get-ItemProperty -Path $tcpPath -Name "TcpAckFrequency" -ErrorAction SilentlyContinue).TcpAckFrequency
$isTcpOpt = ($tcpNoDelay -eq 1 -and $tcpAck -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] TCPNoDelay & AckFrequency"
IsOptimized   = $isTcpOpt
Note          = "[ADAPTER RESTART] Sets TCPNoDelay=1 & TcpAckFrequency=1 (disables Nagle's algorithm). Dispatches small TCP packets immediately instead of waiting for ACKs."
ActionData    = @{ Type="TCP"; AdapterName=$name; InterfaceGuid=$adapter.InterfaceGuid }
})
$enumPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($adapter.PnPDeviceID)"
$wdfPath  = "$enumPath\Device Parameters\WDF"
$drvRel   = (Get-ItemProperty -LiteralPath $enumPath -Name "Driver" -ErrorAction SilentlyContinue).Driver
$clsPath  = if (-not [string]::IsNullOrWhiteSpace($drvRel)) { "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$drvRel" } else { $null }
if (Test-Path -LiteralPath $wdfPath) {
$wdfIdle = (Get-ItemProperty -LiteralPath $wdfPath -Name "IdleInWorkingState" -ErrorAction SilentlyContinue).IdleInWorkingState
$isPowerOpt = ($null -ne $wdfIdle -and [int]$wdfIdle -eq 0)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Power Management (Sleep)"
IsOptimized   = $isPowerOpt
Note          = "[REBOOT / ADAPTER RESTART] Writes WDF IdleInWorkingState=0 (NetAdapterCx) so Windows never powers down the NIC during idle windows (prevents sudden micro-disconnects)."
ActionData    = @{ Type="Power"; PowerMode="WDF"; AdapterName=$name; RegPath=$wdfPath; InterfaceGuid=$adapter.InterfaceGuid }
})
} elseif (-not [string]::IsNullOrWhiteSpace($clsPath) -and (Test-Path -LiteralPath $clsPath)) {
$caps = (Get-ItemProperty -LiteralPath $clsPath -Name "PnPCapabilities" -ErrorAction SilentlyContinue).PnPCapabilities
$isPowerOpt = ($null -ne $caps -and (([int]$caps -band 24) -eq 24))
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Power Management (Sleep)"
IsOptimized   = $isPowerOpt
Note          = "[REBOOT / ADAPTER RESTART] Writes PnPCapabilities=24 to the NDIS Class key so Windows never powers down the NIC during idle windows (prevents sudden micro-disconnects)."
ActionData    = @{ Type="Power"; PowerMode="NDIS"; AdapterName=$name; RegPath=$clsPath; InterfaceGuid=$adapter.InterfaceGuid }
})
}
$ndisTweaks = [ordered]@{
"*InterruptModeration" = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables NIC interrupt coalescing so arriving packets raise IRQs immediately instead of waiting in a driver batching window." }
"*FlowControl"         = @{ Opt = "0";    Def = "3";    Note = "[ADAPTER RESTART] Disables IEEE 802.3x Pause Frames. Prevents switch/router backpressure stalls during bursty traffic on gaming LANs." }
"*JumboPacket"         = @{ Opt = "1514"; Def = "1514"; Note = "[ADAPTER RESTART] Locks standard 1514-byte Ethernet MTU. Avoids packet fragmentation overhead with internet routers and game servers." }
"*EEE"                 = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables Energy-Efficient Ethernet (802.3az). Eliminates multi-millisecond PHY wake-up latency spikes after short idle gaps." }
"EEELinkAdvertisement" = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Stops the NIC from negotiating Energy-Efficient Ethernet low-power idle states with your router or switch." }
"AdvancedEEE"          = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables vendor Advanced EEE link power-down transitions that introduce periodic ping spikes." }
"EnableGreenEthernet"  = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables Realtek Green Ethernet PHY power throttling to maintain constant link responsiveness." }
"PowerSavingMode"      = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables adapter Power Saving Mode so transceiver clocks stay locked at full speed." }
}
$allAdvProps = @(Get-NetAdapterAdvancedProperty -Name $name -ErrorAction SilentlyContinue)
foreach ($key in $ndisTweaks.Keys) {
$prop = $allAdvProps | Where-Object { $_.RegistryKeyword -eq $key } | Select-Object -First 1
if ($null -ne $prop) {
$optVal = $ndisTweaks[$key].Opt
$defVal = $ndisTweaks[$key].Def
$validVals = @($prop.ValidRegistryValues | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($validVals.Count -gt 0 -and ($validVals -notcontains $optVal)) { continue }
if ($validVals.Count -gt 0 -and ($validVals -notcontains $defVal)) {
$fallbackDef = $validVals | Where-Object { $_ -ne $optVal } | Select-Object -Last 1
if (-not [string]::IsNullOrWhiteSpace($fallbackDef)) { $defVal = $fallbackDef }
}
$curVal = [string]($prop.RegistryValue | Select-Object -First 1)
$isNdisOpt = ($curVal -eq $optVal)
$propDispName = [string]$prop.DisplayName
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] NDIS: $propDispName"
IsOptimized   = $isNdisOpt
Note          = $ndisTweaks[$key].Note
ActionData    = @{
Type          = "NDIS"
AdapterName   = $name
InterfaceGuid = $adapter.InterfaceGuid
Key           = $key
Value         = $optVal
DefaultValue  = $defVal
}
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = [math]::Min(95, $baseProg + 40) }
$rss = Get-NetAdapterRss -Name $name -ErrorAction SilentlyContinue
if ($rss) {
$isRssOpt = ([bool]$rss.Enabled -eq $true)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Receive Side Scaling (RSS)"
IsOptimized   = $isRssOpt
Note          = "[ADAPTER RESTART] Keeps per-adapter Receive Side Scaling enabled so incoming packet queues distribute across multiple CPU cores."
ActionData    = @{ Type="RSS"; AdapterName=$name }
})
}
$rsc = Get-NetAdapterRsc -Name $name -ErrorAction SilentlyContinue
if ($rsc) {
$isRscOpt = ([bool]$rsc.IPv4Enabled -eq $false)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Recv Segment Coalescing (RSC)"
IsOptimized   = $isRscOpt
Note          = "[ADAPTER RESTART] Disables per-adapter IPv4 Receive Segment Coalescing to prevent packet batching delays in real-time games."
ActionData    = @{ Type="RSC"; AdapterName=$name }
})
}
$lso = Get-NetAdapterLso -Name $name -ErrorAction SilentlyContinue
if ($lso) {
$isLsoOpt = ([bool]$lso.IPv4Enabled -eq $false)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Large Send Offload (LSO)"
IsOptimized   = $isLsoOpt
Note          = "[ADAPTER RESTART] Disables IPv4 Large Send Offload so the NIC stops buffering outgoing segments into oversized frames before transmission."
ActionData    = @{ Type="LSO"; AdapterName=$name }
})
}
$cso = Get-NetAdapterChecksumOffload -Name $name -ErrorAction SilentlyContinue
if ($cso) {
$isCsoOpt = (
[string]$cso.IpIPv4Enabled  -eq 'RxTxEnabled' -and
[string]$cso.TcpIPv4Enabled -eq 'RxTxEnabled' -and
[string]$cso.UdpIPv4Enabled -eq 'RxTxEnabled'
)
$results.Add([PSCustomObject]@{
UIDisplayName = "[$adapterDispName] Checksum Offload (CSO)"
IsOptimized   = $isCsoOpt
Note          = "[ADAPTER RESTART] Keeps hardware IPv4/TCP/UDP checksum offloading active (RxTxEnabled) on NIC silicon to save CPU cycles without adding latency."
ActionData    = @{ Type="CSO"; AdapterName=$name }
})
}
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return $results
}
function Update-NetworkModalList {
param(
[Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Modal,
[Parameter(Mandatory=$true)][System.Windows.Forms.CheckedListBox]$ChkList,
[Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Collections.ArrayList]$LocalData,
[Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable,
[System.Windows.Forms.Label]$NoteLabel = $null
)
if ($Modal.IsDisposed -or $ChkList.IsDisposed) { return }
$uiModal     = $Modal
$uiChkList   = $ChkList
$uiLocalData = $LocalData
$uiNoteLabel = $NoteLabel
$uiChkList.Items.Clear()
$uiLocalData.Clear()
[void]$uiChkList.Items.Add("Scanning physical adapters & NDIS properties in background...", $false)
$sb = (Get-Command -Name Get-HardwareState_Network).ScriptBlock
Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable $ControlsToDisable -OnComplete ({
param($output)
Update-Progress 0
if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiChkList -or $uiChkList.IsDisposed) { return }
$uiChkList.BeginUpdate()
$uiChkList.Items.Clear()
$uiLocalData.Clear()
[array]$auditData = @($output | Where-Object { $null -ne $_ })
foreach ($item in $auditData) {
[void]$uiLocalData.Add($item)
if ($item.IsOptimized) {
[void]$uiChkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false)
} else {
[void]$uiChkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true)
}
}
$uiChkList.EndUpdate()
if ($null -ne $uiNoteLabel -and -not $uiNoteLabel.IsDisposed) {
if ($uiLocalData.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($uiLocalData[0].Note)) {
$uiChkList.SelectedIndex = 0
$uiNoteLabel.Text = [string]$uiLocalData[0].Note
} else {
$uiNoteLabel.Text = "Select any network parameter above to inspect its kernel/NDIS effect."
}
}
}.GetNewClosure())
}
function Start-NetworkOptimizationAsync {
param(
[Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$SelectedItems,
[ValidateSet('Apply', 'Revert')][string]$Mode = 'Apply',
[Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Modal,
[Parameter(Mandatory=$true)][System.Windows.Forms.CheckedListBox]$ChkList,
[Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Collections.ArrayList]$LocalData,
[AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @(),
[System.Windows.Forms.Label]$NoteLabel = $null
)
if ($SelectedItems.Count -eq 0) {
Write-GUI " -> No network items selected."
return
}
$uiModal     = $Modal
$uiChkList   = $ChkList
$uiLocalData = $LocalData
$uiButtons   = $ControlsToDisable
$uiNoteLabel = $NoteLabel
$verb        = if ($Mode -eq 'Apply') { "Optimization" } else { "Revert" }
Write-GUI " -> Dispatching network adapter $verb worker to background Runspace..."
Update-Progress 5
Invoke-AsyncTask -ControlsToDisable $uiButtons -Arguments @($SelectedItems, $Mode) -ScriptBlock {
param([array]$Items, [string]$Operation)
$total = $Items.Count
$current = 0
$failedCount = 0
$backupRoot = "HKLM:\SOFTWARE\WinUltix\Network_Backup"
$touchedAdapters = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($item in $Items) {
$current++
if ($null -ne $UltixSync) {
$UltixSync.Progress = [int](($current / $total) * 80)
}
$data = $item.ActionData
$name = if ($data.ContainsKey("AdapterName")) { [string]$data.AdapterName } else { "" }
$guid = if ($data.ContainsKey("InterfaceGuid")) { [string]$data.InterfaceGuid } else { "Global" }
$bKey = "$backupRoot\$guid"
if ($Operation -eq 'Apply') {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> Optimizing: $($item.UIDisplayName)") }
try {
switch ($data.Type) {
"GlobalRSS" {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
} -SuccessOutput "Enabled Global TCP RSS" -Module "Z7_Hardware")
}
"GlobalRSC" {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled -ErrorAction Stop
} -SuccessOutput "Disabled Global TCP RSC" -Module "Z7_Hardware")
}
"TCP" {
$path = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
$tcpProps = Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name "TcpAckFrequency" -ErrorAction SilentlyContinue).TcpAckFrequency) {
$oldAck = if ($null -ne $tcpProps -and $null -ne $tcpProps.TcpAckFrequency) { [int]$tcpProps.TcpAckFrequency } else { -1 }
Set-UltixRegValue -Path $bKey -Name "TcpAckFrequency" -Value $oldAck -Type DWord -Module "Z7_Hardware"
}
if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name "TCPNoDelay" -ErrorAction SilentlyContinue).TCPNoDelay) {
$oldNod = if ($null -ne $tcpProps -and $null -ne $tcpProps.TCPNoDelay) { [int]$tcpProps.TCPNoDelay } else { -1 }
Set-UltixRegValue -Path $bKey -Name "TCPNoDelay" -Value $oldNod -Type DWord -Module "Z7_Hardware"
}
Set-UltixRegValue -Path $path -Name "TcpAckFrequency" -Value 1 -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $path -Name "TCPNoDelay" -Value 1 -Type DWord -Module "Z7_Hardware"
}
"Power" {
$pMode      = if ($data.ContainsKey("PowerMode")) { [string]$data.PowerMode } else { "NDIS" }
$regValName = if ($pMode -eq "WDF") { "IdleInWorkingState" } else { "PnPCapabilities" }
$optVal     = if ($pMode -eq "WDF") { 0 } else { 24 }
if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name $regValName -ErrorAction SilentlyContinue).$regValName) {
$oldVal = (Get-ItemProperty -LiteralPath $data.RegPath -Name $regValName -ErrorAction SilentlyContinue).$regValName
if ($null -eq $oldVal) { $oldVal = -1 }
Set-UltixRegValue -Path $bKey -Name $regValName -Value $oldVal -Type DWord -Module "Z7_Hardware"
}
try {
Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $optVal -Type DWord -Module "Z7_Hardware"
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
[void](Invoke-UltixStep -Command "Grant-UltixRegistryKeyAccess '$($data.RegPath)'" -Action {
Grant-UltixRegistryKeyAccess -RegistryPath $data.RegPath
} -SuccessOutput "Escalated ACL on NIC Power key" -Module "Z7_Hardware")
Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $optVal -Type DWord -Module "Z7_Hardware"
}
Set-UltixRebootRequired -Reason "NIC Power"
}
"NDIS" {
$targetProp = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction SilentlyContinue |
Where-Object { $_.RegistryKeyword -eq $data.Key } |
Select-Object -First 1
if ($null -ne $targetProp) {
$curVal = [string]($targetProp.RegistryValue | Select-Object -First 1)
if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name $data.Key -ErrorAction SilentlyContinue).$($data.Key)) {
if (-not [string]::IsNullOrWhiteSpace($curVal)) {
Set-UltixRegValue -Path $bKey -Name $data.Key -Value $curVal -Type String -Module "Z7_Hardware"
}
}
[void](Invoke-UltixStep -Command "Set-NetAdapterAdvancedProperty -Name '$name' -RegistryKeyword '$($data.Key)' -RegistryValue '$($data.Value)' -NoRestart" -Action {
$targetProp | Set-NetAdapterAdvancedProperty -RegistryValue $data.Value -NoRestart -ErrorAction Stop
} -SuccessOutput "Enforced $($data.Key)=$($data.Value) on [$name]" -Module "Z7_Hardware")
}
}
"RSS" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterRss -Name '$name' -NoRestart" -Action {
Enable-NetAdapterRss -Name $name -NoRestart -ErrorAction Stop
} -SuccessOutput "Enabled RSS on [$name]" -Module "Z7_Hardware")
}
"RSC" {
[void](Invoke-UltixStep -Command "Disable-NetAdapterRsc -Name '$name' -IPv4 -NoRestart" -Action {
Disable-NetAdapterRsc -Name $name -IPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Disabled IPv4 RSC on [$name]" -Module "Z7_Hardware")
}
"LSO" {
[void](Invoke-UltixStep -Command "Disable-NetAdapterLso -Name '$name' -IPv4 -NoRestart" -Action {
Disable-NetAdapterLso -Name $name -IPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Disabled IPv4 LSO on [$name]" -Module "Z7_Hardware")
}
"CSO" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterChecksumOffload -Name '$name' -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart" -Action {
Enable-NetAdapterChecksumOffload -Name $name -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Enabled IPv4 Checksum Offload on [$name]" -Module "Z7_Hardware")
}
}
if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$touchedAdapters.Add($name) }
} catch {
$failedCount++
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to apply: $($item.UIDisplayName) ($($_.Exception.Message))") }
}
} else {
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> Reverting to Default: $($item.UIDisplayName)") }
try {
switch ($data.Type) {
"GlobalRSS" {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
} -SuccessOutput "Restored Global TCP RSS" -Module "Z7_Hardware")
}
"GlobalRSC" {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled -ErrorAction Stop
} -SuccessOutput "Restored Global TCP RSC" -Module "Z7_Hardware")
}
"TCP" {
$path = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
$bTcp = Get-ItemProperty -LiteralPath $bKey -ErrorAction SilentlyContinue
if ($null -ne $bTcp -and $null -ne $bTcp.TcpAckFrequency) {
if ($bTcp.TcpAckFrequency -eq -1 -or $bTcp.TcpAckFrequency -eq 4294967295) {
Remove-UltixRegItem -Path $path -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $path -Name "TcpAckFrequency" -Value $bTcp.TcpAckFrequency -Type DWord -Module "Z7_Hardware"
}
Remove-UltixRegItem -Path $bKey -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7_Hardware"
} else {
Remove-UltixRegItem -Path $path -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7_Hardware"
}
if ($null -ne $bTcp -and $null -ne $bTcp.TCPNoDelay) {
if ($bTcp.TCPNoDelay -eq -1 -or $bTcp.TCPNoDelay -eq 4294967295) {
Remove-UltixRegItem -Path $path -Name "TCPNoDelay" -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $path -Name "TCPNoDelay" -Value $bTcp.TCPNoDelay -Type DWord -Module "Z7_Hardware"
}
Remove-UltixRegItem -Path $bKey -Name "TCPNoDelay" -IgnoreMissing -Module "Z7_Hardware"
} else {
Remove-UltixRegItem -Path $path -Name "TCPNoDelay" -IgnoreMissing -Module "Z7_Hardware"
}
}
"Power" {
$pMode      = if ($data.ContainsKey("PowerMode")) { [string]$data.PowerMode } else { "NDIS" }
$regValName = if ($pMode -eq "WDF") { "IdleInWorkingState" } else { "PnPCapabilities" }
$defVal     = if ($pMode -eq "WDF") { 1 } else { 0 }
$oldVal     = (Get-ItemProperty -LiteralPath $bKey -Name $regValName -ErrorAction SilentlyContinue).$regValName
$revertPowerBlock = {
if ($null -ne $oldVal) {
if ($oldVal -eq -1 -or $oldVal -eq 4294967295) {
Remove-UltixRegItem -Path $data.RegPath -Name $regValName -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $oldVal -Type DWord -Module "Z7_Hardware"
}
Remove-UltixRegItem -Path $bKey -Name $regValName -IgnoreMissing -Module "Z7_Hardware"
} else {
Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $defVal -Type DWord -Module "Z7_Hardware"
}
}
try {
& $revertPowerBlock
} catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
[void](Invoke-UltixStep -Command "Grant-UltixRegistryKeyAccess '$($data.RegPath)'" -Action {
Grant-UltixRegistryKeyAccess -RegistryPath $data.RegPath
} -SuccessOutput "Escalated ACL on NIC Power key" -Module "Z7_Hardware")
& $revertPowerBlock
}
Set-UltixRebootRequired -Reason "NIC Power"
}
"NDIS" {
$savedVal = (Get-ItemProperty -LiteralPath $bKey -Name $data.Key -ErrorAction SilentlyContinue).$($data.Key)
$targetVal = if (-not [string]::IsNullOrWhiteSpace($savedVal)) { $savedVal } else { $data.DefaultValue }
$targetProp = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction SilentlyContinue |
Where-Object { $_.RegistryKeyword -eq $data.Key } |
Select-Object -First 1
if ($null -ne $targetProp) {
[void](Invoke-UltixStep -Command "Set-NetAdapterAdvancedProperty -Name '$name' -RegistryKeyword '$($data.Key)' -RegistryValue '$targetVal' -NoRestart" -Action {
$targetProp | Set-NetAdapterAdvancedProperty -RegistryValue $targetVal -NoRestart -ErrorAction Stop
} -SuccessOutput "Restored $($data.Key)=$targetVal on [$name]" -Module "Z7_Hardware")
}
if (Test-Path -LiteralPath $bKey) {
Remove-UltixRegItem -Path $bKey -Name $data.Key -IgnoreMissing -Module "Z7_Hardware"
}
}
"RSS" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterRss -Name '$name' -NoRestart" -Action {
Enable-NetAdapterRss -Name $name -NoRestart -ErrorAction Stop
} -SuccessOutput "Restored RSS on [$name]" -Module "Z7_Hardware")
}
"RSC" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterRsc -Name '$name' -IPv4 -NoRestart" -Action {
Enable-NetAdapterRsc -Name $name -IPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Restored IPv4 RSC on [$name]" -Module "Z7_Hardware")
}
"LSO" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterLso -Name '$name' -IPv4 -NoRestart" -Action {
Enable-NetAdapterLso -Name $name -IPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Restored IPv4 LSO on [$name]" -Module "Z7_Hardware")
}
"CSO" {
[void](Invoke-UltixStep -Command "Enable-NetAdapterChecksumOffload -Name '$name' -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart" -Action {
Enable-NetAdapterChecksumOffload -Name $name -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart -ErrorAction Stop
} -SuccessOutput "Restored IPv4 Checksum Offload on [$name]" -Module "Z7_Hardware")
}
}
if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$touchedAdapters.Add($name) }
} catch {
$failedCount++
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to revert: $($item.UIDisplayName) ($($_.Exception.Message))") }
}
}
}
foreach ($aName in @($touchedAdapters)) {
try {
[void](Invoke-UltixStep -Command "Restart-NetAdapter -Name '$aName'" -Action {
Restart-NetAdapter -Name $aName -ErrorAction Stop
} -SuccessOutput "Re-initialized adapter [$aName]" -Module "Z7_Hardware")
} catch {
$failedCount++
if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to restart adapter [$aName]: $($_.Exception.Message)") }
}
}
if ($touchedAdapters.Count -gt 0) {
if ($null -ne $UltixSync) {
$UltixSync.Logs.Enqueue(" -> Waiting for NDIS adapter re-initialization (2s)...")
$UltixSync.Progress = 95
}
Start-Sleep -Seconds 2
}
if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
return [PSCustomObject]@{ FailedCount = $failedCount }
} -OnComplete ({
param($output)
Update-Progress 0
$res = @($output | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("FailedCount").Count -gt 0 }) | Select-Object -Last 1
$errCnt = if ($null -ne $res) { [int]$res.FailedCount } else { 0 }
if ($errCnt -gt 0) {
Write-GUI " -> [!] Network adapter $verb completed with $errCnt error(s).`n"
} else {
Write-GUI " -> Network adapter $verb completed.`n"
}
Update-NetworkModalList -Modal $uiModal -ChkList $uiChkList -LocalData $uiLocalData -ControlsToDisable $uiButtons -NoteLabel $uiNoteLabel
}.GetNewClosure())
}
function Show-NetworkModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(780, 620); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(780, 620)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntDesc    = New-Object System.Drawing.Font("Segoe UI", 10)
$fntWarn    = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$fntList    = New-Object System.Drawing.Font("Consolas", 10.5)
$fntNote    = New-Object System.Drawing.Font("Segoe UI", 9.0)
$localFonts.AddRange([System.Drawing.Font[]]@($fntDesc, $fntWarn, $fntList, $fntNote))
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(730, 34); $lblDesc.Font = $fntDesc; $lblDesc.Anchor = 'Top, Left, Right'
$lblWarning = New-Object System.Windows.Forms.Label; $lblWarning.Text = "[!] Applying or reverting NDIS settings will momentarily re-initialize the network adapter."; $lblWarning.Location = New-Object System.Drawing.Point(15, 52); $lblWarning.Size = New-Object System.Drawing.Size(495, 20); $lblWarning.Font = $fntWarn; $lblWarning.ForeColor = [System.Drawing.Color]::Orange; $lblWarning.Anchor = 'Top, Left, Right'
$btnSelAllNet  = New-UltixButton -Parent $modal -Text "Select All" -X 515 -Y 47 -Width 110 -Height 28 -RGB @(50, 53, 58)
$btnSelAllNet.Anchor = 'Top, Right'
$btnSelNoneNet = New-UltixButton -Parent $modal -Text "Deselect All" -X 635 -Y 47 -Width 110 -Height 28 -RGB @(50, 53, 58)
$btnSelNoneNet.Anchor = 'Top, Right'
$chkList = New-Object System.Windows.Forms.CheckedListBox; $chkList.Location = New-Object System.Drawing.Point(15, 80); $chkList.Size = New-Object System.Drawing.Size(730, 360); $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38); $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245); $chkList.BorderStyle = "FixedSingle"; $chkList.Font = $fntList; $chkList.CheckOnClick = $false; $chkList.HorizontalScrollbar = $true; $chkList.Anchor = 'Top, Bottom, Left, Right'
$lblItemNote = New-Object System.Windows.Forms.Label
$lblItemNote.Location = New-Object System.Drawing.Point(15, 448)
$lblItemNote.Size = New-Object System.Drawing.Size(730, 66)
$lblItemNote.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$lblItemNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 215, 235)
$lblItemNote.Font = $fntNote
$lblItemNote.BorderStyle = "FixedSingle"
$lblItemNote.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 4)
$lblItemNote.Text = "Scanning physical adapters & NDIS properties..."
$lblItemNote.Anchor = 'Bottom, Left, Right'
$btnSelAllNet.Add_Click({
$chkList.BeginUpdate()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $true) }
$chkList.EndUpdate()
}.GetNewClosure())
$btnSelNoneNet.Add_Click({
$chkList.BeginUpdate()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $false) }
$chkList.EndUpdate()
}.GetNewClosure())
$localData = New-Object System.Collections.ArrayList
$chkList.Add_SelectedIndexChanged({
if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
$lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
}
}.GetNewClosure())
$btnEngage  = New-UltixButton -Parent $modal -Text "Optimize Checked" -X 15 -Y 524 -Width 180 -Height 38 -RGB @(150, 60, 60)
$btnEngage.Anchor = 'Bottom, Left'
$btnRevert  = New-UltixButton -Parent $modal -Text "Restore Checked Defaults" -X 203 -Y 524 -Width 225 -Height 38 -RGB @(100, 100, 100)
$btnRevert.Anchor = 'Bottom, Left'
$btnRefresh = New-UltixButton -Parent $modal -Text "Refresh Audit" -X 436 -Y 524 -Width 145 -Height 38 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Bottom, Left'
$btnClose   = New-UltixButton -Parent $modal -Text "Close" -X 589 -Y 524 -Width 156 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$actionButtons = @($btnEngage, $btnRevert, $btnRefresh)
$btnRefresh.Add_Click({
Update-NetworkModalList -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
}.GetNewClosure())
$btnEngage.Add_Click({
$queue = @()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
if ($chkList.GetItemChecked($i) -and $i -lt $localData.Count) {
$queue += $localData[$i]
}
}
Start-NetworkOptimizationAsync -SelectedItems $queue -Mode "Apply" -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
}.GetNewClosure())
$btnRevert.Add_Click({
$queue = @()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
if ($chkList.GetItemChecked($i) -and $i -lt $localData.Count) {
$queue += $localData[$i]
}
}
Start-NetworkOptimizationAsync -SelectedItems $queue -Mode "Revert" -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
}.GetNewClosure())
$modal.Controls.AddRange(@($lblDesc, $lblWarning, $chkList, $lblItemNote))
Update-NetworkModalList -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
function Resolve-UltixUsbEndpointInfo {
param(
[Parameter(Mandatory=$true)][PSCustomObject]$PhysDevice
)
$deviceNodes = @(
[PSCustomObject]@{
DevId   = $PhysDevice.DevId
Name    = $PhysDevice.BaseName
BusName = $PhysDevice.BusName
Service = $PhysDevice.BaseService
Class   = $PhysDevice.BaseClass
}
) + @($PhysDevice.Children)
$bestName = $PhysDevice.BusName
if ([string]::IsNullOrWhiteSpace($bestName) -or $bestName -match '^(?i)(USB Receiver|USB Composite Device|Generic|USB Input Device|HID[\s-])') {
foreach ($n in $deviceNodes) {
if (-not [string]::IsNullOrWhiteSpace($n.BusName) -and $n.BusName -notmatch '^(?i)(USB Receiver|USB Composite Device|Generic|USB Input Device)') {
$bestName = $n.BusName
break
}
}
}
if ([string]::IsNullOrWhiteSpace($bestName) -or $bestName -match '^(?i)(USB Composite Device|Generic|USB Input Device|HID[\s-])') {
foreach ($n in $deviceNodes) {
if (-not [string]::IsNullOrWhiteSpace($n.Name) -and $n.Name -notmatch '^(?i)(USB Composite Device|USB Input Device|HID[\s-]|Generic)') {
$bestName = $n.Name
break
}
}
}
if ([string]::IsNullOrWhiteSpace($bestName)) { $bestName = $PhysDevice.BaseName }
$activeSvc    = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { $PhysDevice.BaseClass }
$isStorage    = $false
$isCardReader = $false
$isAudio      = $false
$isVr         = $false
$isCam        = $false
$isBt         = $false
$isHub        = ($PhysDevice.BaseService -match '^(?i)(USBHUB3|usbhub)$')
$isOnboardMcu = ($bestName -match '(?i)(AURA\s*LED|Mystic\s*Light|RGB\s*Fusion|Polychrome|ITE\s*Device|Nuvoton)')
$isWirelessRx = ($bestName -match '(?i)(Receiver|Lightspeed|HyperSpeed|Dongle|2\.4G|Unifying|Bolt)')
$hasMou       = $false
$hasKbd       = $false
$mi00IsKbd    = $false
$mi00IsMou    = $false
if ($PhysDevice.BaseClass -eq "Bluetooth" -or $PhysDevice.BaseService -match '^(?i)(BTHUSB|BTHMINI|ibtusb|BtFilter|RtkBtFilter)$' -or $bestName -match '(?i)\b(BT|Bluetooth)\b') {
$isBt = $true
$activeSvc = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { "BTHUSB" }
}
foreach ($n in $deviceNodes) {
if ($isBt) { break }
if ($n.Service -match '^(?i)(AmUStor|rtsuer)$' -or ($bestName -match '(?i)\bCard\b' -and $bestName -match '(?i)\bReader\b')) {
$isCardReader = $true
if ($n.Service) { $activeSvc = $n.Service }
}
elseif ($n.Service -match '^(?i)(USBSTOR|UASPStor)$' -or $n.Class -eq "DiskDrive") {
$isStorage = $true
if ($n.Service -match '^(?i)(USBSTOR|UASPStor)$') { $activeSvc = $n.Service }
}
elseif ($n.Class -eq "Bluetooth" -or $n.Service -match '^(?i)(BTHUSB|BTHMINI|ibtusb)$') {
$isBt = $true
$activeSvc = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { "BTHUSB" }
}
elseif ($n.Class -eq "Media" -or $n.Service -match '^(?i)(usbaudio|usbaudio2|iFiUsbAudio)' -or $n.Name -match '(?i)(DAC|iFi|Audio|Headset|Sound)') {
if ($n.Class -ne "AudioEndpoint" -and $n.Class -ne "SoftwareDevice") {
$isAudio = $true
if ($n.Service) { $activeSvc = $n.Service }
}
}
elseif ($n.Name -match '(?i)(Valve Index|Steam Frame|VR|HMD|Lighthouse|Bigscreen Beyond)') {
$isVr = $true
if ($n.Service) { $activeSvc = $n.Service }
}
elseif ($n.Service -eq "usbvideo" -or $n.Class -in @("Camera", "Image")) {
$isCam = $true
if ($n.Service) { $activeSvc = $n.Service }
}
elseif ($n.Service -match '^(?i)(USBHUB3|usbhub)$') {
$isHub = $true
$activeSvc = $n.Service
}
elseif ($n.Service -eq "mouhid" -or $n.Class -eq "Mouse") {
$hasMou = $true
if ($n.DevId -match '(?i)&MI_00' -or $n.DevId -notmatch '(?i)&MI_0[1-9]') { $mi00IsMou = $true }
}
elseif ($n.Service -eq "kbdhid" -or $n.Class -eq "Keyboard") {
$hasKbd = $true
if ($n.DevId -match '(?i)&MI_00' -or $n.DevId -notmatch '(?i)&MI_0[1-9]') { $mi00IsKbd = $true }
}
}
$linkSpeed = if ($PhysDevice.PSObject.Properties['LinkSpeed']) { [string]$PhysDevice.LinkSpeed } else { "" }
$role               = "[USB DEVICE]"
$shortTag           = "[HID]"
$winHub             = $false
$winStorage         = $false
$winThrottledStor   = $false
$winVr              = $false
$winAudio           = $false
$winCam             = $false
$winMouse           = $false
$winMouseHighSpeed  = $false
$winHeavy           = $false
if ($isHub) {
$role = "[USB HUB]"; $shortTag = "[HUB]"; $winHub = $true
} elseif ($isOnboardMcu) {
$role = "[ONBOARD MCU]"; $shortTag = "[MCU]"; $activeSvc = "Internal PCB RGB - Idle"
} elseif ($isBt) {
$role = "[BLUETOOTH]"; $shortTag = "[BT]"
} elseif ($isCardReader) {
$role = "[CARD READER]"; $shortTag = "[CARD]"
} elseif ($isStorage) {
$role = "[STORAGE]"; $shortTag = "[STORAGE]"; $winStorage = $true; $winHeavy = $true
if ($linkSpeed -match '(?i)(High-Speed|Full-Speed|480\s*Mbps|12\s*Mbps|USB\s*2\.0)') {
$winThrottledStor = $true
}
} elseif ($isVr) {
$role = "[VR / HMD]"; $shortTag = "[VR]"; $winVr = $true
} elseif ($isAudio) {
$role = "[AUDIO / DAC]"; $shortTag = "[AUDIO]"; $winAudio = $true; $winHeavy = $true
} elseif ($isCam) {
$role = "[VIDEO / CAM]"; $shortTag = "[CAM]"; $winCam = $true; $winHeavy = $true
} elseif ($hasMou -and $hasKbd) {
if ($isWirelessRx -or $mi00IsMou -or -not $mi00IsKbd) {
$role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "mouhid"; $winMouse = $true
} else {
$role = "[KEYBOARD]"; $shortTag = "[KBD]"; $activeSvc = "kbdhid"
}
} elseif ($hasMou) {
$role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "mouhid"; $winMouse = $true
} elseif ($isWirelessRx -and -not $hasKbd) {
$role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "2.4GHz Wireless Rx"; $winMouse = $true
} elseif ($hasKbd) {
$role = "[KEYBOARD]"; $shortTag = "[KBD]"; $activeSvc = "kbdhid"
} elseif ($PhysDevice.Children | Where-Object { $_.Class -eq "HIDClass" -or $_.Service -eq "HidUsb" }) {
$role = "[HID / INPUT]"; $shortTag = "[HID]"; $activeSvc = "HidUsb"
}
if ($winMouse -and $linkSpeed -match '(?i)(480\s*Mbps|High-Speed|SuperSpeed|Gbps)') {
$winMouseHighSpeed = $true
}
return [PSCustomObject]@{
BestName           = $bestName
Role               = $role
ShortTag           = $shortTag
ActiveService      = $activeSvc
IsHub              = $winHub
IsStorage          = $winStorage
IsThrottledStorage = $winThrottledStor
IsVr               = $winVr
IsAudio            = $winAudio
IsCam              = $winCam
IsMouse            = $winMouse
MouseIsHighSpeed   = $winMouseHighSpeed
IsHeavy            = $winHeavy
}
}
$script:UltixCoreMasks   = $null
$script:UltixCpuTopology = $null
function Get-UltixPhysicalCoreMasks {
if ($null -eq $script:UltixCoreMasks) {
$cores = @([WinUltix.CpuTopology]::GetProcessorCores())
if ($cores.Count -gt 0) {
$script:UltixCoreMasks = @($cores | ForEach-Object { [int64]$_.Mask })
} else {
$lpCount = [Environment]::ProcessorCount
$fallback = [System.Collections.Generic.List[int64]]::new()
for ($i = 0; $i -lt $lpCount; $i += 2) {
$m = ([int64]1 -shl $i)
if (($i + 1) -lt $lpCount) { $m = $m -bor ([int64]1 -shl ($i + 1)) }
$fallback.Add($m)
}
$script:UltixCoreMasks = @($fallback)
}
}
return $script:UltixCoreMasks
}
function Get-CPUTopologyProfile {
if ($null -ne $script:UltixCpuTopology) {
return $script:UltixCpuTopology
}
$nativeCores  = @([WinUltix.CpuTopology]::GetProcessorCores())
$nativeCaches = @([WinUltix.CpuTopology]::GetL3Caches())
$logical = [int][Environment]::ProcessorCount
$cores   = if ($nativeCores.Count -gt 0) { $nativeCores.Count } else { [math]::Max(1, [int]($logical / 2)) }
$smt     = ($logical -gt $cores)
$name = (Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\CentralProcessor\0" -Name "ProcessorNameString" -ErrorAction SilentlyContinue).ProcessorNameString
if ([string]::IsNullOrWhiteSpace($name)) { $name = "Unknown CPU" }
$profileResult = $null
if ($nativeCores.Count -ge 6) {
$effClasses = @($nativeCores | Select-Object -ExpandProperty EfficiencyClass -Unique | Sort-Object)
if ($effClasses.Count -gt 1) {
$maxEff = $effClasses[$effClasses.Count - 1]
[int64]$eCoreMask = 0
$eCoreCount = 0
foreach ($c in $nativeCores) {
if ($c.EfficiencyClass -lt $maxEff) {
$eCoreMask = $eCoreMask -bor $c.Mask
$eCoreCount++
}
}
if ($eCoreMask -gt 0) {
$profileResult = [PSCustomObject]@{
IsSupported = $true
Mask        = [System.IntPtr]$eCoreMask
Label       = "Intel Hybrid ($eCoreCount E-Cores)"
CoreDesc    = "E-Core Cluster (Mask: 0x$($eCoreMask.ToString('X')))"
SmtEnabled  = $smt
}
}
}
}
if ($null -eq $profileResult -and $name -match "AMD" -and $cores -eq 8) {
[int64]$c01Mask = if ($nativeCores.Count -ge 2) {
$nativeCores[0].Mask -bor $nativeCores[1].Mask
} elseif ($smt) { 15 } else { 3 }
$desc = if ($smt) { "Cores 0-1 (Threads 0-3)" } else { "Cores 0-1 (No SMT)" }
$profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$c01Mask; Label = "AMD 8C Single-CCD"; CoreDesc = $desc; SmtEnabled = $smt }
}
if ($null -eq $profileResult -and $name -match "AMD" -and $cores -gt 8 -and $logical -ge 12) {
if ($nativeCaches.Count -ge 2) {
$sortedL3 = @($nativeCaches | Sort-Object SizeBytes)
$smallestL3 = $sortedL3[0]
$largestL3  = $sortedL3[$sortedL3.Count - 1]
$isAsymmetricX3D = ($largestL3.SizeBytes -gt $smallestL3.SizeBytes)
$targetDomain = if ($isAsymmetricX3D) { $smallestL3 } else { $nativeCaches[$nativeCaches.Count - 1] }
$tailMask = [WinUltix.CpuTopology]::GetTailThreadsMask($targetDomain.Mask, 4)
if ($tailMask -eq 0) { $tailMask = $targetDomain.Mask }
$l3MB = [math]::Round($targetDomain.SizeBytes / 1MB, 0)
$labelStr = if ($isAsymmetricX3D) { "AMD Dual-CCD X3D" } else { "AMD Dual-CCD" }
$profileResult = [PSCustomObject]@{
IsSupported = $true
Mask        = [System.IntPtr]$tailMask
Label       = $labelStr
CoreDesc    = "Secondary CCD (${l3MB}MB L3 Tail, Mask: 0x$($tailMask.ToString('X')))"
SmtEnabled  = $smt
}
} else {
$shift = [math]::Max(0, ($logical - 4))
$maskVal = [int64]15 -shl $shift
$profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$maskVal; Label = "AMD Dual-CCD"; CoreDesc = "CCD1 Tail (Threads $shift-$($logical - 1))"; SmtEnabled = $smt }
}
}
if ($null -eq $profileResult -and $cores -ge 6 -and $logical -ge 8) {
$shift = [math]::Max(0, ($logical - 4))
$maskVal = [int64]15 -shl $shift
$profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$maskVal; Label = "Multi-Core CPU"; CoreDesc = "Tail Threads ($shift-$($logical - 1))"; SmtEnabled = $smt }
}
if ($null -eq $profileResult) {
$profileResult = [PSCustomObject]@{ IsSupported = $false; Mask = [System.IntPtr]15; Label = "Standard (<6C - Lasso Off)"; CoreDesc = "N/A"; SmtEnabled = $smt }
}
$script:UltixCpuTopology = $profileResult
return $script:UltixCpuTopology
}
function Get-HardwareState_Affinity {
$whitelist = @(
"systemsettings.exe", "shellexperiencehost.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
"applicationframehost.exe", "rundll32.exe", "dllhost.exe", "ngciso.exe", "wmiadap.exe",
"csrss.exe", "lsass.exe", "smss.exe", "services.exe", "svchost.exe", "wininit.exe",
"winlogon.exe", "explorer.exe", "System", "Idle", "Registry", "dwm.exe", "fontdrvhost.exe",
"Taskmgr.exe", "conhost.exe", "sihost.exe", "taskhostw.exe", "RuntimeBroker.exe",
"SearchHost.exe", "StartMenuExperienceHost.exe", "SecurityHealthService.exe",
"SecurityHealthSystray.exe", "MsMpEng.exe", "NisSrv.exe", "LsaIso.exe", "audiodg.exe",
"WmiPrvSE.exe", "TiWorker.exe", "TrustedInstaller.exe", "spoolsv.exe", "WUDFHost.exe",
"System.exe", "Idle.exe", "Registry.exe", "Secure System.exe", "ctfmon.exe",
"MpDefenderCoreService.exe", "NVDisplay.Container.exe", "ShellHost.exe",
"iFiUsbAudioCpl.exe", "Windows11FirewallService.exe", "Windows11FirewallControl.exe",
"AmdPpkgSvc.exe", "nvcontainer.exe", "MoUsoCoreWorker.exe", "SearchIndexer.exe",
"smartscreen.exe", "AppActions.exe", "SDXHelper.exe", "QuickControls.exe",
"armsvc.exe", "BudsManager.exe", "WinUltix.exe"
)
$dictionary = @(
"Discord.exe", "Spotify.exe", "msedgewebview2.exe", "steamwebhelper.exe",
"EpicGamesLauncher.exe", "obs64.exe", "ArmouryCrate.exe", "iCUE.exe",
"Razer Synapse Service.exe", "firefox.exe", "chrome.exe", "msedge.exe",
"brave.exe", "opera.exe", "GalaxyClient.exe", "GOG Galaxy.exe", "EADesktop.exe",
"upc.exe", "Battle.net.exe", "WhatsApp.exe", "Telegram.exe", "Teams.exe",
"slack.exe", "Overwolf.exe", "LGHUB.exe", "LGHUB_Agent.exe", "MSIAfterburner.exe",
"RTSS.exe", "NZXT CAM.exe", "vgc.exe", "vgtray.exe", "OneDrive.exe"
)
$whitelistSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($w in $whitelist) { [void]$whitelistSet.Add($w) }
$topo = Get-CPUTopologyProfile
$targetMask = $topo.Mask
$liveProcsGrouped = @{}
$allProcs = @(Get-Process -ErrorAction SilentlyContinue)
try {
foreach ($p in $allProcs) {
$pName = "$($p.ProcessName).exe"
if (-not $liveProcsGrouped.ContainsKey($pName)) {
$liveProcsGrouped[$pName] = $p
} else {
$p.Dispose()
}
}
$configPath = "HKCU:\Software\WinUltix\AffinityLasso"
$savedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
if (Test-Path -LiteralPath $configPath) {
$regProps = (Get-ItemProperty -LiteralPath $configPath -ErrorAction SilentlyContinue).PSObject.Properties
foreach ($prop in $regProps) {
if ($prop.Name -match '\.exe$') { [void]$savedSet.Add($prop.Name) }
}
}
$combinedMap = [ordered]@{}
foreach ($src in @($dictionary, @($savedSet), @($liveProcsGrouped.Keys))) {
foreach ($exe in $src) {
if ([string]::IsNullOrWhiteSpace($exe) -or $whitelistSet.Contains($exe)) { continue }
$keyLower = $exe.ToLowerInvariant()
if (-not $combinedMap.Contains($keyLower)) {
$combinedMap[$keyLower] = $exe
}
}
}
$listRunning  = [System.Collections.Generic.List[PSCustomObject]]::new()
$listSaved    = [System.Collections.Generic.List[PSCustomObject]]::new()
$listTemplate = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($app in $combinedMap.Values) {
$procName   = $app -replace '\.exe$', ''
$activeProc = $liveProcsGrouped[$app]
$isDetected = $savedSet.Contains($app)
if ($null -ne $activeProc) {
$procPath = [WinUltix.NativeMethods]::GetProcessExecutablePath([int]$activeProc.Id)
if ([string]::IsNullOrWhiteSpace($procPath)) {
if ($isDetected) {
$procPath = "[Protected Process]"
} else {
continue
}
}
$priority = "---"
try { $priority = $activeProc.PriorityClass.ToString() } catch { $priority = "Protected" }
$isLockedNow = $false
try { $isLockedNow = ($activeProc.ProcessorAffinity.ToInt64() -eq $targetMask.ToInt64()) } catch { }
$statusTag = if ($isLockedNow) { "[LOCKED]  " } else { "[RUNNING] " }
$listRunning.Add([PSCustomObject]@{
UIDisplayName = "$statusTag $app"
IsDetected    = $isDetected
Path          = $procPath
Priority      = $priority
ActionData    = @{ ExeName = $app; ProcName = $procName }
})
} elseif ($isDetected) {
$listSaved.Add([PSCustomObject]@{
UIDisplayName = "[SAVED]    $app"
IsDetected    = $true
Path          = "---"
Priority      = "---"
ActionData    = @{ ExeName = $app; ProcName = $procName }
})
} else {
$listTemplate.Add([PSCustomObject]@{
UIDisplayName = "[TEMPLATE] $app"
IsDetected    = $false
Path          = "---"
Priority      = "---"
ActionData    = @{ ExeName = $app; ProcName = $procName }
})
}
}
return @(($listRunning | Sort-Object UIDisplayName) + ($listSaved | Sort-Object UIDisplayName) + ($listTemplate | Sort-Object UIDisplayName))
} finally {
foreach ($p in $liveProcsGrouped.Values) {
if ($null -ne $p) { $p.Dispose() }
}
}
}
function Get-HardwareState_CPPC {
$basePath = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\54533251-82be-4824-96c1-47b60b740d00"
$e  = Get-UltixPowerAcIndex -SettingGuid '36687f9e-e3a5-4dbf-b1dc-15eb381c6863' -IncludeHidden
$d  = Get-UltixPowerAcIndex -SettingGuid '4b92d758-5a24-4851-a470-815d78aee119' -IncludeHidden
$pr = Get-UltixPowerAcIndex -SettingGuid '7b224883-b3cc-4d79-819f-8374152cbe7c' -IncludeHidden
$dispE  = if ($null -ne $e)  { "$e%" }  else { "Unknown" }
$dispD  = if ($null -ne $d)  { "$d%" }  else { "Unknown" }
$dispPr = if ($null -ne $pr) { "$pr%" } else { "Unknown" }
$rules = @(
@{
KeyId         = "EPP"
UIDisplayName = "Unhide: EPP [Current AC: $dispE]"
Path          = "$basePath\36687f9e-e3a5-4dbf-b1dc-15eb381c6863"
Name          = "Attributes"
Expected      = 2
Type          = "Registry"
Note          = "[LIVE / NO REBOOT] Energy Performance Preference (0% = Max Boost, 100% = Power Saving). Unhiding exposes it in Power Options; ENGAGE locks EPP to 0% with a SYSTEM failsafe."
}
@{
KeyId         = "Demote"
UIDisplayName = "Unhide: Idle Demote [Current AC: $dispD]"
Path          = "$basePath\4b92d758-5a24-4851-a470-815d78aee119"
Name          = "Attributes"
Expected      = 2
Type          = "Registry"
Note          = "[LIVE / NO REBOOT] Processor Idle Demote Threshold. Locking to 100% prevents CPU cores from dropping into deep C-States during gaming (eliminates wake-up stutter)."
}
@{
KeyId         = "Promote"
UIDisplayName = "Unhide: Idle Promote [Current AC: $dispPr]"
Path          = "$basePath\7b224883-b3cc-4d79-819f-8374152cbe7c"
Name          = "Attributes"
Expected      = 2
Type          = "Registry"
Note          = "[LIVE / NO REBOOT] Processor Idle Promote Threshold. Locking to 100% keeps active cores out of idle sleep states until you click RELEASE (or reboot)."
}
)
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($rule in $rules) {
$isDetected = $true
$val = (Get-ItemProperty -Path $rule.Path -Name $rule.Name -ErrorAction SilentlyContinue).$($rule.Name)
if ($null -ne $val -and $val -eq $rule.Expected) { $isDetected = $false }
$results.Add([PSCustomObject]@{
UIDisplayName = $rule.UIDisplayName
IsDetected    = $isDetected
Note          = $rule.Note
ActionData    = $rule
})
}
return @($results)
}
function Get-UltixBcdTimerFlags {
$present  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$bcdLines = @(bcdedit.exe /enum "{current}" /v 2>$null)
$enumOk   = ($LASTEXITCODE -eq 0 -and $bcdLines.Count -gt 0)
if (-not $enumOk) {
return [PSCustomObject]@{ EnumOk = $false; Present = $present }
}
$bcdText     = $bcdLines -join "`n"
$bcdElemBase = $null
if ($bcdText -match '(\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\})') {
$candBase = "HKLM:\BCD00000000\Objects\$($matches[1])\Elements"
if (Test-Path -LiteralPath $candBase) {
$bcdElemBase = $candBase
}
}
if ($null -ne $bcdElemBase) {
if (Test-Path -LiteralPath "$bcdElemBase\250000f0") { [void]$present.Add("disabledynamictick") }
if (Test-Path -LiteralPath "$bcdElemBase\250000c2") { [void]$present.Add("useplatformclock") }
} else {
if ($bcdText -match '(?im)^\s*disabledynamictick\s+\S') { [void]$present.Add("disabledynamictick") }
if ($bcdText -match '(?im)^\s*useplatformclock\s+\S')   { [void]$present.Add("useplatformclock") }
}
if ($bcdText -match '(?im)^\s*useplatformtick\s+\S') { [void]$present.Add("useplatformtick") }
return [PSCustomObject]@{ EnumOk = $true; Present = $present }
}
function Get-HardwareState_Timer {
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel"
$val = (Get-ItemProperty -LiteralPath $regPath -Name "GlobalTimerResolutionRequests" -ErrorAction SilentlyContinue).GlobalTimerResolutionRequests
$isGlobalOpt = ($null -ne $val -and $val -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "Global Timer Resolution (Kernel Fix)"
IsOptimized   = $isGlobalOpt
ActionData    = @{ Type = "Reg"; Path = $regPath; Name = "GlobalTimerResolutionRequests"; Value = 1 }
Note          = "[REBOOT REQUIRED] Restores pre-Windows 11 global timer propagation so a 0.5ms request applies system-wide instead of being scoped to one process."
})
$hpetInstance = $null
$hpetRoot = "HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\PNP0103"
if (Test-Path -LiteralPath $hpetRoot) {
$hpetSubs = @(Get-ChildItem -LiteralPath $hpetRoot -ErrorAction SilentlyContinue)
try {
foreach ($sub in $hpetSubs) {
$candId = "ACPI\PNP0103\$($sub.PSChildName)"
if ([WinUltix.PnpTree]::GetDeviceConfigStatus($candId) -ge 0) {
$hpetInstance = $candId
break
}
}
} finally {
foreach ($sub in $hpetSubs) {
if ($null -ne $sub -and $sub -is [System.IDisposable]) { $sub.Dispose() }
}
}
}
if (-not [string]::IsNullOrWhiteSpace($hpetInstance)) {
$isHpetDisabled = [WinUltix.PnpTree]::IsDeviceDisabled($hpetInstance)
$results.Add([PSCustomObject]@{
UIDisplayName = "Disable HPET (Device Manager)"
IsOptimized   = $isHpetDisabled
ActionData    = @{ Type = "PNP"; Instance = $hpetInstance }
Note          = "[REBOOT REQUIRED] Disables the legacy ACPI HPET device node (ACPI\PNP0103) so the kernel relies purely on the much faster invariant CPU TSC."
})
}
$bcdVerbose = (bcdedit.exe /enum "{current}" /v 2>$null) -join " "
$dynTickOpt   = $false
$platClockOpt = $true
if ($bcdVerbose -match '(\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\})') {
$bcdElemBase = "HKLM:\BCD00000000\Objects\$($matches[1])\Elements"
if (Test-Path -LiteralPath $bcdElemBase) {
[byte[]]$dynBytes = (Get-ItemProperty -LiteralPath "$bcdElemBase\250000f0" -Name "Element" -ErrorAction SilentlyContinue).Element
if ($null -ne $dynBytes -and $dynBytes.Length -ge 1) {
$dynTickOpt = ($dynBytes[0] -eq 1)
}
[byte[]]$platBytes = (Get-ItemProperty -LiteralPath "$bcdElemBase\250000c2" -Name "Element" -ErrorAction SilentlyContinue).Element
if ($null -ne $platBytes -and $platBytes.Length -ge 1 -and $platBytes[0] -eq 1) {
$platClockOpt = $false
}
} else {
$dynTickOpt   = ($bcdVerbose -match "(?i)disabledynamictick\s+(Yes|True|1)")
$platClockOpt = (-not ($bcdVerbose -match "(?i)useplatformclock\s+(Yes|True|1)"))
}
} else {
$dynTickOpt   = ($bcdVerbose -match "(?i)disabledynamictick\s+(Yes|True|1)")
$platClockOpt = (-not ($bcdVerbose -match "(?i)useplatformclock\s+(Yes|True|1)"))
}
$results.Add([PSCustomObject]@{
UIDisplayName = "Disable Dynamic Tick (Power Saving)"
IsOptimized   = $dynTickOpt
ActionData    = @{ Type = "BCD"; Cmd = "disabledynamictick yes" }
Note          = "[REBOOT REQUIRED] Sets BCD disabledynamictick=yes. Prevents the OS clock tick from stopping during idle windows, eliminating timer wake-up jitter on desktops."
})
$results.Add([PSCustomObject]@{
UIDisplayName = "Disable Platform Clock (Force TSC)"
IsOptimized   = $platClockOpt
ActionData    = @{ Type = "BCD"; Cmd = "useplatformclock no" }
Note          = "[REBOOT REQUIRED] Deletes BCD useplatformclock=yes so Windows never forces the slow motherboard HPET/PMTimer over the CPU's native TSC."
})
return @($results)
}
function Get-CurrentTimerResolution {
$data = [WinUltix.NtDll]::GetTimerData()
return [PSCustomObject]@{
DefaultMs = [math]::Round($data[0] / 10000.0, 4)
LimitMs   = [math]::Round($data[1] / 10000.0, 4)
CurrentMs = [math]::Round($data[2] / 10000.0, 4)
}
}
function Get-HardwareState_NVMe {
$results = [System.Collections.Generic.List[PSCustomObject]]::new()
$pciPath = "HKLM:\SYSTEM\CurrentControlSet\Services\PCI\Parameters"
$aspm = (Get-ItemProperty -LiteralPath $pciPath -Name "DisableASPM" -ErrorAction SilentlyContinue).DisableASPM
$isAspmOpt = ($null -ne $aspm -and $aspm -eq 1)
$results.Add([PSCustomObject]@{
UIDisplayName = "PCIe ASPM Global Bus Lock (DisableASPM)"
IsOptimized   = $isAspmOpt
Note          = "[REBOOT REQUIRED] Disables PCIe Active State Power Management (L0s/L1/L1.2) globally. Eliminates GPU & NVMe link wake-up micro-stutters on desktop PCs."
ActionData    = @{ Type="Reg"; Path=$pciPath; Name="DisableASPM"; Val=1 }
})
$nvmePath = "HKLM:\SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device"
$nvmeIdle = (Get-ItemProperty -LiteralPath $nvmePath -Name "IdlePowerMode" -ErrorAction SilentlyContinue).IdlePowerMode
$isNvmeIdleOpt = ($null -ne $nvmeIdle -and $nvmeIdle -eq 0)
$results.Add([PSCustomObject]@{
UIDisplayName = "StorNVMe APST Driver Lock (IdlePowerMode)"
IsOptimized   = $isNvmeIdleOpt
Note          = "[REBOOT REQUIRED] Sets StorNVMe IdlePowerMode=0 to block NVMe APST sleep transitions (D3hot), preventing asset-streaming hitches when drives wake up."
ActionData    = @{ Type="Reg"; Path=$nvmePath; Name="IdlePowerMode"; Val=0 }
})
$sysMainStart = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\SysMain" -Name "Start" -ErrorAction SilentlyContinue).Start
$mmAgent = Get-MMAgent -ErrorAction SilentlyContinue
$isMemOpt = if ($null -ne $mmAgent) { ($mmAgent.MemoryCompression -eq $false) } else { ($sysMainStart -eq 4) }
$results.Add([PSCustomObject]@{
UIDisplayName = "System Memory Compression (MMAgent)"
IsOptimized   = $isMemOpt
Note          = "[LIVE / NO REBOOT] Disables Windows Memory Compression (MMAgent). Eliminates background compression CPU overhead & DPC spikes on 32GB+ RAM systems."
ActionData    = @{ Type="MMAgent" }
})
return @($results)
}
function Set-AppAffinity {
param([array]$SelectedItems, [bool]$Execute = $true)
if ($SelectedItems.Count -eq 0) { return }
$topo = Get-CPUTopologyProfile
$targetMask = $topo.Mask
$maskHex = "0x$($targetMask.ToInt64().ToString('X'))"
$configPath = "HKCU:\Software\WinUltix\AffinityLasso"
foreach ($item in $SelectedItems) {
$exeName  = $item.ActionData.ExeName
$procName = $item.ActionData.ProcName
try {
Set-UltixRegValue -Path $configPath -Name $exeName -Value 1 -Type DWord -Module "Z7_Hardware"
} catch {
Write-GUI "    [!] Failed to save Affinity roster entry for ${exeName}: $($_.Exception.Message)"
}
if ($Execute) {
$procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
if ($procs.Count -gt 0) {
try {
Write-GUI " -> Live Locking ($($topo.CoreDesc)): $exeName ($($procs.Count) instances)"
try {
[void](Invoke-UltixStep -Command "Set-ProcessAffinity '$exeName' -Mask $maskHex -Priority BelowNormal" -Action {
$locked  = 0
$denied  = 0
$exited  = 0
$lastErr = ""
foreach ($p in $procs) {
try {
if ($p.HasExited) { $exited++; continue }
$p.ProcessorAffinity = $targetMask
$p.PriorityClass     = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
$locked++
} catch {
$isGone = $false
try { $isGone = $p.HasExited } catch { }
if ($isGone) {
$exited++
} else {
$denied++
$lastErr = $_.Exception.Message
Write-GUI "    [!] Access denied: PID $($p.Id) ($exeName) - $lastErr"
}
}
}
if ($locked -eq 0 -and $denied -gt 0) {
throw "Access denied for all $denied/$($procs.Count) instance(s) of $exeName ($lastErr)"
}
if ($denied -gt 0) {
Write-GUI "    [!] Partial lock for ${exeName}: $locked locked, $denied access denied."
return "Locked $locked/$($procs.Count) instance(s) of $exeName to $maskHex ($denied denied)"
}
if ($locked -eq 0 -and $exited -gt 0) {
return "All $exited instance(s) of $exeName exited before lock"
}
return "Locked $locked instance(s) of $exeName to $maskHex"
} -SuccessOutput "Locked $($procs.Count) instance(s) of $exeName to $maskHex" -Module "Z7_Hardware")
} catch {
Write-GUI "    [!] Failed to lock ${exeName}: $($_.Exception.Message)"
}
} finally {
foreach ($p in $procs) { if ($null -ne $p) { $p.Dispose() } }
}
} else {
Write-GUI " -> Saved to config (Currently not running): $exeName"
}
} else {
Write-GUI " -> Saved to Target Roster: $exeName"
}
}
}
function Remove-AppAffinity {
param([array]$SelectedItems, [bool]$Execute = $true, [bool]$KeepConfig = $false)
if ($SelectedItems.Count -eq 0) { return }
$configPath     = "HKCU:\Software\WinUltix\AffinityLasso"
$lpCount        = [Environment]::ProcessorCount
$fullMaskVal    = if ($lpCount -ge 64) { -1 } else { ([int64]1 -shl $lpCount) - 1 }
$systemAffinity = [System.IntPtr]$fullMaskVal
$sysMaskHex     = "0x$($systemAffinity.ToInt64().ToString('X'))"
foreach ($item in $SelectedItems) {
$exeName  = $item.ActionData.ExeName
$procName = $item.ActionData.ProcName
if (-not $KeepConfig -and (Test-Path -LiteralPath $configPath)) {
try {
Remove-UltixRegItem -Path $configPath -Name $exeName -IgnoreMissing -Module "Z7_Hardware"
} catch {
Write-GUI "    [!] Failed to remove Affinity roster entry for ${exeName}: $($_.Exception.Message)"
}
}
if ($Execute) {
$procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
if ($procs.Count -gt 0) {
try {
$needsUnlock = $false
$probeDenied = 0
foreach ($p in $procs) {
try {
if ($p.HasExited) { continue }
if ($p.ProcessorAffinity.ToInt64() -ne $systemAffinity.ToInt64() -or $p.PriorityClass -ne [System.Diagnostics.ProcessPriorityClass]::Normal) {
$needsUnlock = $true
break
}
} catch {
$isGone = $false
try { $isGone = $p.HasExited } catch { }
if (-not $isGone) { $probeDenied++ }
}
}
$wasTargeted = ($item.PSObject.Properties.Match("IsDetected").Count -gt 0 -and [bool]$item.IsDetected)
if ($needsUnlock -or ($wasTargeted -and $probeDenied -gt 0)) {
Write-GUI " -> Releasing CPU Restraints: $exeName"
try {
[void](Invoke-UltixStep -Command "Reset-ProcessAffinity '$exeName' -Mask $sysMaskHex -Priority Normal" -Action {
$restored = 0
$denied   = 0
$exited   = 0
$lastErr  = ""
foreach ($p in $procs) {
try {
if ($p.HasExited) { $exited++; continue }
$p.ProcessorAffinity = $systemAffinity
$p.PriorityClass     = [System.Diagnostics.ProcessPriorityClass]::Normal
$restored++
} catch {
$isGone = $false
try { $isGone = $p.HasExited } catch { }
if ($isGone) {
$exited++
} else {
$denied++
$lastErr = $_.Exception.Message
Write-GUI "    [!] Access denied restoring PID $($p.Id) ($exeName) - $lastErr"
}
}
}
if ($restored -eq 0 -and $denied -gt 0) {
throw "Access denied for all $denied/$($procs.Count) instance(s) of $exeName ($lastErr)"
}
if ($denied -gt 0) {
Write-GUI "    [!] Partial restore for ${exeName}: $restored restored, $denied access denied."
return "Restored $restored/$($procs.Count) instance(s) of $exeName ($denied denied)"
}
if ($restored -eq 0 -and $exited -gt 0) {
return "All $exited instance(s) of $exeName exited before restore"
}
return "Restored full CPU affinity ($sysMaskHex) for $restored instance(s) of $exeName"
} -SuccessOutput "Restored full CPU affinity ($sysMaskHex) for $exeName" -Module "Z7_Hardware")
} catch {
Write-GUI "    [!] Failed to release CPU affinity for ${exeName}: $($_.Exception.Message)"
}
}
} finally {
foreach ($p in $procs) { if ($null -ne $p) { $p.Dispose() } }
}
}
} else {
if (-not $KeepConfig) { Write-GUI " -> Removed from Target Roster: $exeName" }
}
}
}
function Invoke-ApplyCPPC {
param([array]$SelectedItems)
if ($SelectedItems.Count -eq 0) { Write-GUI " -> CPPC settings are already fully unhidden."; return }
foreach ($item in $SelectedItems) {
$rule = $item.ActionData
Write-GUI " -> Unlocking Visibility: $($rule.UIDisplayName)"
try {
Set-UltixRegValue -Path $rule.Path -Name $rule.Name -Value $rule.Expected -Type DWord -Module "Z7_Hardware"
} catch { Write-GUI "    [!] Failed to unhide: $($rule.UIDisplayName) ($($_.Exception.Message))" }
}
}
function Set-UltixCPPCState {
param([Parameter(Mandatory=$true)][ValidateSet('Engage', 'Release')][string]$Mode)
$p = 'HKLM:\SOFTWARE\WinUltix\CPPC'
if ($Mode -eq 'Engage') {
$e  = Get-UltixPowerAcIndex -SettingGuid '36687f9e-e3a5-4dbf-b1dc-15eb381c6863' -IncludeHidden
$d  = Get-UltixPowerAcIndex -SettingGuid '4b92d758-5a24-4851-a470-815d78aee119' -IncludeHidden
$pr = Get-UltixPowerAcIndex -SettingGuid '7b224883-b3cc-4d79-819f-8374152cbe7c' -IncludeHidden
if ($null -ne $e -and $null -ne $d -and $null -ne $pr -and
-not ($e -eq 0 -and $d -eq 100 -and $pr -eq 100) -and
-not ($e -eq 0 -and $d -eq 0 -and $pr -eq 0)) {
try {
Set-UltixRegValue -Path $p -Name 'EPP' -Value $e -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $p -Name 'Demote' -Value $d -Type DWord -Module "Z7_Hardware"
Set-UltixRegValue -Path $p -Name 'Promote' -Value $pr -Type DWord -Module "Z7_Hardware"
} catch {
Write-GUI "    [!] Failed to archive baseline CPPC values: $($_.Exception.Message)"
return
}
}
$tsCmd = "`$p='HKLM:\SOFTWARE\WinUltix\CPPC'; if(Test-Path `$p){ `$r=Get-ItemProperty `$p; if(`$null -ne `$r.EPP){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP}; if(`$null -ne `$r.Demote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote}; if(`$null -ne `$r.Promote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote}; powercfg.exe /setactive SCHEME_CURRENT }; Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Confirm:`$false -ErrorAction SilentlyContinue"
try {
[void](Invoke-UltixStep -Command "Register-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Trigger AtStartup,AtLogon -User 'NT AUTHORITY\SYSTEM'" -Action {
$tsAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command `"$tsCmd`""
$tsTriggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogon))
$tsPrincipal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Action $tsAction -Trigger $tsTriggers -Principal $tsPrincipal -Force -ErrorAction Stop | Out-Null
} -SuccessOutput "Armed WinUltix_CPPC_Failsafe Dead Man's Switch" -Module "Z7_Hardware")
} catch {
Write-GUI "    [!] Failed to arm WinUltix_CPPC_Failsafe: $($_.Exception.Message). Aborting CPPC Engage for safety."
return
}
$engageCmds = @(
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "0"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "0"),
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "100"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "100"),
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "100"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "100"),
@("/setactive", "SCHEME_CURRENT")
)
$failedCmds = 0
foreach ($cmdArgs in $engageCmds) {
try {
$ec = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments $cmdArgs -Module "Z7_Hardware"
if ($ec -ne 0) {
$failedCmds++
Write-GUI "    [!] powercfg.exe failed (Exit: $ec): $($cmdArgs -join ' ')"
}
} catch {
$failedCmds++
Write-GUI "    [!] powercfg.exe launch failed: $($_.Exception.Message)"
}
}
if ($failedCmds -eq 0) {
Write-GUI " -> Engaged Max CPPC (EPP 0%, Demote/Promote 100%). Dead Man's Switch armed."
} else {
Write-GUI " -> [!] Partial CPPC Engage: $failedCmds/$($engageCmds.Count) powercfg command(s) failed. Dead Man's Switch remains armed."
}
} else {
$e = 50; $d = 40; $pr = 60
if (Test-Path -LiteralPath $p) {
$reg = Get-ItemProperty -LiteralPath $p -ErrorAction SilentlyContinue
if ($null -ne $reg.EPP -and $null -ne $reg.Demote -and $null -ne $reg.Promote) {
if ($reg.EPP -eq 0 -and $reg.Demote -eq 0 -and $reg.Promote -eq 0) {
try {
Remove-UltixRegItem -Path $p -Name 'EPP' -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $p -Name 'Demote' -IgnoreMissing -Module "Z7_Hardware"
Remove-UltixRegItem -Path $p -Name 'Promote' -IgnoreMissing -Module "Z7_Hardware"
} catch {
Write-GUI "    [!] Failed to clear corrupted 0/0/0 CPPC backup: $($_.Exception.Message)"
}
} else {
$e  = $reg.EPP
$d  = $reg.Demote
$pr = $reg.Promote
}
}
}
$releaseCmds = @(
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "$e"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "$e"),
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "$d"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "$d"),
@("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "$pr"),
@("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "$pr"),
@("/setactive", "SCHEME_CURRENT")
)
$failedCmds = 0
foreach ($cmdArgs in $releaseCmds) {
try {
$ec = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments $cmdArgs -Module "Z7_Hardware"
if ($ec -ne 0) {
$failedCmds++
Write-GUI "    [!] powercfg.exe failed (Exit: $ec): $($cmdArgs -join ' ')"
}
} catch {
$failedCmds++
Write-GUI "    [!] powercfg.exe launch failed: $($_.Exception.Message)"
}
}
if ($failedCmds -gt 0) {
Write-GUI " -> [!] Failed to fully release CPPC ($failedCmds/$($releaseCmds.Count) powercfg command(s) failed). WinUltix_CPPC_Failsafe left ARMED for safety."
return
}
$existingTask = Get-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -ErrorAction SilentlyContinue
if ($null -ne $existingTask) {
try {
[void](Invoke-UltixStep -Command "Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe'" -Action {
Unregister-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Confirm:$false -ErrorAction Stop | Out-Null
} -SuccessOutput "Disarmed WinUltix_CPPC_Failsafe Scheduled Task" -Module "Z7_Hardware")
Write-GUI " -> Released CPPC lock (Restored EPP: $e%, Demote: $d%, Promote: $pr%). Failsafe disarmed."
} catch {
Write-GUI " -> [!] Restored CPPC values (EPP: $e%, Demote: $d%, Promote: $pr%), but failed to disarm WinUltix_CPPC_Failsafe: $($_.Exception.Message)"
}
} else {
Write-GUI " -> Released CPPC lock (Restored EPP: $e%, Demote: $d%, Promote: $pr%). Failsafe already inactive."
}
}
}
function Invoke-ApplyTimerTweaks {
param(
[array]$SelectedItems,
[switch]$PassThru
)
if ($SelectedItems.Count -eq 0) {
Write-GUI " -> No Timer modifications selected."
if ($PassThru.IsPresent) { return [PSCustomObject]@{ Applied = 0; Failed = 0 } }
return
}
$appliedCount = 0
$failedCount  = 0
$bcdState     = $null
foreach ($item in $SelectedItems) {
$data = $item.ActionData
Write-GUI " -> Configuring Timer Subsystem: $($item.UIDisplayName)"
try {
if ($data.Type -eq "Reg") {
Set-UltixRegValue -Path $data.Path -Name $data.Name -Value $data.Value -Type DWord -Module "Z7_Hardware"
$appliedCount++
} elseif ($data.Type -eq "BCD") {
$cmdArgs = $data.Cmd.Split(' ')
if ($cmdArgs[0] -eq "useplatformclock" -and $cmdArgs[1] -eq "no") {
if ($null -eq $bcdState) { $bcdState = Get-UltixBcdTimerFlags }
if ($bcdState.EnumOk -and -not $bcdState.Present.Contains("useplatformclock")) {
Write-GUI "    [OK] BCD value 'useplatformclock' is already absent (TSC active)."
} else {
$ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/deletevalue", "{current}", "useplatformclock") -Module "Z7_Hardware"
if ($ec -ne 0) {
throw "bcdedit /deletevalue useplatformclock failed (Exit: $ec)"
}
$appliedCount++
}
} else {
$ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/set", "{current}", $cmdArgs[0], $cmdArgs[1]) -Module "Z7_Hardware"
if ($ec -ne 0) {
throw "bcdedit /set $($cmdArgs[0]) $($cmdArgs[1]) failed (Exit: $ec)"
}
$appliedCount++
}
} elseif ($data.Type -eq "PNP") {
$ec = Invoke-UltixExe -FilePath "pnputil.exe" -Arguments @("/disable-device", "$($data.Instance)") -Module "Z7_Hardware"
if ($ec -ne 0 -and $ec -ne 3010) {
throw "pnputil /disable-device failed (Exit: $ec)"
}
if ($ec -eq 0 -and -not [WinUltix.PnpTree]::IsDeviceDisabled($data.Instance)) {
throw "pnputil exited 0, but device $($data.Instance) did not report disabled state"
}
$appliedCount++
}
} catch {
$failedCount++
Write-GUI "    [!] Failed to apply: $($item.UIDisplayName) ($($_.Exception.Message))"
}
}
if ($appliedCount -gt 0) {
Set-UltixRebootRequired -Reason "BCD/Timer"
}
if ($PassThru.IsPresent) {
return [PSCustomObject]@{ Applied = $appliedCount; Failed = $failedCount }
}
}
function Invoke-ApplyNVMeTweaks {
param(
[array]$SelectedItems,
[switch]$PassThru
)
if ($SelectedItems.Count -eq 0) {
Write-GUI " -> No I/O or Memory modifications selected."
if ($PassThru.IsPresent) { return [PSCustomObject]@{ Applied = 0; Failed = 0 } }
return
}
$appliedCount = 0
$failedCount  = 0
foreach ($item in $SelectedItems) {
$data = $item.ActionData
Write-GUI " -> Configuring Subsystem: $($item.UIDisplayName)"
try {
if ($data.Type -eq "Reg") {
Set-UltixRegValue -Path $data.Path -Name $data.Name -Value $data.Val -Type DWord -Module "Z7_Hardware"
Set-UltixRebootRequired -Reason "PCIe/NVMe"
$appliedCount++
} elseif ($data.Type -eq "MMAgent") {
$smReg   = "HKLM:\SYSTEM\CurrentControlSet\Services\SysMain"
$smStart = (Get-ItemProperty -LiteralPath $smReg -Name "Start" -ErrorAction SilentlyContinue).Start
$smTemporarilyUnlocked = $false
try {
if ($smStart -eq 4) {
Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 3 -Module "Z7_Hardware"
$smTemporarilyUnlocked = $true
}
[void](Invoke-UltixStep -Command "Disable-MMAgent -MemoryCompression" -Action {
Disable-MMAgent -MemoryCompression -ErrorAction Stop
} -SuccessOutput "Disabled System Memory Compression" -Module "Z7_Hardware")
$appliedCount++
} finally {
if ($smTemporarilyUnlocked) {
try {
Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 4 -Module "Z7_Hardware"
[void](Stop-UltixService -ServiceName "SysMain" -Module "Z7_Hardware")
} catch {
Write-GUI "    [!] Failed to re-lock SysMain after MMAgent update: $($_.Exception.Message)"
}
}
}
}
} catch {
$failedCount++
Write-GUI "    [!] Failed to apply: $($item.UIDisplayName)"
Write-GUI "    [DEBUG] $($_.Exception.Message)"
}
}
if ($PassThru.IsPresent) {
return [PSCustomObject]@{ Applied = $appliedCount; Failed = $failedCount }
}
}
function Export-UltixHardwareSnapshot {
$affRoster = [System.Collections.Generic.List[string]]::new()
$affPath   = "HKCU:\Software\WinUltix\AffinityLasso"
if (Test-Path -LiteralPath $affPath) {
$regObj = Get-Item -LiteralPath $affPath -ErrorAction SilentlyContinue
if ($null -ne $regObj) {
try {
foreach ($p in $regObj.Property) {
if ($p -match '\.exe$') { $affRoster.Add($p) }
}
} finally {
$regObj.Dispose()
}
}
}
$cppcUnhidden = @(Get-HardwareState_CPPC | Where-Object { -not $_.IsDetected } | ForEach-Object { [string]$_.ActionData.KeyId })
$timerOpt     = @(Get-HardwareState_Timer | Where-Object { $_.IsOptimized } | Select-Object -ExpandProperty UIDisplayName)
$nvmeOpt      = @(Get-HardwareState_NVMe  | Where-Object { $_.IsOptimized } | Select-Object -ExpandProperty UIDisplayName)
$globalNet = [System.Collections.Generic.List[string]]::new()
$offload   = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
if ($null -ne $offload) {
if ($offload.ReceiveSideScaling -eq 'Enabled')          { $globalNet.Add("[Global] TCP Receive-Side Scaling (RSS)") }
if ($offload.ReceiveSegmentCoalescing -eq 'Disabled')   { $globalNet.Add("[Global] TCP Recv Segment Coalescing (RSC)") }
}
return [ordered]@{
AffinityLasso = @($affRoster)
CPPCUnhidden  = @($cppcUnhidden)
TimerTweaks   = @($timerOpt)
NVMeTweaks    = @($nvmeOpt)
GlobalNetwork = @($globalNet)
}
}
function Import-UltixHardwareSnapshot {
param([Parameter(Mandatory=$true)]$ProfileData)
$affList = @($ProfileData.AffinityLasso)
if ($affList.Count -gt 0) {
$affItems = [System.Collections.Generic.List[PSCustomObject]]::new()
foreach ($exe in $affList) {
if ([string]::IsNullOrWhiteSpace($exe)) { continue }
$affItems.Add([PSCustomObject]@{
ActionData = @{
ExeName  = [string]$exe
ProcName = ([string]$exe -replace '\.exe$', '')
}
})
}
if ($affItems.Count -gt 0) {
$topo = Get-CPUTopologyProfile
if ($topo.IsSupported) {
Set-AppAffinity -SelectedItems @($affItems) -Execute $true
} else {
Set-AppAffinity -SelectedItems @($affItems) -Execute $false
Write-GUI " -> Restored $($affItems.Count) process(es) to Affinity Lasso roster (CPU <6C: live locking skipped)."
}
}
}
$hwLocks = $ProfileData.HardwareLocks
if ($null -eq $hwLocks) { return }
if (@($hwLocks.CPPCUnhidden).Count -gt 0) {
$cppcSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($k in $hwLocks.CPPCUnhidden) { [void]$cppcSet.Add([string]$k) }
$toUnhide = @(Get-HardwareState_CPPC | Where-Object { $cppcSet.Contains($_.ActionData.KeyId) -and $_.IsDetected })
if ($toUnhide.Count -gt 0) { Invoke-ApplyCPPC -SelectedItems $toUnhide }
}
if (@($hwLocks.TimerTweaks).Count -gt 0) {
$timerSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($t in $hwLocks.TimerTweaks) { [void]$timerSet.Add([string]$t) }
$toApplyTimer = @(Get-HardwareState_Timer | Where-Object { $timerSet.Contains($_.UIDisplayName) -and -not $_.IsOptimized })
if ($toApplyTimer.Count -gt 0) { Invoke-ApplyTimerTweaks -SelectedItems $toApplyTimer }
}
if (@($hwLocks.NVMeTweaks).Count -gt 0) {
$nvmeSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($n in $hwLocks.NVMeTweaks) { [void]$nvmeSet.Add([string]$n) }
$toApplyNvme = @(Get-HardwareState_NVMe | Where-Object { $nvmeSet.Contains($_.UIDisplayName) -and -not $_.IsOptimized })
if ($toApplyNvme.Count -gt 0) { Invoke-ApplyNVMeTweaks -SelectedItems $toApplyNvme }
}
if (@($hwLocks.GlobalNetwork).Count -gt 0) {
$netApplied = 0
$netFailed  = 0
foreach ($gNet in $hwLocks.GlobalNetwork) {
if ($gNet -match "RSS") {
try {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
} -SuccessOutput "Enabled Global TCP RSS" -Module "Z7_Hardware")
$netApplied++
} catch {
$netFailed++
Write-GUI "    [!] Failed to enforce Global TCP RSS: $($_.Exception.Message)"
}
}
if ($gNet -match "RSC") {
try {
[void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled" -Action {
Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled -ErrorAction Stop
} -SuccessOutput "Disabled Global TCP RSC" -Module "Z7_Hardware")
$netApplied++
} catch {
$netFailed++
Write-GUI "    [!] Failed to enforce Global TCP RSC: $($_.Exception.Message)"
}
}
}
if ($netFailed -gt 0) {
Write-GUI " -> [!] Global TCP RSS/RSC offload profile completed with $netFailed error(s) ($netApplied applied)."
} elseif ($netApplied -gt 0) {
Write-GUI " -> Enforced Global TCP RSS/RSC offload profile."
}
}
}
function Show-AffinityModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(850, 720); $modal.MinimumSize = New-Object System.Drawing.Size(850, 720); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 10); [void]$localFonts.Add($fDesc)
$fList      = New-Object System.Drawing.Font("Consolas", 10.5); [void]$localFonts.Add($fList)
$fTip       = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Italic); [void]$localFonts.Add($fTip)
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(650, 40); $lblDesc.Font = $fDesc; $lblDesc.Anchor = 'Top, Left, Right'
$btnRefresh = New-UltixButton -Parent $modal -Text "Refresh List" -X 700 -Y 15 -Width 115 -Height 35 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Top, Right'
$listView = New-Object System.Windows.Forms.ListView
$listView.Location = New-Object System.Drawing.Point(15, 60)
$listView.Size = New-Object System.Drawing.Size(800, 480)
$listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listView.BorderStyle = "FixedSingle"
$listView.Font = $fList
$listView.Anchor = 'Top, Bottom, Left, Right'
$listView.View = [System.Windows.Forms.View]::Details
$listView.CheckBoxes = $true
$listView.FullRowSelect = $true
$listView.GridLines = $false
Enable-UltixDoubleBuffer -Control $listView
$listView.Columns.Add("Status & App Name", 250) | Out-Null
$listView.Columns.Add("Priority", 110) | Out-Null
$listView.Columns.Add("Executable Path", 415) | Out-Null
$bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
$bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
$localData = New-Object System.Collections.ArrayList
$refreshData = ({
$listView.BeginUpdate()
$listView.Items.Clear(); $localData.Clear()
$auditData = Get-HardwareState_Affinity
$rIdx = 0
foreach ($item in $auditData) {
[void]$localData.Add($item)
$lvItem = New-Object System.Windows.Forms.ListViewItem($item.UIDisplayName)
$lvItem.SubItems.Add($item.Priority)
$lvItem.SubItems.Add($item.Path)
$lvItem.Checked = $item.IsDetected
$lvItem.BackColor = if (($rIdx % 2) -eq 0) { $bgEven } else { $bgOdd }
if ($item.UIDisplayName -match '^\[LOCKED\]') {
$lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 145, 230, 165)
} elseif ($item.UIDisplayName -match '^\[RUNNING\]') {
$lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 175, 215, 250)
} elseif ($item.UIDisplayName -match '^\[SAVED\]') {
$lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
} else {
$lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 140, 148, 158)
}
[void]$listView.Items.Add($lvItem)
$rIdx++
}
$listView.EndUpdate()
}.GetNewClosure())
&$refreshData
$btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())
$txtCustom = New-Object System.Windows.Forms.TextBox; $txtCustom.Location = New-Object System.Drawing.Point(15, 555); $txtCustom.Size = New-Object System.Drawing.Size(250, 25); $txtCustom.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45); $txtCustom.ForeColor = [System.Drawing.Color]::White; $txtCustom.BorderStyle = "FixedSingle"; $txtCustom.Font = $fDesc; $txtCustom.Anchor = 'Bottom, Left'
$btnAddExe = New-UltixButton -Parent $modal -Text "+ Add Custom .exe" -X 275 -Y 553 -Width 155 -Height 30 -RGB @(60, 60, 60)
$btnAddExe.Anchor = 'Bottom, Left'
$btnAddExe.Add_Click({
$exe = $txtCustom.Text.Trim()
if ($exe -ne "" -and $exe -match "\.exe$") {
$configPath = "HKCU:\Software\WinUltix\AffinityLasso"
try {
Set-UltixRegValue -Path $configPath -Name $exe -Value 1 -Type DWord -Module "Z7_Hardware"
$txtCustom.Text = ""
&$refreshData
} catch {
Write-GUI "    [!] Failed to add custom Affinity target '${exe}': $($_.Exception.Message)"
[System.Windows.Forms.MessageBox]::Show("Failed to save custom executable:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error")
}
} else { [System.Windows.Forms.MessageBox]::Show("Process must end with .exe", "Invalid Input") }
}.GetNewClosure())
$btnDelExe = New-UltixButton -Parent $modal -Text "- Remove Selected" -X 438 -Y 553 -Width 165 -Height 30 -RGB @(100, 60, 60)
$btnDelExe.Anchor = 'Bottom, Left'
$btnDelExe.Add_Click({
$toRemove = @()
foreach ($item in $listView.SelectedItems) {
if ($item.Index -ge 0 -and $item.Index -lt $localData.Count) {
$toRemove += $localData[$item.Index]
}
}
if ($toRemove.Count -gt 0) {
Remove-AppAffinity -SelectedItems $toRemove -Execute $true -KeepConfig $false
&$refreshData
}
}.GetNewClosure())
$getDelta = ({
$apply = @(); $remove = @()
for ($i = 0; $i -lt $listView.Items.Count; $i++) {
$item = $localData[$i]
$wasChecked = $item.IsDetected
$isChecked = $listView.Items[$i].Checked
if ($isChecked -and -not $wasChecked) { $apply += $item } elseif (-not $isChecked -and $wasChecked) { $remove += $item }
}
return @{ Apply = $apply; Remove = $remove }
}.GetNewClosure())
$btnSave = New-UltixButton -Parent $modal -Text "Save Roster" -X 15 -Y 594 -Width 150 -Height 38 -RGB @(60, 100, 150)
$btnSave.Anchor = 'Bottom, Left'
$btnSave.Add_Click({
$delta = &$getDelta
if ($delta.Apply.Count -gt 0) { Set-AppAffinity -SelectedItems $delta.Apply -Execute $false }
if ($delta.Remove.Count -gt 0) { Remove-AppAffinity -SelectedItems $delta.Remove -Execute $false -KeepConfig $false }
&$refreshData
}.GetNewClosure())
$btnEngage = New-UltixButton -Parent $modal -Text "ENGAGE (Lock)" -X 173 -Y 594 -Width 165 -Height 38 -RGB @(150, 60, 60)
$btnEngage.Anchor = 'Bottom, Left'
$btnEngage.Add_Click({
$delta = &$getDelta
if ($delta.Remove.Count -gt 0) { Remove-AppAffinity -SelectedItems $delta.Remove -Execute $true -KeepConfig $false }
$allItems = @()
for ($i = 0; $i -lt $listView.Items.Count; $i++) { if ($listView.Items[$i].Checked) { $allItems += $localData[$i] } }
if ($allItems.Count -gt 0) { Set-AppAffinity -SelectedItems $allItems -Execute $true }
&$refreshData
}.GetNewClosure())
$btnRelease = New-UltixButton -Parent $modal -Text "RELEASE (Unlock)" -X 346 -Y 594 -Width 170 -Height 38 -RGB @(150, 100, 60)
$btnRelease.Anchor = 'Bottom, Left'
$btnRelease.Add_Click({
Remove-AppAffinity -SelectedItems $localData -Execute $true -KeepConfig $true
&$refreshData
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 524 -Y 594 -Width 120 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$lblTip = New-Object System.Windows.Forms.Label
$lblTip.Text = "INFO: 'Save Roster' stores your preset in the registry. You can instantly apply it later before gaming using the 'Pre-Flight' desktop shortcut."
$lblTip.Location = New-Object System.Drawing.Point(15, 640)
$lblTip.Size = New-Object System.Drawing.Size(800, 25)
$lblTip.Font = $fTip
$lblTip.ForeColor = [System.Drawing.Color]::DarkGray
$lblTip.Anchor = 'Bottom, Left'
$modal.Controls.AddRange(@($lblDesc, $listView, $txtCustom, $lblTip))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Show-CPPCModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(680, 495); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(680, 495)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 10); [void]$localFonts.Add($fDesc)
$fList      = New-Object System.Drawing.Font("Consolas", 10.5); [void]$localFonts.Add($fList)
$fNote      = New-Object System.Drawing.Font("Segoe UI", 9.0); [void]$localFonts.Add($fNote)
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(630, 40); $lblDesc.Font = $fDesc; $lblDesc.Anchor = 'Top, Left, Right'
$chkList = New-Object System.Windows.Forms.CheckedListBox; $chkList.Location = New-Object System.Drawing.Point(15, 60); $chkList.Size = New-Object System.Drawing.Size(630, 258); $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38); $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245); $chkList.BorderStyle = "FixedSingle"; $chkList.Font = $fList; $chkList.CheckOnClick = $false; $chkList.HorizontalScrollbar = $true; $chkList.Anchor = 'Top, Bottom, Left, Right'
$lblItemNote = New-Object System.Windows.Forms.Label
$lblItemNote.Location = New-Object System.Drawing.Point(15, 326)
$lblItemNote.Size = New-Object System.Drawing.Size(630, 66)
$lblItemNote.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$lblItemNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 215, 235)
$lblItemNote.Font = $fNote
$lblItemNote.BorderStyle = "FixedSingle"
$lblItemNote.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 4)
$lblItemNote.Text = "Click any CPPC setting above to inspect its hardware effect."
$lblItemNote.Anchor = 'Bottom, Left, Right'
$localData = New-Object System.Collections.ArrayList
$chkList.Add_SelectedIndexChanged({
if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
$lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
}
}.GetNewClosure())
$refreshData = ({
$prevIdx = $chkList.SelectedIndex
$chkList.Items.Clear(); $localData.Clear()
$auditData = Get-HardwareState_CPPC
foreach ($item in $auditData) {
[void]$localData.Add($item)
if (-not $item.IsDetected) {
[void]$chkList.Items.Add("[ UNHIDDEN ] " + $item.UIDisplayName, $false)
} else {
[void]$chkList.Items.Add("[ HIDDEN ]   " + $item.UIDisplayName, $true)
}
}
if ($localData.Count -gt 0) {
$targetIdx = if ($prevIdx -ge 0 -and $prevIdx -lt $localData.Count) { $prevIdx } else { 0 }
$chkList.SelectedIndex = $targetIdx
$lblItemNote.Text = [string]$localData[$targetIdx].Note
}
}.GetNewClosure())
&$refreshData
$btnUnhide = New-UltixButton -Parent $modal -Text "Unhide Checked" -X 15 -Y 400 -Width 150 -Height 38 -RGB @(60, 100, 150)
$btnUnhide.Anchor = 'Bottom, Left'
$btnUnhide.Add_Click({
$toUnhide = @()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
if ($chkList.GetItemChecked($i)) { $toUnhide += $localData[$i] }
}
if ($toUnhide.Count -gt 0) { Invoke-ApplyCPPC -SelectedItems $toUnhide }
&$refreshData
}.GetNewClosure())
$btnEngage = New-UltixButton -Parent $modal -Text "ENGAGE Max CPPC" -X 173 -Y 400 -Width 175 -Height 38 -RGB @(150, 60, 60)
$btnEngage.Anchor = 'Bottom, Left'
$btnEngage.Add_Click({
Set-UltixCPPCState -Mode 'Engage'
&$refreshData
}.GetNewClosure())
$btnRelease = New-UltixButton -Parent $modal -Text "RELEASE CPPC" -X 356 -Y 400 -Width 150 -Height 38 -RGB @(150, 100, 60)
$btnRelease.Anchor = 'Bottom, Left'
$btnRelease.Add_Click({
Set-UltixCPPCState -Mode 'Release'
&$refreshData
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 514 -Y 400 -Width 131 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$modal.Controls.AddRange(@($lblDesc, $chkList, $lblItemNote))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Show-TimerModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(760, 485); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(760, 485)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 10); [void]$localFonts.Add($fDesc)
$fWarn      = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold); [void]$localFonts.Add($fWarn)
$fTimer     = New-Object System.Drawing.Font("Consolas", 10, [System.Drawing.FontStyle]::Bold); [void]$localFonts.Add($fTimer)
$fList      = New-Object System.Drawing.Font("Consolas", 10.5); [void]$localFonts.Add($fList)
$fNote      = New-Object System.Drawing.Font("Segoe UI", 9.0); [void]$localFonts.Add($fNote)
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(710, 38); $lblDesc.Font = $fDesc; $lblDesc.Anchor = 'Top, Left, Right'
$lblWarning = New-Object System.Windows.Forms.Label; $lblWarning.Text = "[!] BCD modifications require a system reboot to lock the TSC hardware timer."; $lblWarning.Location = New-Object System.Drawing.Point(15, 55); $lblWarning.Size = New-Object System.Drawing.Size(710, 20); $lblWarning.Font = $fWarn; $lblWarning.ForeColor = [System.Drawing.Color]::Orange; $lblWarning.Anchor = 'Top, Left, Right'
$lblCurrentTimer = New-Object System.Windows.Forms.Label
$lblCurrentTimer.Location = New-Object System.Drawing.Point(15, 412)
$lblCurrentTimer.Size = New-Object System.Drawing.Size(710, 20)
$lblCurrentTimer.Font = $fTimer
$lblCurrentTimer.ForeColor = [System.Drawing.Color]::Yellow
$lblCurrentTimer.Anchor = 'Bottom, Left, Right'
$chkList = New-Object System.Windows.Forms.CheckedListBox; $chkList.Location = New-Object System.Drawing.Point(15, 80); $chkList.Size = New-Object System.Drawing.Size(710, 196); $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38); $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245); $chkList.BorderStyle = "FixedSingle"; $chkList.Font = $fList; $chkList.CheckOnClick = $false; $chkList.HorizontalScrollbar = $true; $chkList.Anchor = 'Top, Bottom, Left, Right'
$lblItemNote = New-Object System.Windows.Forms.Label
$lblItemNote.Location = New-Object System.Drawing.Point(15, 284)
$lblItemNote.Size = New-Object System.Drawing.Size(710, 68)
$lblItemNote.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$lblItemNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 215, 235)
$lblItemNote.Font = $fNote
$lblItemNote.BorderStyle = "FixedSingle"
$lblItemNote.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 4)
$lblItemNote.Text = "Click any timer rule above to inspect its kernel/BCD effect."
$lblItemNote.Anchor = 'Bottom, Left, Right'
$localData = New-Object System.Collections.ArrayList
$testLockState = @{ IsLocked = $false }
$chkList.Add_SelectedIndexChanged({
if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
$lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
}
}.GetNewClosure())
$updateTimerLabel = ({
param([System.Windows.Forms.Label]$Lbl)
if ($null -eq $Lbl -or $Lbl.IsDisposed) { return }
$tStats = Get-CurrentTimerResolution
$modeTag = if ($testLockState.IsLocked) { " [0.5ms TEST ACTIVE]" } else { "" }
$Lbl.Text = "LIVE TIMER (2Hz): $($tStats.CurrentMs) ms (Max precision: $($tStats.LimitMs) ms | Default: $($tStats.DefaultMs) ms)$modeTag"
if ($tStats.CurrentMs -le 0.55) {
$Lbl.ForeColor = [System.Drawing.Color]::LightGreen
} elseif ($tStats.CurrentMs -le 1.05) {
$Lbl.ForeColor = [System.Drawing.Color]::Yellow
} else {
$Lbl.ForeColor = [System.Drawing.Color]::OrangeRed
}
}.GetNewClosure())
$refreshData = ({
$prevIdx = $chkList.SelectedIndex
$chkList.Items.Clear(); $localData.Clear()
$auditData = Get-HardwareState_Timer
foreach ($item in $auditData) {
[void]$localData.Add($item)
if ($item.IsOptimized) { [void]$chkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false) }
else { [void]$chkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true) }
}
if ($localData.Count -gt 0) {
$targetIdx = if ($prevIdx -ge 0 -and $prevIdx -lt $localData.Count) { $prevIdx } else { 0 }
$chkList.SelectedIndex = $targetIdx
$lblItemNote.Text = [string]$localData[$targetIdx].Note
}
&$updateTimerLabel $lblCurrentTimer
}.GetNewClosure())
&$refreshData
$timerPoll = New-Object System.Windows.Forms.Timer
$timerPoll.Interval = 500
$timerPoll.Tag = @{
Modal  = $modal
Label  = $lblCurrentTimer
Update = $updateTimerLabel
}
$timerPoll.Add_Tick({
$ctx = $this.Tag
if ($null -eq $ctx -or $ctx.Modal.IsDisposed -or $ctx.Label.IsDisposed) {
$this.Stop()
return
}
& $ctx.Update $ctx.Label
})
$timerPoll.Start()
$btnEngage = New-UltixButton -Parent $modal -Text "Enforce 0.5ms & TSC" -X 15 -Y 362 -Width 185 -Height 38 -RGB @(150, 60, 60)
$btnEngage.Anchor = 'Bottom, Left'
$btnEngage.Add_Click({
$applyQueue = @()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
if ($chkList.GetItemChecked($i)) { $applyQueue += $localData[$i] }
}
if ($applyQueue.Count -gt 0) {
$res = Invoke-ApplyTimerTweaks -SelectedItems $applyQueue -PassThru
if ($res.Failed -gt 0) {
[System.Windows.Forms.MessageBox]::Show("Applied $($res.Applied) timer rule(s), but $($res.Failed) failed.`r`nCheck the WinUltix log / Expert Console for details.", "Action Completed With Errors", "OK", "Warning")
} elseif ($res.Applied -gt 0) {
[System.Windows.Forms.MessageBox]::Show("Hardware timers optimized. Reboot required for BCD changes.", "Action Completed", "OK", "Information")
} else {
[System.Windows.Forms.MessageBox]::Show("Selected timer settings are already in the target state.", "No Changes Needed", "OK", "Information")
}
}
&$refreshData
}.GetNewClosure())
$btnRevert = New-UltixButton -Parent $modal -Text "Restore Defaults" -X 208 -Y 362 -Width 155 -Height 38 -RGB @(100, 100, 100)
$btnRevert.Anchor = 'Bottom, Left'
$btnRevert.Add_Click({
$revertErrors = [System.Collections.Generic.List[string]]::new()
$didChange    = $false
$regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel"
try {
$hadReg = ($null -ne (Get-ItemProperty -LiteralPath $regPath -Name "GlobalTimerResolutionRequests" -ErrorAction SilentlyContinue).GlobalTimerResolutionRequests)
Remove-UltixRegItem -Path $regPath -Name "GlobalTimerResolutionRequests" -IgnoreMissing -Module "Z7_Hardware"
if ($hadReg) { $didChange = $true }
} catch {
$revertErrors.Add("GlobalTimerResolutionRequests: $($_.Exception.Message)")
Write-GUI "    [!] Failed to remove GlobalTimerResolutionRequests: $($_.Exception.Message)"
}
$bcdState = Get-UltixBcdTimerFlags
foreach ($flag in @("disabledynamictick", "useplatformclock", "useplatformtick")) {
if ($bcdState.EnumOk -and -not $bcdState.Present.Contains($flag)) {
continue
}
try {
$ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/deletevalue", "{current}", $flag) -Module "Z7_Hardware"
if ($ec -ne 0) {
$revertErrors.Add("BCD ($flag): Exit $ec")
Write-GUI "    [!] bcdedit /deletevalue $flag failed (Exit: $ec)"
} else {
$didChange = $true
}
} catch {
$revertErrors.Add("BCD ($flag): $($_.Exception.Message)")
Write-GUI "    [!] bcdedit /deletevalue $flag launch failed: $($_.Exception.Message)"
}
}
$hpetRoot = "HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\PNP0103"
if (Test-Path -LiteralPath $hpetRoot) {
$hpetSubs = @(Get-ChildItem -LiteralPath $hpetRoot -ErrorAction SilentlyContinue)
try {
foreach ($sub in $hpetSubs) {
$hpetId = "ACPI\PNP0103\$($sub.PSChildName)"
if ([WinUltix.PnpTree]::IsDeviceDisabled($hpetId)) {
try {
$ec = Invoke-UltixExe -FilePath "pnputil.exe" -Arguments @("/enable-device", "$hpetId") -Module "Z7_Hardware"
if ($ec -ne 0 -and $ec -ne 3010) {
$revertErrors.Add("HPET ($hpetId): pnputil Exit $ec")
Write-GUI "    [!] pnputil /enable-device $hpetId failed (Exit: $ec)"
} else {
$didChange = $true
}
} catch {
$revertErrors.Add("HPET ($hpetId): $($_.Exception.Message)")
Write-GUI "    [!] pnputil /enable-device $hpetId launch failed: $($_.Exception.Message)"
}
}
}
} finally {
foreach ($sub in $hpetSubs) {
if ($null -ne $sub -and $sub -is [System.IDisposable]) { $sub.Dispose() }
}
}
}
if ($didChange) {
Set-UltixRebootRequired -Reason "BCD/Timer"
}
if ($revertErrors.Count -eq 0) {
if ($didChange) {
Write-GUI " -> Reverted Timer Subsystem & BCD flags to OS defaults."
[System.Windows.Forms.MessageBox]::Show("Default OS timer mechanisms and BCD values restored. HPET enabled. Reboot required.", "Revert Completed", "OK", "Information")
} else {
Write-GUI " -> Timer Subsystem & BCD flags are already at OS defaults."
[System.Windows.Forms.MessageBox]::Show("Timer subsystem and BCD flags are already at OS defaults. No changes were needed.", "Already At Defaults", "OK", "Information")
}
} else {
Write-GUI " -> [!] Timer Revert completed with $($revertErrors.Count) error(s): $($revertErrors -join '; ')"
[System.Windows.Forms.MessageBox]::Show("Timer revert finished with $($revertErrors.Count) error(s):`r`n`r`n$($revertErrors -join "`r`n")`r`n`r`nCheck the WinUltix log / Expert Console for details.", "Revert Completed With Errors", "OK", "Warning")
}
&$refreshData
}.GetNewClosure())
$btnTestPulse = New-UltixButton -Parent $modal -Text "Test 0.5ms Lock" -X 371 -Y 362 -Width 155 -Height 38 -RGB @(45, 110, 65)
$btnTestPulse.Anchor = 'Bottom, Left'
$btnTestPulse.Add_Click({
if (-not $testLockState.IsLocked) {
Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$true)" -Action {
[void][WinUltix.NtDll]::SetTimerResolution(5000, $true)
} -SuccessOutput "Engaged 0.5ms (5000 x 100ns) kernel timer lock" -Module "Z7_Hardware"
$testLockState.IsLocked = $true
$this.Text = "Stop 0.5ms Test"
$this.BackColor = [System.Drawing.Color]::FromArgb(255, 160, 90, 40)
Write-GUI " -> Engaged live NtSetTimerResolution(5000) 0.5ms kernel clock test."
} else {
Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$false)" -Action {
[void][WinUltix.NtDll]::SetTimerResolution(5000, $false)
} -SuccessOutput "Released 0.5ms kernel timer lock" -Module "Z7_Hardware"
$testLockState.IsLocked = $false
$this.Text = "Test 0.5ms Lock"
$this.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 110, 65)
Write-GUI " -> Released 0.5ms kernel clock test lock."
}
&$updateTimerLabel $lblCurrentTimer
}.GetNewClosure())
$btnRefresh = New-UltixButton -Parent $modal -Text "Refresh" -X 534 -Y 362 -Width 95 -Height 38 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Bottom, Left'
$btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 637 -Y 362 -Width 88 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$modal.Controls.AddRange(@($lblDesc, $lblWarning, $chkList, $lblItemNote, $lblCurrentTimer))
try {
[void]$modal.ShowDialog($global:form)
} finally {
if ($testLockState.IsLocked) {
try {
[void](Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$false)" -Action {
[void][WinUltix.NtDll]::SetTimerResolution(5000, $false)
} -SuccessOutput "Released 0.5ms kernel timer lock on modal close" -Module "Z7_Hardware")
Write-GUI " -> Released 0.5ms kernel clock test lock (Modal closed)."
} catch {
Write-GUI "    [!] Failed to release 0.5ms kernel clock test lock on close: $($_.Exception.Message)"
}
}
$timerPoll.Stop()
$timerPoll.Dispose()
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Show-NVMeModal {
param ([string]$Title, [string]$Description)
$modal = New-Object System.Windows.Forms.Form
$modal.Text = $Title; $modal.Size = New-Object System.Drawing.Size(680, 440); $modal.StartPosition = "CenterParent"; $modal.FormBorderStyle = "Sizable"; $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30); $modal.ForeColor = [System.Drawing.Color]::White
$modal.MinimumSize = New-Object System.Drawing.Size(680, 440)
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 10); [void]$localFonts.Add($fDesc)
$fWarn      = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold); [void]$localFonts.Add($fWarn)
$fList      = New-Object System.Drawing.Font("Consolas", 10.5); [void]$localFonts.Add($fList)
$fNote      = New-Object System.Drawing.Font("Segoe UI", 9.0); [void]$localFonts.Add($fNote)
$lblDesc = New-Object System.Windows.Forms.Label; $lblDesc.Text = $Description; $lblDesc.Location = New-Object System.Drawing.Point(15, 15); $lblDesc.Size = New-Object System.Drawing.Size(630, 38); $lblDesc.Font = $fDesc; $lblDesc.Anchor = 'Top, Left, Right'
$lblWarning = New-Object System.Windows.Forms.Label; $lblWarning.Text = "[!] System reboot is strictly required to apply PCI bus and NVMe driver changes."; $lblWarning.Location = New-Object System.Drawing.Point(15, 55); $lblWarning.Size = New-Object System.Drawing.Size(630, 20); $lblWarning.Font = $fWarn; $lblWarning.ForeColor = [System.Drawing.Color]::Orange; $lblWarning.Anchor = 'Top, Left, Right'
$chkList = New-Object System.Windows.Forms.CheckedListBox; $chkList.Location = New-Object System.Drawing.Point(15, 80); $chkList.Size = New-Object System.Drawing.Size(630, 162); $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38); $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245); $chkList.BorderStyle = "FixedSingle"; $chkList.Font = $fList; $chkList.CheckOnClick = $false; $chkList.HorizontalScrollbar = $true; $chkList.Anchor = 'Top, Bottom, Left, Right'
$lblItemNote = New-Object System.Windows.Forms.Label
$lblItemNote.Location = New-Object System.Drawing.Point(15, 250)
$lblItemNote.Size = New-Object System.Drawing.Size(630, 72)
$lblItemNote.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
$lblItemNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 215, 235)
$lblItemNote.Font = $fNote
$lblItemNote.BorderStyle = "FixedSingle"
$lblItemNote.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 4)
$lblItemNote.Text = "Click any I/O or memory rule above to inspect its hardware effect."
$lblItemNote.Anchor = 'Bottom, Left, Right'
$localData = New-Object System.Collections.ArrayList
$chkList.Add_SelectedIndexChanged({
if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
$lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
}
}.GetNewClosure())
$refreshData = ({
$prevIdx = $chkList.SelectedIndex
$modal.UseWaitCursor = $true
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
try {
$chkList.BeginUpdate()
$chkList.Items.Clear(); $localData.Clear()
$auditData = Get-HardwareState_NVMe
foreach ($item in $auditData) {
[void]$localData.Add($item)
if ($item.IsOptimized) { [void]$chkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false) }
else { [void]$chkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true) }
}
$chkList.EndUpdate()
if ($localData.Count -gt 0) {
$targetIdx = if ($prevIdx -ge 0 -and $prevIdx -lt $localData.Count) { $prevIdx } else { 0 }
$chkList.SelectedIndex = $targetIdx
$lblItemNote.Text = [string]$localData[$targetIdx].Note
}
} finally {
$modal.UseWaitCursor = $false
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::Default
}
}.GetNewClosure())
&$refreshData
$btnEngage = New-UltixButton -Parent $modal -Text "Disable Power States" -X 15 -Y 332 -Width 195 -Height 38 -RGB @(150, 60, 60)
$btnEngage.Anchor = 'Bottom, Left'
$btnEngage.Add_Click({
$applyQueue = @()
for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
if ($chkList.GetItemChecked($i)) { $applyQueue += $localData[$i] }
}
if ($applyQueue.Count -gt 0) {
$modal.UseWaitCursor = $true
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
$res = $null
try {
$res = Invoke-ApplyNVMeTweaks -SelectedItems $applyQueue -PassThru
} finally {
$modal.UseWaitCursor = $false
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::Default
}
if ($null -ne $res -and $res.Failed -gt 0) {
[System.Windows.Forms.MessageBox]::Show("Applied $($res.Applied) I/O or Memory rule(s), but $($res.Failed) failed.`r`nCheck the WinUltix log / Expert Console for details.", "Optimization Completed With Errors", "OK", "Warning")
} else {
[System.Windows.Forms.MessageBox]::Show("Selected I/O and Memory optimizations applied.`nReboot is required for PCIe/NVMe bus changes.", "Optimization Completed", "OK", "Information")
}
}
&$refreshData
}.GetNewClosure())
$btnRevert = New-UltixButton -Parent $modal -Text "Restore OS Defaults" -X 218 -Y 332 -Width 185 -Height 38 -RGB @(100, 100, 100)
$btnRevert.Anchor = 'Bottom, Left'
$btnRevert.Add_Click({
$revertErrors = [System.Collections.Generic.List[string]]::new()
$busChanged   = $false
$modal.UseWaitCursor = $true
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
try {
$pciPath = "HKLM:\SYSTEM\CurrentControlSet\Services\PCI\Parameters"
try {
$hadAspm = ($null -ne (Get-ItemProperty -LiteralPath $pciPath -Name "DisableASPM" -ErrorAction SilentlyContinue).DisableASPM)
Remove-UltixRegItem -Path $pciPath -Name "DisableASPM" -IgnoreMissing -Module "Z7_Hardware"
if ($hadAspm) { $busChanged = $true }
} catch {
$revertErrors.Add("DisableASPM: $($_.Exception.Message)")
Write-GUI "    [!] Failed to remove PCI DisableASPM: $($_.Exception.Message)"
}
$nvmePath = "HKLM:\SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device"
try {
$hadIdle = ($null -ne (Get-ItemProperty -LiteralPath $nvmePath -Name "IdlePowerMode" -ErrorAction SilentlyContinue).IdlePowerMode)
Remove-UltixRegItem -Path $nvmePath -Name "IdlePowerMode" -IgnoreMissing -Module "Z7_Hardware"
if ($hadIdle) { $busChanged = $true }
} catch {
$revertErrors.Add("IdlePowerMode: $($_.Exception.Message)")
Write-GUI "    [!] Failed to remove StorNVMe IdlePowerMode: $($_.Exception.Message)"
}
$smReg   = "HKLM:\SYSTEM\CurrentControlSet\Services\SysMain"
$smStart = (Get-ItemProperty -LiteralPath $smReg -Name "Start" -ErrorAction SilentlyContinue).Start
$smTemporarilyUnlocked = $false
try {
if ($smStart -eq 4) {
Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 3 -Module "Z7_Hardware"
$smTemporarilyUnlocked = $true
}
[void](Invoke-UltixStep -Command "Enable-MMAgent -MemoryCompression" -Action {
Enable-MMAgent -MemoryCompression -ErrorAction Stop
} -SuccessOutput "Restored System Memory Compression" -Module "Z7_Hardware")
} catch {
$revertErrors.Add("MMAgent: $($_.Exception.Message)")
Write-GUI "    [!] Failed to restore System Memory Compression (MMAgent): $($_.Exception.Message)"
} finally {
if ($smTemporarilyUnlocked) {
try {
Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 4 -Module "Z7_Hardware"
[void](Stop-UltixService -ServiceName "SysMain" -Module "Z7_Hardware")
} catch {
$revertErrors.Add("SysMain re-lock: $($_.Exception.Message)")
Write-GUI "    [!] Failed to re-lock SysMain after MMAgent revert: $($_.Exception.Message)"
}
}
}
} finally {
$modal.UseWaitCursor = $false
[System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::Default
}
if ($busChanged) {
Set-UltixRebootRequired -Reason "PCIe/NVMe"
}
if ($revertErrors.Count -eq 0) {
Write-GUI " -> Restored default PCI ASPM, StorNVMe APST, and MMAgent settings."
[System.Windows.Forms.MessageBox]::Show("Standard PCI/NVMe drivers and Memory Compression restored. Reboot is required to apply bus changes.", "Revert Completed", "OK", "Information")
} else {
Write-GUI " -> [!] I/O & Memory Revert completed with $($revertErrors.Count) error(s): $($revertErrors -join '; ')"
[System.Windows.Forms.MessageBox]::Show("Revert finished with $($revertErrors.Count) error(s):`r`n`r`n$($revertErrors -join "`r`n")`r`n`r`nCheck the WinUltix log / Expert Console for details.", "Revert Completed With Errors", "OK", "Warning")
}
&$refreshData
}.GetNewClosure())
$btnRefresh = New-UltixButton -Parent $modal -Text "Refresh Audit" -X 411 -Y 332 -Width 135 -Height 38 -RGB @(60, 100, 150)
$btnRefresh.Anchor = 'Bottom, Left'
$btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 554 -Y 332 -Width 91 -Height 38 -RGB @(60, 60, 60)
$btnClose.Anchor = 'Bottom, Left'
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$modal.Controls.AddRange(@($lblDesc, $chkList, $lblItemNote, $lblWarning))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Get-QuantumSchedulerInfo {
$regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
$rawVal  = (Get-ItemProperty -LiteralPath $regPath -Name "Win32PrioritySeparation" -ErrorAction SilentlyContinue).Win32PrioritySeparation
if ($null -eq $rawVal) { $rawVal = 2 }
$lenBits   = ($rawVal -shr 4) -band 3
$varBits   = ($rawVal -shr 2) -band 3
$boostBits = $rawVal -band 3
$lenStr = switch ($lenBits) {
2 { "Short Quantum (Low Input Latency)" }
1 { "Long Quantum (High Throughput / Workstation)" }
default { "OS Default (Short on Client SKU)" }
}
$varStr = switch ($varBits) {
1 { "Variable (Foreground Boosted vs Background)" }
2 { "Fixed (Equal Determinism Across Threads)" }
default { "OS Default (Variable on Client SKU)" }
}
$boostStr = switch ($boostBits) {
2 { "3:1 Foreground Ratio (Max Gaming Boost)" }
1 { "2:1 Foreground Ratio (Moderate Boost)" }
default { "1:1 Equal Slice (No Foreground Bias)" }
}
$binStr = [Convert]::ToString(([int]$rawVal -band 0x3F), 2).PadLeft(6, '0')
$bitFormatted = "$($binStr.Substring(0,2))|$($binStr.Substring(2,2))|$($binStr.Substring(4,2))"
return [PSCustomObject]@{
DecimalValue = [int]$rawVal
HexValue     = ("0x{0:X2}" -f [int]$rawVal)
BitMask      = $bitFormatted
LengthDesc   = $lenStr
VarDesc      = $varStr
BoostDesc    = $boostStr
}
}
function Show-QuantumSchedulerModal {
$modal = New-Object System.Windows.Forms.Form
$modal.Text = "WinUltix - Quantum Scheduler Matrix (Win32PrioritySeparation)"
$modal.Size = New-Object System.Drawing.Size(760, 520)
$modal.MinimumSize = New-Object System.Drawing.Size(760, 520)
$modal.StartPosition = "CenterParent"
$modal.FormBorderStyle = "FixedDialog"
$modal.MaximizeBox = $false
$modal.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
$modal.ForeColor = [System.Drawing.Color]::White
$modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$localFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fDesc      = New-Object System.Drawing.Font("Segoe UI", 9.5); [void]$localFonts.Add($fDesc)
$fTelemetry = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold); [void]$localFonts.Add($fTelemetry)
$fList      = New-Object System.Drawing.Font("Consolas", 10.5); [void]$localFonts.Add($fList)
$fDetail    = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Italic); [void]$localFonts.Add($fDetail)
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = "Modifies HKLM\...\PriorityControl\Win32PrioritySeparation. The Windows kernel (PsChangeQuantumTable) applies changes INSTANTLY in real time without a reboot, allowing live A/B testing in games."
$lblDesc.Location = New-Object System.Drawing.Point(15, 12)
$lblDesc.Size = New-Object System.Drawing.Size(715, 38)
$lblDesc.Font = $fDesc
$lblTelemetry = New-Object System.Windows.Forms.Label
$lblTelemetry.Location = New-Object System.Drawing.Point(15, 55)
$lblTelemetry.Size = New-Object System.Drawing.Size(715, 72)
$lblTelemetry.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
$lblTelemetry.ForeColor = [System.Drawing.Color]::LightGreen
$lblTelemetry.Font = $fTelemetry
$lblTelemetry.BorderStyle = "FixedSingle"
$lblTelemetry.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 6)
$profiles = @(
[PSCustomObject]@{ Value = 38; Hex = "0x26"; Name = "0x26 (38 dec) | Short | Variable | 3:1 Foreground Boost [Competitive FPS]"; Desc = "Fastest context switching + 3x CPU time slice for the active game window. Best for CS2, Valorant, Overwatch, and Apex." }
[PSCustomObject]@{ Value = 40; Hex = "0x28"; Name = "0x28 (40 dec) | Short | Fixed    | 1:1 Equal Slice      [WinUltix Heavy Default]"; Desc = "Deterministic fixed quantum. Prevents foreground render threads from starving audio (audiodg) or worker threads in UE5/heavy titles." }
[PSCustomObject]@{ Value = 42; Hex = "0x2A"; Name = "0x2A (42 dec) | Short | Fixed    | 3:1 Hybrid Matrix    [Enthusiast Low-Jitter]"; Desc = "Combines Fixed quantum bitmask (10) with maximum quantum table index (10). Popular among competitive latency tuners." }
[PSCustomObject]@{ Value = 22; Hex = "0x16"; Name = "0x16 (22 dec) | Long  | Variable | 3:1 Foreground Boost [Cache-Heavy Simulators]"; Desc = "Longer execution slices reduce context-switch L1/L2 cache flushes. Useful in MSFS, Tarkov, or strategy sims." }
[PSCustomObject]@{ Value = 2;  Hex = "0x02"; Name = "0x02 (2 dec)  | OS Default       | 3:1 Standard Client  [Windows 11 Factory]"; Desc = "Standard Windows 11 out-of-the-box scheduler behavior (6:2 quantum ticks)." }
)
$listBox = New-Object System.Windows.Forms.ListBox
$listBox.Location = New-Object System.Drawing.Point(15, 140)
$listBox.Size = New-Object System.Drawing.Size(715, 165)
$listBox.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
$listBox.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
$listBox.BorderStyle = "FixedSingle"
$listBox.Font = $fList
foreach ($p in $profiles) { [void]$listBox.Items.Add($p.Name) }
$lblDetail = New-Object System.Windows.Forms.Label
$lblDetail.Location = New-Object System.Drawing.Point(15, 315)
$lblDetail.Size = New-Object System.Drawing.Size(715, 45)
$lblDetail.ForeColor = [System.Drawing.Color]::Silver
$lblDetail.Font = $fDetail
$refreshInfo = ({
$info = Get-QuantumSchedulerInfo
$lblTelemetry.Text = "ACTIVE KERNEL STATE : $($info.HexValue) ($($info.DecimalValue) dec) | 6-Bit Mask (AA|BB|CC): [$($info.BitMask)]`r`n" +
"QUANTUM LENGTH      : $($info.LengthDesc)`r`n" +
"SCHEDULER MODE      : $($info.VarDesc) | $($info.BoostDesc)"
for ($i = 0; $i -lt $profiles.Count; $i++) {
if ($profiles[$i].Value -eq $info.DecimalValue) {
$listBox.SelectedIndex = $i
break
}
}
}.GetNewClosure())
$listBox.Add_SelectedIndexChanged({
if ($listBox.SelectedIndex -ge 0) {
$lblDetail.Text = "Engineering Note: " + $profiles[$listBox.SelectedIndex].Desc
}
}.GetNewClosure())
&$refreshInfo
if ($listBox.SelectedIndex -lt 0) { $listBox.SelectedIndex = 0 }
$btnApply = New-UltixButton -Parent $modal -Text "Apply Selected Quantum (Live)" -X 15 -Y 425 -Width 295 -Height 38 -RGB @(150, 60, 60)
$btnApply.Add_Click({
if ($listBox.SelectedIndex -lt 0) { return }
$sel = $profiles[$listBox.SelectedIndex]
try {
Set-UltixRegValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -Name "Win32PrioritySeparation" -Value $sel.Value -Type DWord -Module "Z7_Hardware"
Write-GUI " -> [LIVE QUANTUM] Enforced Win32PrioritySeparation = $($sel.Hex) ($($sel.Value) dec) [$($sel.Name)]"
} catch {
Write-GUI "    [!] [LIVE QUANTUM] Failed to enforce Win32PrioritySeparation = $($sel.Hex): $($_.Exception.Message)"
[System.Windows.Forms.MessageBox]::Show("Failed to write Win32PrioritySeparation:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error")
}
&$refreshInfo
}.GetNewClosure())
$btnReset = New-UltixButton -Parent $modal -Text "Restore Factory (0x02)" -X 320 -Y 425 -Width 215 -Height 38 -RGB @(60, 100, 150)
$btnReset.Add_Click({
try {
Set-UltixRegValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -Name "Win32PrioritySeparation" -Value 2 -Type DWord -Module "Z7_Hardware"
Write-GUI " -> [LIVE QUANTUM] Restored factory Win32PrioritySeparation = 0x02 (2 dec)."
} catch {
Write-GUI "    [!] [LIVE QUANTUM] Failed to restore factory Win32PrioritySeparation (0x02): $($_.Exception.Message)"
[System.Windows.Forms.MessageBox]::Show("Failed to restore Win32PrioritySeparation:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error")
}
&$refreshInfo
}.GetNewClosure())
$btnClose = New-UltixButton -Parent $modal -Text "Close" -X 610 -Y 425 -Width 120 -Height 38 -RGB @(60, 60, 60)
$btnClose.DialogResult = "Cancel"
$modal.CancelButton = $btnClose
$modal.Controls.AddRange(@($lblDesc, $lblTelemetry, $listBox, $lblDetail))
try {
[void]$modal.ShowDialog($global:form)
} finally {
$modal.Dispose()
foreach ($f in $localFonts) { if ($null -ne $f) { $f.Dispose() } }
}
}
function Initialize-Z7UI {
param([System.Windows.Forms.TabControl]$TabControl)
$tab = New-Object System.Windows.Forms.TabPage
$tab.Text = "Hardware"
$tab.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
$topo = Get-CPUTopologyProfile
$lblPreFlight = New-Object System.Windows.Forms.Label
$lblPreFlight.Text = "Pre-Flight CPU Affinity & CPPC P-State Control"
$lblPreFlight.AccessibleName = "SectionHeader"
$lblPreFlight.UseMnemonic = $false
$lblPreFlight.Location = New-Object System.Drawing.Point(15, 14)
$lblPreFlight.Size = New-Object System.Drawing.Size(380, 20)
$lblPreFlight.ForeColor = [System.Drawing.Color]::DarkGray
$lblPreFlight.Font = Get-UltixFont -Role "SectionHeader"
if ($topo.IsSupported) {
[void](New-UltixButton -Parent $tab -X 15 -Y 36 -Width 240 -Height 40 -RGB @(135, 50, 50) `
-Text "Affinity Lasso (CPU Core Lock)" `
-Description "Lock background apps to specific cores ($($topo.CoreDesc)) to free up prime gaming cores." `
-OnClick ({ Show-AffinityModal "Affinity Lasso - $($topo.Label)" "Lock background processes to $($topo.CoreDesc) with BelowNormal priority." }.GetNewClosure()))
} else {
$btnAffinity = New-UltixButton -Parent $tab -X 15 -Y 36 -Width 240 -Height 40 -RGB @(45, 45, 48) `
-ForeColor ([System.Drawing.Color]::DarkGray) `
-Text "Affinity Lasso (Requires 6+ Cores)" `
-Description "Affinity Lasso is disabled on 2-Core and 4-Core CPUs because locking background threads leaves too few cores for games."
$btnAffinity.Enabled = $false
}
[void](New-UltixButton -Parent $tab -X 15 -Y 86 -Width 240 -Height 40 -RGB @(55, 58, 64) `
-Text "CPPC P-State Unhider" `
-Description "Unhide and manage advanced AMD/Intel CPPC power states with an automatic SYSTEM Dead Man's Switch." `
-OnClick { Show-CPPCModal "CPPC Management" "Unhide advanced power plan settings (EPP, Demote, Promote)." })
[void](New-UltixButton -Parent $tab -X 265 -Y 36 -Width 120 -Height 90 -RGB @(45, 85, 125) `
-Text "Generate Pre-Flight Shortcut" `
-Description "Create a desktop shortcut to instantly toggle CPU Affinity Lasso and Max CPPC rules right before launching a game." `
-OnClick { New-PreFlightShortcut })
$lblTuners = New-Object System.Windows.Forms.Label
$lblTuners.Text = "Kernel, Bus & Latency Tuners (Backup & Revert)"
$lblTuners.AccessibleName = "SectionHeader"
$lblTuners.UseMnemonic = $false
$lblTuners.Location = New-Object System.Drawing.Point(15, 136)
$lblTuners.Size = New-Object System.Drawing.Size(370, 19)
$lblTuners.ForeColor = [System.Drawing.Color]::DarkGray
$lblTuners.Font = Get-UltixFont -Role "SectionHeader"
[void](New-UltixButton -Parent $tab -X 15 -Y 157 -Width 180 -Height 38 -RGB @(55, 58, 64) `
-Text "Quantum Scheduler Matrix" `
-Description "[LIVE / NO REBOOT] Win32PrioritySeparation quantum tuner (0x26, 0x28, 0x2A, 0x16, 0x02). Applies instantly for live A/B testing in games." `
-OnClick { Show-QuantumSchedulerModal })
[void](New-UltixButton -Parent $tab -X 205 -Y 157 -Width 180 -Height 38 -RGB @(55, 58, 64) `
-Text "MSI & IRQ Affinity Enforcer" `
-Description "[REBOOT REQUIRED + LIVE ETW] Force PCI MSI mode, set Interrupt Priority, offload GPU/NIC IRQs from Core 0, and profile live kernel .sys DPC load." `
-OnClick { Show-MsiModal "MSI & IRQ Affinity Enforcer" "Force PCI devices into MSI mode, adjust interrupt priority, and offload high-DPC drivers (GPU/NIC) from Core 0." })
[void](New-UltixButton -Parent $tab -X 15 -Y 201 -Width 180 -Height 38 -RGB @(55, 58, 64) `
-Text "System Timer & TSC (0.5ms)" `
-Description "[REBOOT REQUIRED] Fix Windows 11 global 0.5ms timer requests, disable Dynamic Tick/HPET, and verify live timer resolution at 2Hz." `
-OnClick { Show-TimerModal "Timer Resolution Subsystem" "Enable legacy 0.5ms requests globally and stabilize DPC latency." })
[void](New-UltixButton -Parent $tab -X 205 -Y 201 -Width 180 -Height 38 -RGB @(55, 58, 64) `
-Text "I/O & Memory Optimizer" `
-Description "[REBOOT REQUIRED / LIVE MMAGENT] Disable PCIe ASPM, StorNVMe APST sleep states, and System Memory Compression to eliminate micro-stutters." `
-OnClick { Show-NVMeModal "I/O & Memory Optimizer" "Prevent NVMe and PCIe bus from entering low-power states (D3hot/L1.2) and disable RAM compression." })
[void](New-UltixButton -Parent $tab -X 15 -Y 245 -Width 370 -Height 36 -RGB @(55, 58, 64) `
-Text "Network NDIS & TCP Latency Tuner" `
-Description "[ADAPTER RESTART] Tune low-latency NDIS properties (Interrupt Moderation, EEE, Flow Control), TCPNoDelay, RSS/RSC/LSO with full backup & revert." `
-OnClick { Show-NetworkModal "Network Optimizer" "Disable flow control, power saving, interrupt moderation, and enforce TCPNoDelay." })
$lblDiag = New-Object System.Windows.Forms.Label
$lblDiag.Text = "Hardware Diagnostics (Read-Only / Safe to Scan)"
$lblDiag.AccessibleName = "SectionHeader"
$lblDiag.UseMnemonic = $false
$lblDiag.Location = New-Object System.Drawing.Point(15, 289)
$lblDiag.Size = New-Object System.Drawing.Size(370, 19)
$lblDiag.ForeColor = [System.Drawing.Color]::LightSkyBlue
$lblDiag.Font = Get-UltixFont -Role "SectionHeader"
[void](New-UltixButton -Parent $tab -X 15 -Y 310 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "USB XHCI Topology Map" `
-Description "[READ-ONLY DIAGNOSTIC] Maps physical USB XHCI controllers to CPU Direct PCIe lanes vs Chipset PCH bridges and flags Mouse/DAC/VR contention." `
-OnClick { Show-UsbTopologyModal })
[void](New-UltixButton -Parent $tab -X 205 -Y 310 -Width 180 -Height 40 -RGB @(45, 85, 125) `
-Text "WHEA OC Error Decoder" `
-Description "[READ-ONLY DIAGNOSTIC] Scans System Event Logs for CPU/FCLK/DDR5/PCIe instability, maps APIC IDs to physical cores, and inspects raw MCA logs." `
-OnClick { Show-WHEAModal "WHEA Logger" "Analyze hardware errors to find unstable CPU cores, FCLK, DDR5 timings, or PCIe links." })
$lblDpcHeader = New-Object System.Windows.Forms.Label
$lblDpcHeader.Text = "Live Kernel Interrupt & DPC Monitor (ntdll.dll)"
$lblDpcHeader.AccessibleName = "SectionHeader"
$lblDpcHeader.UseMnemonic = $false
$lblDpcHeader.Location = New-Object System.Drawing.Point(15, 365)
$lblDpcHeader.Size = New-Object System.Drawing.Size(380, 20)
$lblDpcHeader.ForeColor = [System.Drawing.Color]::DarkGray
$lblDpcHeader.Font = Get-UltixFont -Role "SectionHeader"
$fTabDpc    = New-Object System.Drawing.Font("Consolas", 8.5, [System.Drawing.FontStyle]::Bold)
$fTabLegend = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Italic)
$lblTabDpc = New-Object System.Windows.Forms.Label
$lblTabDpc.Location = New-Object System.Drawing.Point(15, 387)
$lblTabDpc.Size = New-Object System.Drawing.Size(370, 68)
$lblTabDpc.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
$lblTabDpc.ForeColor = [System.Drawing.Color]::LightSkyBlue
$lblTabDpc.Font = $fTabDpc
$lblTabDpc.TextAlign = "TopLeft"
$lblTabDpc.BorderStyle = "FixedSingle"
$lblTabDpc.Padding = New-Object System.Windows.Forms.Padding(5, 5, 5, 4)
$lblTabLegend = New-Object System.Windows.Forms.Label
$lblTabLegend.Text = "C0..Cn = Physical Cores (SMT: 2 LP#/Core) | LP# = Logical Thread`r`nColor = Core 0 Load: Green (<30%) | Yellow (30-54%) | Red (>=55%)"
$lblTabLegend.Location = New-Object System.Drawing.Point(15, 459)
$lblTabLegend.Size = New-Object System.Drawing.Size(370, 30)
$lblTabLegend.ForeColor = [System.Drawing.Color]::DarkGray
$lblTabLegend.Font = $fTabLegend
$tabDpcState = @{ PrevCounts = $null; IsRunning = $false; LastSnap = $null }
Update-UltixDpcMonitorUI -TargetLabel $lblTabDpc -State $tabDpcState -CompactMode
$tabDpcTimer = New-Object System.Windows.Forms.Timer
$tabDpcTimer.Interval = 1000
$tabDpcTimer.Tag = @{
TabControl = $TabControl
Tab        = $tab
Label      = $lblTabDpc
State      = $tabDpcState
}
$tabDpcTimer.Add_Tick({
$ctx = $this.Tag
if ($null -eq $ctx -or $ctx.Label.IsDisposed) {
$this.Stop()
return
}
if ($ctx.TabControl.SelectedTab -eq $ctx.Tab) {
Update-UltixDpcMonitorUI -TargetLabel $ctx.Label -State $ctx.State -CompactMode
}
})
$btnToggleDpc = New-UltixButton -Parent $tab -X 15 -Y 495 -Width 320 -Height 36 -RGB @(45, 85, 125) `
-Text "Start Live DPC Monitor (1Hz Stream)" `
-Description "Toggles real-time 1Hz polling of ntdll!NtQuerySystemInformation (SystemInterruptInformation). Automatically pauses if you switch tabs."
$btnHelpDpc = New-UltixButton -Parent $tab -X 345 -Y 495 -Width 40 -Height 36 -RGB @(72, 76, 82) `
-Text "?" `
-Description "DPC LEGEND & REPORT: Samples per-core DPC distribution over 1s and prints a compact breakdown of all physical cores (C0..Cn) and logical threads (LP#) to the log."
$uiContext = @{
Timer = $tabDpcTimer
Label = $lblTabDpc
State = $tabDpcState
}
$btnToggleDpc.Tag = $uiContext
$btnHelpDpc.Tag   = $uiContext
$btnToggleDpc.Add_Click({
$ctx   = $this.Tag
$state = $ctx.State
$timer = $ctx.Timer
$lbl   = $ctx.Label
if (-not $state.IsRunning) {
$state.IsRunning  = $true
$state.PrevCounts = $null
$this.Text        = "Stop Live DPC Monitor [ACTIVE - 1Hz]"
$this.BackColor   = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
$timer.Start()
Write-GUI " -> Live Kernel DPC Monitor started (1Hz polling)."
} else {
$timer.Stop()
$state.IsRunning = $false
$this.Text       = "Start Live DPC Monitor (1Hz Stream)"
$this.BackColor  = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
if ($null -ne $state.LastSnap -and $state.LastSnap.HasLiveDelta) {
Write-UltixDpcReport -Snapshot $state.LastSnap
} else {
Write-GUI " -> Live Kernel DPC Monitor stopped.`n"
}
Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
}
})
$btnHelpDpc.Add_Click({
$ctx   = $this.Tag
$state = $ctx.State
$lbl   = $ctx.Label
Write-UltixDpcReport -Snapshot $state.LastSnap
Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
})
$tab.Tag = @{
Timer = $tabDpcTimer
Fonts = @($fTabDpc, $fTabLegend)
}
$tab.Add_Disposed({
$ctx = $this.Tag
if ($null -ne $ctx) {
if ($null -ne $ctx.Timer) {
$ctx.Timer.Stop()
$ctx.Timer.Dispose()
}
if ($null -ne $ctx.Fonts) {
foreach ($f in $ctx.Fonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
}
})
$tab.Controls.AddRange(@($lblPreFlight, $lblTuners, $lblDiag, $lblDpcHeader, $lblTabDpc, $lblTabLegend))
$TabControl.Controls.Add($tab)
}
$Global:UltixToolkitFunctions = [System.Collections.Generic.List[string]]::new()
foreach ($fn in (Get-ChildItem -Path Function:\)) {
if (-not $baselineFunctions.Contains($fn.Name)) {
$Global:UltixToolkitFunctions.Add($fn.Name)
Set-Item -Path "Function:\global:$($fn.Name)" -Value $fn.ScriptBlock -Force -ErrorAction SilentlyContinue
}
}
[WinUltix.NativeMethods]::EnableGdiDpiScaling()
[System.Windows.Forms.Application]::EnableVisualStyles()
$global:form = New-Object System.Windows.Forms.Form
$global:form.Text = "WinUltix - Ultimate System Toolkit $AppVersion"
$global:form.Size = New-Object System.Drawing.Size(1280, 800)
$global:form.MinimumSize = New-Object System.Drawing.Size(1280, 750)
$global:form.StartPosition = "CenterScreen"
$global:form.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
$global:form.FormBorderStyle = "Sizable"
$global:form.MaximizeBox = $true
$global:form.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$fntDescBox = New-Object System.Drawing.Font("Consolas", 10, [System.Drawing.FontStyle]::Italic)
$fntInfoBox = New-Object System.Drawing.Font("Consolas", 10)
$global:descBox = New-Object System.Windows.Forms.TextBox
$global:descBox.Multiline = $true; $global:descBox.Location = New-Object System.Drawing.Point(440, 20)
$global:descBox.Size = New-Object System.Drawing.Size(800, 80)
$global:descBox.BackColor = [System.Drawing.Color]::FromArgb(255, 25, 25, 25); $global:descBox.ForeColor = [System.Drawing.Color]::LightSkyBlue; $global:descBox.ReadOnly = $true; $global:descBox.Font = $fntDescBox
$global:descBox.Text = "Hover over any button to see operation details."
$global:descBox.Anchor = 'Top, Left, Right'
$global:infoBox = New-Object System.Windows.Forms.RichTextBox
$global:infoBox.Multiline = $true
$global:infoBox.Location = New-Object System.Drawing.Point(440, 110)
$global:infoBox.Size = New-Object System.Drawing.Size(800, 610)
$global:infoBox.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 15, 15)
$global:infoBox.ForeColor = [System.Drawing.Color]::LightGray
$global:infoBox.BorderStyle = "FixedSingle"
$global:infoBox.ReadOnly = $true
$global:infoBox.DetectUrls = $false
$global:infoBox.ScrollBars = "Vertical"
$global:infoBox.Font = $fntInfoBox
$global:infoBox.Anchor = 'Top, Bottom, Left, Right'
$global:infoBox.Add_HandleCreated({ [WinUltix.NativeMethods]::EnableDarkScrollbars($this.Handle) })
Write-UltixSystemBanner -StatusMessage "Ready for deployment. Modular architecture loaded successfully." -ShowQuickGuide
$global:tabControl = New-Object WinUltix.DarkTabControl
$global:tabControl.Font = Get-UltixFont -Role "TabHeader"
$global:tabControl.Location = New-Object System.Drawing.Point(10, 20)
$global:tabControl.Size = New-Object System.Drawing.Size(410, 700)
$global:tabControl.Anchor = 'Top, Bottom, Left'
$global:progBar = New-Object WinUltix.DarkProgressBar
$global:progBar.Location = New-Object System.Drawing.Point(440, 724)
$global:progBar.Size = New-Object System.Drawing.Size(258, 28)
$global:progBar.Minimum = 0
$global:progBar.Maximum = 100
$global:progBar.Anchor = 'Bottom, Left, Right'
Initialize-Z1UI -TabControl $global:tabControl
Initialize-Z2UI -TabControl $global:tabControl
Initialize-Z3UI -TabControl $global:tabControl
Initialize-Z4UI -TabControl $global:tabControl
Initialize-Z5UI -TabControl $global:tabControl
Initialize-Z6UI -TabControl $global:tabControl
Initialize-Z7UI -TabControl $global:tabControl
$global:tabControl.Add_SelectedIndexChanged({ Restore-Log })
Restore-Log
$footerFont = Get-UltixFont -Role "FooterButton"
$global:btnExpertConsole = New-Object System.Windows.Forms.Button
$global:btnExpertConsole.Text = "[ Expert: OFF ]"
$global:btnExpertConsole.UseMnemonic = $false
$global:btnExpertConsole.Location = New-Object System.Drawing.Point(708, 724)
$global:btnExpertConsole.Size = New-Object System.Drawing.Size(138, 28)
$global:btnExpertConsole.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 48)
$global:btnExpertConsole.ForeColor = [System.Drawing.Color]::LightGray
$global:btnExpertConsole.FlatStyle = "Flat"
$global:btnExpertConsole.Anchor = 'Bottom, Right'
$global:btnExpertConsole.AccessibleName = "FooterButton"
$global:btnExpertConsole.Font = Get-UltixFittedFont -Control $global:btnExpertConsole -Role "FooterButton"
[WinUltix.ExpertConsole]::BindHostButton($global:btnExpertConsole)
$global:btnExpertConsole.Add_MouseEnter({ Show-Description "Toggles the dedicated live Expert Console window exposing exact PowerShell commands, registry writes, and exit codes in real time (independent of blocking modals)." })
$global:btnExpertConsole.Add_MouseLeave({ Restore-Log })
$global:btnExpertConsole.Add_Click({
Initialize-WinUltixIcon
if ($null -ne $global:UltixAppIcon) {
[WinUltix.ExpertConsole]::SetIcon($global:UltixAppIcon)
}
$isNowOpen = [WinUltix.ExpertConsole]::Toggle()
if ($isNowOpen) {
Write-UltixExpertCommand -CommandText "Expert Command & Output Stream attached (PID: $PID | Dedicated STA Console Active)" -Module "SYSTEM"
Write-UltixExpertResult -OutputText "[TIP] Closing [X] safely hides this window. Use toolbar for Clear, Copy All, Auto-Scroll, or On Top." -ExitCode 0 -Module "SYSTEM"
}
})
$global:btnFontDec = New-Object System.Windows.Forms.Button
$global:btnFontDec.Text = "A-"
$global:btnFontDec.UseMnemonic = $false
$global:btnFontDec.Location = New-Object System.Drawing.Point(856, 724)
$global:btnFontDec.Size = New-Object System.Drawing.Size(42, 28)
$global:btnFontDec.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 48)
$global:btnFontDec.ForeColor = [System.Drawing.Color]::LightSkyBlue
$global:btnFontDec.FlatStyle = "Flat"
$global:btnFontDec.Anchor = 'Bottom, Right'
$global:btnFontDec.Font = $footerFont
$global:btnFontDec.Enabled = ($global:UltixTypography.ScaleOffset -gt -1.0)
$global:btnFontDec.Add_MouseEnter({ Show-Description "Decreases UI & modal button font size by 0.5 pt (Lower safety limit: -1.0 pt)." })
$global:btnFontDec.Add_MouseLeave({ Restore-Log })
$global:btnFontDec.Add_Click({ Set-UltixFontScale -Delta -0.5 })
$global:btnFontInc = New-Object System.Windows.Forms.Button
$global:btnFontInc.Text = "A+"
$global:btnFontInc.UseMnemonic = $false
$global:btnFontInc.Location = New-Object System.Drawing.Point(904, 724)
$global:btnFontInc.Size = New-Object System.Drawing.Size(42, 28)
$global:btnFontInc.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 48)
$global:btnFontInc.ForeColor = [System.Drawing.Color]::LightSkyBlue
$global:btnFontInc.FlatStyle = "Flat"
$global:btnFontInc.Anchor = 'Bottom, Right'
$global:btnFontInc.Font = $footerFont
$global:btnFontInc.Enabled = ($global:UltixTypography.ScaleOffset -lt 1.5)
$global:btnFontInc.Add_MouseEnter({ Show-Description "Increases UI & modal button font size by 0.5 pt (Upper safety limit: +1.5 pt)." })
$global:btnFontInc.Add_MouseLeave({ Restore-Log })
$global:btnFontInc.Add_Click({ Set-UltixFontScale -Delta 0.5 })
$btnExportLog = New-Object System.Windows.Forms.Button
$btnExportLog.Text = "Export Log to Desktop"
$btnExportLog.UseMnemonic = $false
$btnExportLog.Location = New-Object System.Drawing.Point(956, 724)
$btnExportLog.Size = New-Object System.Drawing.Size(164, 28)
$btnExportLog.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
$btnExportLog.ForeColor = [System.Drawing.Color]::White
$btnExportLog.FlatStyle = "Flat"
$btnExportLog.Anchor = 'Bottom, Right'
$btnExportLog.AccessibleName = "FooterButton"
$btnExportLog.Font = Get-UltixFittedFont -Control $btnExportLog -Role "FooterButton"
$btnExportLog.Add_MouseEnter({ Show-Description "Exports the current main diagnostic log to a UTF-8 timestamped .txt file on your Desktop." })
$btnExportLog.Add_MouseLeave({ Restore-Log })
$btnExportLog.Add_Click({
if ($global:infoBox.Text.Length -gt 0) {
try {
$desktop = [Environment]::GetFolderPath("Desktop")
$logPath = Join-Path $desktop "WinUltix_Log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
[System.IO.File]::WriteAllText($logPath, $global:infoBox.Text, [System.Text.UTF8Encoding]::new($false))
Write-GUI "-> Log successfully exported to: $logPath"
} catch {
Write-GUI "  [ERROR] Failed to export log: $($_.Exception.Message)"
}
} else {
[System.Windows.Forms.MessageBox]::Show("Log is empty.", "Export Failed")
}
})
$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Text = "[ Clear Log ]"
$btnClearLog.UseMnemonic = $false
$btnClearLog.Location = New-Object System.Drawing.Point(1130, 724)
$btnClearLog.Size = New-Object System.Drawing.Size(110, 28)
$btnClearLog.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 48)
$btnClearLog.ForeColor = [System.Drawing.Color]::LightGray
$btnClearLog.FlatStyle = "Flat"
$btnClearLog.Anchor = 'Bottom, Right'
$btnClearLog.AccessibleName = "FooterButton"
$btnClearLog.Font = Get-UltixFittedFont -Control $btnClearLog -Role "FooterButton"
$btnClearLog.Add_MouseEnter({ Show-Description "Clears the main log output and reprints the live hardware & OS system banner." })
$btnClearLog.Add_MouseLeave({ Restore-Log })
$btnClearLog.Add_Click({
$global:infoBox.Clear()
Write-UltixSystemBanner -StatusMessage "Ready for deployment."
})
$btnCredits = New-Object System.Windows.Forms.Button
$btnCredits.Text = "[ About / GitHub ]"
$btnCredits.UseMnemonic = $false
$btnCredits.Location = New-Object System.Drawing.Point(10, 724)
$btnCredits.Size = New-Object System.Drawing.Size(130, 28)
$btnCredits.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 48)
$btnCredits.ForeColor = [System.Drawing.Color]::LightGray
$btnCredits.FlatStyle = "Flat"
$btnCredits.Anchor = 'Bottom, Left'
$btnCredits.AccessibleName = "FooterButton"
$btnCredits.Font = Get-UltixFittedFont -Control $btnCredits -Role "FooterButton"
$btnCredits.Add_MouseEnter({ Show-Description "Displays WinUltix version info, engineering credits, GitHub repository, and support links." })
$btnCredits.Add_MouseLeave({ Restore-Log })
$btnCredits.Add_Click({
$aboutForm = New-Object System.Windows.Forms.Form
$aboutForm.Text = "About WinUltix"
$aboutForm.Size = New-Object System.Drawing.Size(420, 270)
$aboutForm.StartPosition = "CenterParent"
$aboutForm.FormBorderStyle = "FixedDialog"
$aboutForm.MaximizeBox = $false
$aboutForm.MinimizeBox = $false
$aboutForm.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
$aboutForm.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
$picLogo = New-Object System.Windows.Forms.PictureBox
$picLogo.Location = New-Object System.Drawing.Point(20, 22)
$picLogo.Size = New-Object System.Drawing.Size(64, 64)
$picLogo.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$disposeSrcLogo = $false
$srcLogo = if ($null -ne $global:UltixHighResLogo) {
$global:UltixHighResLogo
} elseif ($null -ne $global:UltixAppIcon) {
$disposeSrcLogo = $true
$global:UltixAppIcon.ToBitmap()
} else { $null }
if ($null -ne $srcLogo) {
$bmpLogo = New-Object System.Drawing.Bitmap(64, 64, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$gLogo   = [System.Drawing.Graphics]::FromImage($bmpLogo)
try {
$gLogo.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$gLogo.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
$gLogo.PixelOffsetMode   = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
$gLogo.DrawImage($srcLogo, 0, 0, 64, 64)
} finally {
$gLogo.Dispose()
if ($disposeSrcLogo) { $srcLogo.Dispose() }
}
$picLogo.Image = $bmpLogo
}
$aboutFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
$fntAboutTitle = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
$fntAboutBody  = New-Object System.Drawing.Font("Segoe UI", 9.5)
$fntAboutLink  = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$fntAboutBtn   = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$aboutFonts.AddRange([System.Drawing.Font[]]@($fntAboutTitle, $fntAboutBody, $fntAboutLink, $fntAboutBtn))
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Location = New-Object System.Drawing.Point(98, 20)
$lblTitle.Size = New-Object System.Drawing.Size(295, 24)
$lblTitle.ForeColor = [System.Drawing.Color]::Cyan
$lblTitle.Font = $fntAboutTitle
$lblTitle.Text = "WinUltix $AppVersion"
$lblAbout = New-Object System.Windows.Forms.Label
$lblAbout.Location = New-Object System.Drawing.Point(98, 46)
$lblAbout.Size = New-Object System.Drawing.Size(295, 65)
$lblAbout.ForeColor = [System.Drawing.Color]::LightGray
$lblAbout.Font = $fntAboutBody
$lblAbout.Text = "Ultimate Windows System and Hardware Toolkit`nArchitecture, Low-Level Engineering, Tests: Firever`n100% Native Zero-WMI | Symmetric Revert Engine"
$linkGit = New-Object System.Windows.Forms.LinkLabel
$linkGit.Location = New-Object System.Drawing.Point(20, 120)
$linkGit.Size = New-Object System.Drawing.Size(370, 20)
$linkGit.LinkColor = [System.Drawing.Color]::LightSkyBlue
$linkGit.ActiveLinkColor = [System.Drawing.Color]::Cyan
$linkGit.Font = $fntAboutLink
$linkGit.Text = "https://github.com/Firever-ultix/WinUltix"
$linkGit.Add_LinkClicked({ Start-Process "https://github.com/Firever-ultix/WinUltix" -ErrorAction SilentlyContinue })
$linkcoffee = New-Object System.Windows.Forms.LinkLabel
$linkcoffee.Location = New-Object System.Drawing.Point(20, 145)
$linkcoffee.Size = New-Object System.Drawing.Size(370, 20)
$linkcoffee.LinkColor = [System.Drawing.Color]::LightSkyBlue
$linkcoffee.ActiveLinkColor = [System.Drawing.Color]::Cyan
$linkcoffee.Font = $fntAboutLink
$linkcoffee.Text = "https://buymeacoffee.com/firever"
$linkcoffee.Add_LinkClicked({ Start-Process "https://buymeacoffee.com/firever" -ErrorAction SilentlyContinue })
$btnAboutOK = New-Object System.Windows.Forms.Button
$btnAboutOK.Text = "Close"
$btnAboutOK.Location = New-Object System.Drawing.Point(160, 185)
$btnAboutOK.Size = New-Object System.Drawing.Size(90, 28)
$btnAboutOK.Font = $fntAboutBtn
$btnAboutOK.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
$btnAboutOK.ForeColor = [System.Drawing.Color]::White
$btnAboutOK.FlatStyle = "Flat"
$btnAboutOK.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$btnAboutOK.Add_Click({ $aboutForm.Close() })
$aboutForm.Controls.AddRange(@($picLogo, $lblTitle, $lblAbout, $linkGit, $linkcoffee, $btnAboutOK))
$aboutForm.CancelButton = $btnAboutOK
try {
[void]$aboutForm.ShowDialog($global:form)
} finally {
if ($null -ne $picLogo.Image) { $picLogo.Image.Dispose() }
$aboutForm.Dispose()
foreach ($f in $aboutFonts) {
if ($null -ne $f) { $f.Dispose() }
}
}
})
$btnExportProfile = New-Object System.Windows.Forms.Button
$btnExportProfile.Text = "[ Export Profile ]"
$btnExportProfile.UseMnemonic = $false
$btnExportProfile.Location = New-Object System.Drawing.Point(150, 724)
$btnExportProfile.Size = New-Object System.Drawing.Size(130, 28)
$btnExportProfile.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
$btnExportProfile.ForeColor = [System.Drawing.Color]::White
$btnExportProfile.FlatStyle = "Flat"
$btnExportProfile.Anchor = 'Bottom, Left'
$btnExportProfile.AccessibleName = "FooterButton"
$btnExportProfile.Font = Get-UltixFittedFont -Control $btnExportProfile -Role "FooterButton"
$btnExportProfile.Add_MouseEnter({ Show-Description "Exports your active Registry tweaks, Start Menu layout, DNS/DoH profile, Quantum Scheduler, Power & Display settings, USB Guard, SRP locks, Services, and Hardware locks into a portable JSON snapshot." })
$btnExportProfile.Add_MouseLeave({ Restore-Log })
$btnExportProfile.Add_Click({ Export-WinUltixProfile -ControlsToDisable @($btnExportProfile, $btnImportProfile, $global:tabControl) })
$btnImportProfile = New-Object System.Windows.Forms.Button
$btnImportProfile.Text = "[ Import Profile ]"
$btnImportProfile.UseMnemonic = $false
$btnImportProfile.Location = New-Object System.Drawing.Point(290, 724)
$btnImportProfile.Size = New-Object System.Drawing.Size(130, 28)
$btnImportProfile.BackColor = [System.Drawing.Color]::FromArgb(255, 135, 50, 50)
$btnImportProfile.ForeColor = [System.Drawing.Color]::White
$btnImportProfile.FlatStyle = "Flat"
$btnImportProfile.Anchor = 'Bottom, Left'
$btnImportProfile.AccessibleName = "FooterButton"
$btnImportProfile.Font = Get-UltixFittedFont -Control $btnImportProfile -Role "FooterButton"
$btnImportProfile.Add_MouseEnter({ Show-Description "Imports and enforces a previously saved WinUltix JSON configuration snapshot on this machine." })
$btnImportProfile.Add_MouseLeave({ Restore-Log })
$btnImportProfile.Add_Click({ Import-WinUltixProfile -ControlsToDisable @($btnExportProfile, $btnImportProfile, $global:tabControl) })
$logCtxMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miLogCopy = $logCtxMenu.Items.Add("Copy Selected Text   [Ctrl+C]")
$miLogCopy.Add_Click({
if ($global:infoBox.SelectionLength -gt 0) {
try { $global:infoBox.Copy() } catch { }
}
})
$miLogSelAll = $logCtxMenu.Items.Add("Select All   [Ctrl+A]")
$miLogSelAll.Add_Click({ $global:infoBox.SelectAll() })
[void]$logCtxMenu.Items.Add("-")
$miLogExport = $logCtxMenu.Items.Add("Export Log to Desktop")
$miLogExport.Add_Click({ $btnExportLog.PerformClick() }.GetNewClosure())
$miLogClear = $logCtxMenu.Items.Add("Clear Log")
$miLogClear.Add_Click({ $btnClearLog.PerformClick() }.GetNewClosure())
$logCtxMenu.Add_Opening({
param($src, $e)
$miLogCopy.Enabled   = ($global:infoBox.SelectionLength -gt 0)
$miLogSelAll.Enabled = ($global:infoBox.TextLength -gt 0)
$miLogExport.Enabled = ($global:infoBox.TextLength -gt 0)
}.GetNewClosure())
$global:infoBox.ContextMenuStrip = $logCtxMenu
$global:form.Controls.AddRange(@(
$global:btnExpertConsole, $global:btnFontDec, $global:btnFontInc, $btnClearLog, $btnExportLog, $global:progBar,
$btnCredits, $btnExportProfile, $btnImportProfile,
$global:descBox, $global:tabControl, $global:infoBox
))
foreach ($tab in $global:tabControl.TabPages) {
foreach ($ctrl in $tab.Controls) {
if ($ctrl -is [System.Windows.Forms.Button]) {
$ctrl.Add_MouseLeave({ Restore-Log })
} elseif ($ctrl -is [System.Windows.Forms.Label]) {
$ctrl.UseMnemonic = $false
if ($ctrl.ForeColor -eq [System.Drawing.Color]::DarkGray -and $ctrl.Font.Bold) {
$ctrl.AccessibleName = "SectionHeader"
$ctrl.Font = Get-UltixFont -Role "SectionHeader"
}
}
}
}
$global:form.Add_Shown({
try {
$ev = [System.Threading.EventWaitHandle]::OpenExisting("Local\WinUltix_Splash_Close")
[void]$ev.Set()
$ev.Dispose()
} catch { }
$this.Activate()
})
Update-DNSLabel
try {
[void]$global:form.ShowDialog()
} finally {
if ($null -ne $global:UltixActiveTasks) {
foreach ($task in @($global:UltixActiveTasks)) {
try { if ($null -ne $task.Timer) { $task.Timer.Stop(); $task.Timer.Dispose() } } catch { }
try { if ($null -ne $task.PS) { $task.PS.Stop(); $task.PS.Dispose() } } catch { }
try { if ($null -ne $task.Runspace) { $task.Runspace.Close(); $task.Runspace.Dispose() } } catch { }
}
$global:UltixActiveTasks.Clear()
}
try { [WinUltix.ExpertConsole]::Shutdown() } catch { }
if ($null -ne $logCtxMenu) { $logCtxMenu.Dispose() }
$global:form.Dispose()
if ($null -ne $fntDescBox) { try { $fntDescBox.Dispose() } catch { } }
if ($null -ne $fntInfoBox) { try { $fntInfoBox.Dispose() } catch { } }
if ($null -ne $global:UltixFontCache) {
foreach ($fObj in $global:UltixFontCache.Values) {
if ($null -ne $fObj) { try { $fObj.Dispose() } catch { } }
}
$global:UltixFontCache.Clear()
}
if ($null -ne $global:UltixHighResLogo) {
$global:UltixHighResLogo.Dispose()
$global:UltixHighResLogo = $null
}
if ($null -ne $global:UltixAppIcon) {
$global:UltixAppIcon.Dispose()
$global:UltixAppIcon = $null
}
}
