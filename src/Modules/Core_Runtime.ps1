# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# CORE_RUNTIME.PS1 - NATIVE C# P/INVOKE & SHELL INTEROP
# Single-pass C# Add-Type runtime (DWM, DPI, Shell, SCM Privileges, COM AppActivator, SMBIOS, CPU Topology, NtDll Timer/DPC, Kernel ETW, CfgMgr32 PnpTree, USB IOCTL, Dark WinForms controls & STA ExpertConsole) + icon/DWM helpers.
# ==========================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.ServiceProcess

# ------------------------------------------
# 1. UNIFIED WIN32 / NTDLL / KERNEL32 / CFGMGR32 P/INVOKE RUNTIME
# ------------------------------------------
if (-not ([System.Management.Automation.PSTypeName]'WinUltix.NativeMethods').Type) {
    $compileErrors = $null
    try {
        Add-Type -ReferencedAssemblies @("System.Windows.Forms", "System.Drawing") -ErrorVariable compileErrors -ErrorAction Continue -TypeDefinition @"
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

            private static bool TryOpenServiceWithEscalation(
                string serviceName, uint access,
                out IntPtr hScm, out IntPtr hSvc, out int lastError) {
                hScm = IntPtr.Zero;
                hSvc = IntPtr.Zero;
                lastError = 0;

                hScm = OpenSCManagerW(null, null, SC_MANAGER_CONNECT);
                if (hScm == IntPtr.Zero) {
                    lastError = Marshal.GetLastWin32Error();
                    return false;
                }

                hSvc = OpenServiceW(hScm, serviceName, access);
                if (hSvc == IntPtr.Zero) {
                    lastError = Marshal.GetLastWin32Error();
                    if (GrantAdminServiceAccess(hScm, serviceName)) {
                        hSvc = OpenServiceW(hScm, serviceName, access);
                        if (hSvc == IntPtr.Zero) {
                            lastError = Marshal.GetLastWin32Error();
                        }
                    }
                }

                if (hSvc == IntPtr.Zero) {
                    CloseServiceHandle(hScm);
                    hScm = IntPtr.Zero;
                    return false;
                }

                lastError = 0;
                return true;
            }

            public static bool SetServiceConfigLive(string serviceName, int startType, bool startNow) {
                if (string.IsNullOrWhiteSpace(serviceName)) return false;
                bool changeConfig = (startType >= 0 && startType <= 4);
                uint access = (changeConfig ? SERVICE_CHANGE_CONFIG : 0U) | (startNow ? SERVICE_START : 0U);
                if (access == 0U) return false;

                IntPtr hScm, hSvc;
                int openErr;
                if (!TryOpenServiceWithEscalation(serviceName, access, out hScm, out hSvc, out openErr)) {
                    return false;
                }

                try {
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
                    CloseServiceHandle(hSvc);
                    CloseServiceHandle(hScm);
                }
            }

            public static bool StopServiceLive(string serviceName) {
                if (string.IsNullOrWhiteSpace(serviceName)) return false;

                IntPtr hScm, hSvc;
                int openErr;
                if (!TryOpenServiceWithEscalation(serviceName, SERVICE_STOP, out hScm, out hSvc, out openErr)) {
                    return false;
                }

                try {
                    SERVICE_STATUS status;
                    return ControlService(hSvc, SERVICE_CONTROL_STOP, out status);
                } finally {
                    CloseServiceHandle(hSvc);
                    CloseServiceHandle(hScm);
                }
            }

            public static int DeleteServiceLive(string serviceName) {
                if (string.IsNullOrWhiteSpace(serviceName)) return 87;

                IntPtr hScm, hSvc;
                int openErr;
                if (!TryOpenServiceWithEscalation(serviceName, DELETE, out hScm, out hSvc, out openErr)) {
                    return openErr;
                }

                try {
                    if (DeleteService(hSvc)) return 0;
                    return Marshal.GetLastWin32Error();
                } finally {
                    CloseServiceHandle(hSvc);
                    CloseServiceHandle(hScm);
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

            public static int SetTimerResolution(uint desired100Ns, bool enable) {
                uint cur = 0;
                return NtSetTimerResolution(desired100Ns, enable, out cur);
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
            internal static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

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
            internal struct DEVPROPKEY {
                public Guid fmtid;
                public uint pid;
            }

            [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
            internal static extern int CM_Get_DevNode_PropertyW(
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
            private static readonly PnpTree.DEVPROPKEY KEY_BUS_REPORTED_DESC = new PnpTree.DEVPROPKEY {
                fmtid = new Guid("540b947e-8b40-45bc-a8a2-6a0b894cbda2"),
                pid = 4
            };

            public static string GetBusReportedDesc(string instanceId) {
                uint devInst;
                if (PnpTree.CM_Locate_DevNodeW(out devInst, instanceId, 0) != 0) return "";

                PnpTree.DEVPROPKEY propKey = KEY_BUS_REPORTED_DESC;
                uint propType = 0;
                uint bufSize = 512;
                IntPtr buf = Marshal.AllocHGlobal((int)bufSize);
                try {
                    int cr = PnpTree.CM_Get_DevNode_PropertyW(devInst, ref propKey, out propType, buf, ref bufSize, 0);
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
                Icon newIcon = null;
                if (icon != null) {
                    try { newIcon = (Icon)icon.Clone(); } catch { newIcon = null; }
                }

                lock (_lifecycleLock) {
                    Icon oldIcon = _ownedIcon;
                    _ownedIcon = newIcon;
                    Form targetForm = _form;

                    if (targetForm != null && !targetForm.IsDisposed && targetForm.IsHandleCreated) {
                        try {
                            targetForm.BeginInvoke((Action)delegate() {
                                try {
                                    if (!targetForm.IsDisposed) {
                                        targetForm.Icon = newIcon;
                                    }
                                } catch { } finally {
                                    if (oldIcon != null && !object.ReferenceEquals(oldIcon, newIcon)) {
                                        try { oldIcon.Dispose(); } catch { }
                                    }
                                }
                            });
                            return;
                        } catch { }
                    }

                    if (oldIcon != null && !object.ReferenceEquals(oldIcon, newIcon)) {
                        try { oldIcon.Dispose(); } catch { }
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
                object readyLock = new object();
                bool isReady = false;
                Action signalReady = delegate() {
                    lock (readyLock) {
                        if (!isReady) {
                            isReady = true;
                            Monitor.PulseAll(readyLock);
                        }
                    }
                };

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
                        signalReady();

                        Application.Run(f);
                    } catch {
                        signalReady();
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

                lock (readyLock) {
                    int startTick = Environment.TickCount;
                    while (!isReady) {
                        int elapsed = unchecked(Environment.TickCount - startTick);
                        int remaining = 3000 - elapsed;
                        if (remaining <= 0) break;
                        Monitor.Wait(readyLock, remaining);
                    }
                }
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
"@
        if (-not ([System.Management.Automation.PSTypeName]'WinUltix.NativeMethods').Type) {
            throw "WinUltix.NativeMethods type was not loaded after Add-Type."
        }
    } catch {
        $diagLines = [System.Collections.Generic.List[string]]::new()
        if ($null -ne $compileErrors) {
            foreach ($ce in @($compileErrors)) {
                $msg = if ($null -ne $ce) { $ce.ToString() } else { "" }
                if (-not [string]::IsNullOrWhiteSpace($msg) -and -not $diagLines.Contains($msg)) {
                    [void]$diagLines.Add($msg)
                }
            }
        }
        $ex = $_.Exception
        while ($null -ne $ex) {
            if (-not [string]::IsNullOrWhiteSpace($ex.Message) -and -not $diagLines.Contains($ex.Message)) {
                [void]$diagLines.Add($ex.Message)
            }
            $ex = $ex.InnerException
        }
        $diagText = ($diagLines -join [Environment]::NewLine)
        throw "WinUltix C# runtime compilation failed (Core_Runtime.ps1):`n$diagText"
    }
}

# ------------------------------------------
# 2. ICON EXTRACTION, DWM DARK TITLE BAR & DOUBLE BUFFERING
# ------------------------------------------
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
            # Check for PNG signature (89 50 4E 47) inside the largest .ico frame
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
        # 1. Compiled Standalone .EXE Mode: Check WINULTIX_HOST_EXE passed by C# wrapper or own process PE header
        $hostExe = $null
        if (-not [string]::IsNullOrWhiteSpace($env:WINULTIX_HOST_EXE) -and (Test-Path -LiteralPath $env:WINULTIX_HOST_EXE)) {
            $hostExe = $env:WINULTIX_HOST_EXE
        } else {
            $curProc = $null
            try {
                $curProc = [System.Diagnostics.Process]::GetCurrentProcess()
                $hostExe = $curProc.MainModule.FileName
            } finally {
                if ($null -ne $curProc) { $curProc.Dispose() }
            }
        }

        if ($hostExe -and $hostExe -notmatch '(?i)(powershell|pwsh|ise)\.exe$' -and (Test-Path -LiteralPath $hostExe)) {
            $global:UltixAppIcon     = [System.Drawing.Icon]::ExtractAssociatedIcon($hostExe)
            $global:UltixHighResLogo = [WinUltix.NativeMethods]::ExtractHighResExeIcon($hostExe, 256)
            if ($null -eq $global:UltixHighResLogo) {
                $global:UltixHighResLogo = [WinUltix.NativeMethods]::ExtractHighResExeIcon($hostExe, 64)
            }
            if ($null -ne $global:UltixAppIcon) { return }
        }

        # 2. Local Script Mode (src\ or build\): Resolve single root X:\assets\WinUltix.ico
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

        # 3. Memory-Only 'irm | iex' Mode: Validate cache & download into RAM buffer before writing to disk
        if ([string]::IsNullOrWhiteSpace($resolvedIco)) {
            $cacheDir = Join-Path $env:LOCALAPPDATA "WinUltix"
            $cacheIco = Join-Path $cacheDir "WinUltix.ico"

            # Purge poisoned 0-byte / corrupted cache file left by previous failed DownloadFile call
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
                            # Verify valid Win32 ICONDIR magic header (00 00 01 00) and size > 1 KB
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
