using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace OpenMediaPlayer;

internal record StorageDriveEntry(string RootPath, string Label, DriveType Kind, long TotalBytes, long FreeBytes, bool Ready);

internal record MtpDeviceInfo(string DeviceId, string FriendlyName, string Manufacturer);

internal record MtpObjectInfo(string ObjectId, string Name, bool IsFolder, long SizeBytes);

internal static class MtpUri
{
    public const string Scheme = "mtp://";

    public static bool IsMtp(string? location) =>
        !string.IsNullOrEmpty(location) && location.StartsWith(Scheme, StringComparison.OrdinalIgnoreCase);

    public static string Build(string deviceId, string objectId, string fileName)
    {
        string d = Convert.ToBase64String(Encoding.UTF8.GetBytes(deviceId)).Replace('+', '-').Replace('/', '_').TrimEnd('=');
        string o = Convert.ToBase64String(Encoding.UTF8.GetBytes(objectId)).Replace('+', '-').Replace('/', '_').TrimEnd('=');
        string f = Uri.EscapeDataString(string.IsNullOrWhiteSpace(fileName) ? "media" : fileName);
        return $"{Scheme}{d}/{o}/{f}";
    }

    public static bool TryParse(string location, out string deviceId, out string objectId, out string fileName)
    {
        deviceId = ""; objectId = ""; fileName = "";
        if (!IsMtp(location)) return false;
        string body = location[Scheme.Length..];
        var parts = body.Split('/', 3);
        if (parts.Length != 3 || parts[0].Length == 0 || parts[1].Length == 0) return false;
        try
        {
            deviceId = Encoding.UTF8.GetString(FromBase64Url(parts[0]));
            objectId = Encoding.UTF8.GetString(FromBase64Url(parts[1]));
            fileName = Uri.UnescapeDataString(parts[2]);
            return deviceId.Length > 0 && objectId.Length > 0;
        }
        catch { return false; }
    }

    public static string SafeFileName(string name)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var cleaned = string.Concat(name.Select(c => invalid.Contains(c) || c == '/' || c == '\\' ? '_' : c)).Trim();
        return cleaned.Length == 0 ? "media" : cleaned;
    }

    private static byte[] FromBase64Url(string s)
    {
        string padded = s.Replace('-', '+').Replace('_', '/');
        int mod = padded.Length % 4;
        if (mod == 2) padded += "==";
        else if (mod == 3) padded += "=";
        else if (mod == 1) throw new FormatException("Invalid base64url");
        return Convert.FromBase64String(padded);
    }
}

internal static class LanShareHelper
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NETRESOURCE
    {
        public int dwScope;
        public int dwType;
        public int dwDisplayType;
        public int dwUsage;
        public string? lpLocalName;
        public string? lpRemoteName;
        public string? lpComment;
        public string? lpProvider;
    }

    [DllImport("mpr.dll", CharSet = CharSet.Unicode)]
    private static extern int WNetAddConnection2(ref NETRESOURCE lpNetResource, string? lpPassword, string? lpUsername, int dwFlags);

    private const int RESOURCETYPE_DISK = 1;

    public static bool IsUncPath(string? path) =>
        !string.IsNullOrWhiteSpace(path) && path.TrimStart().StartsWith(@"\\", StringComparison.Ordinal);

    public static bool TryNormalizeUnc(string? input, out string normalized)
    {
        normalized = "";
        if (string.IsNullOrWhiteSpace(input)) return false;
        string s = input.Trim().Replace('/', '\\');
        if (!s.StartsWith(@"\\", StringComparison.Ordinal)) return false;
        string rest = s[2..].TrimEnd('\\');
        var segments = rest.Split('\\', StringSplitOptions.RemoveEmptyEntries);
        if (segments.Length < 2) return false;
        foreach (var seg in segments)
        {
            if (seg == "." || seg == ".." || seg.IndexOfAny(new[] { ':', '*', '?', '"', '<', '>', '|' }) >= 0)
                return false;
        }
        normalized = @"\\" + string.Join(@"\", segments);
        return true;
    }

    public static string ShareRoot(string uncPath)
    {
        if (!TryNormalizeUnc(uncPath, out var norm)) return uncPath;
        var segs = norm[2..].Split('\\', StringSplitOptions.RemoveEmptyEntries);
        return segs.Length >= 2 ? @"\\" + segs[0] + @"\" + segs[1] : norm;
    }

    public static (bool Ok, string Message) ConnectShare(string uncPath, string? username, string? password)
    {
        if (!OperatingSystem.IsWindows()) return (false, "SMB connections require Windows.");
        if (!TryNormalizeUnc(uncPath, out var norm)) return (false, "Invalid UNC path. Expected \\\\server\\share.");
        var nr = new NETRESOURCE { dwType = RESOURCETYPE_DISK, lpRemoteName = ShareRoot(norm) };
        string? user = string.IsNullOrWhiteSpace(username) ? null : username.Trim();
        string? pass = string.IsNullOrEmpty(password) ? null : password;
        int err = WNetAddConnection2(ref nr, pass, user, 0);
        // 0 = OK, 1219 = multiple connections to server already open, 85 = already assigned
        if (err is 0 or 1219 or 85) return (true, "");
        return err switch
        {
            5 or 86 or 1326 => (false, "Authentication failed (check username/password)."),
            53 or 67 or 1203 => (false, "Network share not found or unreachable."),
            1231 => (false, "Network location cannot be reached."),
            _ => (false, $"SMB connection failed (Win32 error {err}).")
        };
    }

    public static async Task<bool> IsDirectoryReachableAsync(string path, int timeoutMs = 3500, CancellationToken ct = default)
    {
        try
        {
            var probe = Task.Run(() =>
            {
                try { return Directory.Exists(path); }
                catch { return false; }
            });
            var completed = await Task.WhenAny(probe, Task.Delay(timeoutMs, ct));
            return completed == probe && probe.Result;
        }
        catch { return false; }
    }

    public static bool IsRemovableOrNetworkPath(string path)
    {
        if (IsUncPath(path)) return true;
        try
        {
            var root = Path.GetPathRoot(path);
            if (string.IsNullOrEmpty(root)) return false;
            var di = new DriveInfo(root);
            return di.DriveType is DriveType.Removable or DriveType.Network or DriveType.CDRom;
        }
        catch { return false; }
    }

    public static List<StorageDriveEntry> ListStorageDrives()
    {
        var result = new List<StorageDriveEntry>();
        try
        {
            foreach (var d in DriveInfo.GetDrives())
            {
                try
                {
                    if (d.DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.Network)) continue;
                    bool ready = d.IsReady;
                    string vol = ready ? (d.VolumeLabel ?? "") : "";
                    long total = ready ? d.TotalSize : 0;
                    long free = ready ? d.AvailableFreeSpace : 0;
                    string kindTag = d.DriveType switch
                    {
                        DriveType.Removable => "USB / Removable",
                        DriveType.Network => "Network Drive",
                        _ => "Local Disk"
                    };
                    string label = string.IsNullOrWhiteSpace(vol)
                        ? $"{d.Name.TrimEnd('\\')} ({kindTag})"
                        : $"{vol} ({d.Name.TrimEnd('\\')}) · {kindTag}";
                    result.Add(new StorageDriveEntry(d.Name, label, d.DriveType, total, free, ready));
                }
                catch { }
            }
        }
        catch { }
        return result.OrderBy(x => x.Kind == DriveType.Removable ? 0 : x.Kind == DriveType.Network ? 1 : 2).ThenBy(x => x.RootPath, StringComparer.OrdinalIgnoreCase).ToList();
    }
}

/// <summary>
/// Bounded read-only LRU disk cache for MTP media files so libVLC and WPF decode
/// stream smoothly without modifying or deleting anything on the phone/camera.
/// </summary>
internal sealed class MtpMediaCache
{
    public const long DefaultMaxBytes = 512L * 1024 * 1024;
    private readonly string cacheDir;
    private readonly long maxBytes;
    private readonly object gate = new();

    public MtpMediaCache(string? customDirectory = null, long maxBytes = DefaultMaxBytes)
    {
        this.maxBytes = Math.Max(16 * 1024 * 1024, maxBytes);
        cacheDir = customDirectory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenMediaPlayer", "mtp-cache");
    }

    public string CachePathFor(string mtpLocation, string fileName)
    {
        string hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(mtpLocation))).ToLowerInvariant()[..24];
        string ext = Path.GetExtension(MtpUri.SafeFileName(fileName));
        if (ext.Length > 10) ext = "";
        return Path.Combine(cacheDir, hash + ext);
    }

    public string? TryGetCached(string mtpLocation, string fileName)
    {
        string path = CachePathFor(mtpLocation, fileName);
        if (!File.Exists(path)) return null;
        try { File.SetLastWriteTimeUtc(path, DateTime.UtcNow); } catch { }
        return path;
    }

    public string StoreStream(string mtpLocation, string fileName, Stream source, Action<long>? onBytesCopied = null, CancellationToken ct = default)
    {
        Directory.CreateDirectory(cacheDir);
        string dest = CachePathFor(mtpLocation, fileName);
        string tmp = dest + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var fs = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536))
            {
                var buf = new byte[65536];
                long copied = 0;
                int n;
                while ((n = source.Read(buf, 0, buf.Length)) > 0)
                {
                    ct.ThrowIfCancellationRequested();
                    fs.Write(buf, 0, n);
                    copied += n;
                    onBytesCopied?.Invoke(copied);
                }
            }
            lock (gate)
            {
                File.Move(tmp, dest, true);
                PruneLocked(dest);
            }
            return dest;
        }
        catch
        {
            try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            throw;
        }
    }

    public void Prune()
    {
        lock (gate) PruneLocked(null);
    }

    private void PruneLocked(string? protectPath)
    {
        if (!Directory.Exists(cacheDir)) return;
        try
        {
            var files = new DirectoryInfo(cacheDir).GetFiles()
                .Where(f => !f.Name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(f => f.LastWriteTimeUtc)
                .ToList();
            long total = 0;
            foreach (var f in files)
            {
                if (protectPath != null && f.FullName.Equals(protectPath, StringComparison.OrdinalIgnoreCase))
                {
                    total += f.Length;
                    continue;
                }
                if (total + f.Length > maxBytes)
                {
                    try { f.Delete(); } catch { }
                }
                else
                {
                    total += f.Length;
                }
            }
        }
        catch { }
    }
}

/// <summary>
/// Minimal zero-dependency COM interop for Windows Portable Devices (WPD / MTP).
/// Read-only enumeration and streaming for phones (e.g. Android MTP) & cameras.
/// </summary>
internal static class WpdMtpService
{
    public const string DeviceRootObjectId = "DEVICE";

    private static readonly Guid ClsidPortableDeviceManager = new("0af10cec-2ecd-4b92-9581-34f6ae0637f3");
    private static readonly Guid ClsidPortableDevice = new("728a21c5-3d9e-48d7-9810-864848f0f404");
    private static readonly Guid ClsidPortableDeviceValues = new("0c15d503-d017-47ce-9016-7b3f978721cc");
    private static readonly Guid ClsidPortableDeviceKeyCollection = new("de2d022d-2480-43be-97f0-d1fa2cf98f4f");

    private static readonly Guid WpdContentTypeFolder = new("27e2e392-a111-48e0-ab0c-e17705a05f85");
    private static readonly Guid WpdContentTypeFunctionalObject = new("99ed0160-17ff-4c44-9d98-1d7a6f941921");

    private static readonly PROPERTYKEY WpdObjectName = new(new Guid("EF6B490D-5CD8-437A-AFFC-DA8B60EE4A3C"), 4);
    private static readonly PROPERTYKEY WpdObjectOriginalFileName = new(new Guid("EF6B490D-5CD8-437A-AFFC-DA8B60EE4A3C"), 12);
    private static readonly PROPERTYKEY WpdObjectContentType = new(new Guid("EF6B490D-5CD8-437A-AFFC-DA8B60EE4A3C"), 7);
    private static readonly PROPERTYKEY WpdObjectSize = new(new Guid("EF6B490D-5CD8-437A-AFFC-DA8B60EE4A3C"), 11);
    private static readonly PROPERTYKEY WpdResourceDefault = new(new Guid("E81E79BE-34F0-41BF-B53F-F1A06AE87842"), 0);
    private static readonly PROPERTYKEY WpdClientName = new(new Guid("204D9F0C-2292-4080-9F42-40664E70F859"), 2);
    private static readonly PROPERTYKEY WpdClientMajorVersion = new(new Guid("204D9F0C-2292-4080-9F42-40664E70F859"), 3);
    private static readonly PROPERTYKEY WpdClientMinorVersion = new(new Guid("204D9F0C-2292-4080-9F42-40664E70F859"), 4);
    private static readonly PROPERTYKEY WpdClientRevision = new(new Guid("204D9F0C-2292-4080-9F42-40664E70F859"), 5);
    private static readonly PROPERTYKEY WpdClientDesiredAccess = new(new Guid("204D9F0C-2292-4080-9F42-40664E70F859"), 9);

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct PROPERTYKEY
    {
        public Guid fmtid;
        public uint pid;
        public PROPERTYKEY(Guid fmtid, uint pid) { this.fmtid = fmtid; this.pid = pid; }
    }

    [ComImport, Guid("a1567595-4c2f-4574-a6fa-ecef917b9a40"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceManager
    {
        [PreserveSig] int GetDevices([In, Out, MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[]? pPnPDeviceIDs, ref uint pcPnPDeviceIDs);
        [PreserveSig] int RefreshDeviceList();
        [PreserveSig] int GetDeviceFriendlyName([MarshalAs(UnmanagedType.LPWStr)] string pszPnPDeviceID, [Out, MarshalAs(UnmanagedType.LPArray)] char[]? pDeviceFriendlyName, ref uint pcchDeviceFriendlyName);
        [PreserveSig] int GetDeviceDescription([MarshalAs(UnmanagedType.LPWStr)] string pszPnPDeviceID, [Out, MarshalAs(UnmanagedType.LPArray)] char[]? pDeviceDescription, ref uint pcchDeviceDescription);
        [PreserveSig] int GetDeviceManufacturer([MarshalAs(UnmanagedType.LPWStr)] string pszPnPDeviceID, [Out, MarshalAs(UnmanagedType.LPArray)] char[]? pDeviceManufacturer, ref uint pcchDeviceManufacturer);
    }

    [ComImport, Guid("625e2df8-6392-4cf0-9ad1-3cfa5f17775c"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDevice
    {
        [PreserveSig] int Open([MarshalAs(UnmanagedType.LPWStr)] string pszPnPDeviceID, IPortableDeviceValues pClientInfo);
        [PreserveSig] int SendCommand(uint dwFlags, IPortableDeviceValues pParameters, out IPortableDeviceValues ppResults);
        [PreserveSig] int Content(out IPortableDeviceContent ppContent);
        [PreserveSig] int Capabilities(out IntPtr ppCapabilities);
        [PreserveSig] int Cancel();
        [PreserveSig] int Close();
    }

    [ComImport, Guid("6a96ed84-7c73-4480-9938-bf5af477d426"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceContent
    {
        [PreserveSig] int EnumObjects(uint dwFlags, [MarshalAs(UnmanagedType.LPWStr)] string pszParentObjectID, IPortableDeviceValues? pFilter, out IEnumPortableDeviceObjectIDs ppEnum);
        [PreserveSig] int Properties(out IPortableDeviceProperties ppProperties);
        [PreserveSig] int Transfer(out IPortableDeviceResources ppResources);
    }

    [ComImport, Guid("10ece955-cf41-4728-bfa0-41eedf1bbf19"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IEnumPortableDeviceObjectIDs
    {
        [PreserveSig] int Next(uint cObjects, [Out, MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] pObjIDs, out uint pcFetched);
        [PreserveSig] int Skip(uint cObjects);
        [PreserveSig] int Reset();
        [PreserveSig] int Clone(out IEnumPortableDeviceObjectIDs ppEnum);
        [PreserveSig] int Cancel();
    }

    [ComImport, Guid("7f6d695c-03df-4439-a809-59266beee3a6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceProperties
    {
        [PreserveSig] int GetSupportedProperties([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, out IPortableDeviceKeyCollection ppKeys);
        [PreserveSig] int GetPropertyAttributes([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, ref PROPERTYKEY key, out IPortableDeviceValues ppAttributes);
        [PreserveSig] int GetValues([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, IPortableDeviceKeyCollection? pKeys, out IPortableDeviceValues ppValues);
    }

    [ComImport, Guid("fd8878ac-d841-4d17-891c-e6829cdb6934"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceResources
    {
        [PreserveSig] int GetSupportedResources([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, out IPortableDeviceKeyCollection ppKeys);
        [PreserveSig] int GetResourceAttributes([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, ref PROPERTYKEY key, out IPortableDeviceValues ppResourceAttributes);
        [PreserveSig] int GetStream([MarshalAs(UnmanagedType.LPWStr)] string pszObjectID, ref PROPERTYKEY key, uint dwMode, ref uint pdwOptimalBufferSize, out IStream ppStream);
    }

    [ComImport, Guid("dada2357-e0ad-492e-98db-dd61c53ba353"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceKeyCollection
    {
        [PreserveSig] int GetCount(out uint pcElems);
        [PreserveSig] int GetAt(uint dwIndex, out PROPERTYKEY pKey);
        [PreserveSig] int Add(ref PROPERTYKEY key);
        [PreserveSig] int Clear();
        [PreserveSig] int RemoveAt(uint dwIndex);
    }

    [ComImport, Guid("6848f6f2-3155-4f86-b6f5-263eeeab3143"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IPortableDeviceValues
    {
        [PreserveSig] int GetCount(out uint pcelt);
        [PreserveSig] int GetAt(uint index, out PROPERTYKEY pKey, IntPtr pValue);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, IntPtr pValue);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, IntPtr pValue);
        [PreserveSig] int SetStringValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.LPWStr)] string Value);
        [PreserveSig] int GetStringValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.LPWStr)] out string pValue);
        [PreserveSig] int SetUnsignedIntegerValue(ref PROPERTYKEY key, uint Value);
        [PreserveSig] int GetUnsignedIntegerValue(ref PROPERTYKEY key, out uint pValue);
        [PreserveSig] int SetSignedIntegerValue(ref PROPERTYKEY key, int Value);
        [PreserveSig] int GetSignedIntegerValue(ref PROPERTYKEY key, out int pValue);
        [PreserveSig] int SetUnsignedLargeIntegerValue(ref PROPERTYKEY key, ulong Value);
        [PreserveSig] int GetUnsignedLargeIntegerValue(ref PROPERTYKEY key, out ulong pValue);
        [PreserveSig] int SetSignedLargeIntegerValue(ref PROPERTYKEY key, long Value);
        [PreserveSig] int GetSignedLargeIntegerValue(ref PROPERTYKEY key, out long pValue);
        [PreserveSig] int SetFloatValue(ref PROPERTYKEY key, float Value);
        [PreserveSig] int GetFloatValue(ref PROPERTYKEY key, out float pValue);
        [PreserveSig] int SetErrorValue(ref PROPERTYKEY key, int Value);
        [PreserveSig] int GetErrorValue(ref PROPERTYKEY key, out int pValue);
        [PreserveSig] int SetKeyValue(ref PROPERTYKEY key, ref PROPERTYKEY Value);
        [PreserveSig] int GetKeyValue(ref PROPERTYKEY key, out PROPERTYKEY pValue);
        [PreserveSig] int SetBoolValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.Bool)] bool Value);
        [PreserveSig] int GetBoolValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.Bool)] out bool pValue);
        [PreserveSig] int SetIUnknownValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.IUnknown)] object pValue);
        [PreserveSig] int GetIUnknownValue(ref PROPERTYKEY key, [MarshalAs(UnmanagedType.IUnknown)] out object ppValue);
        [PreserveSig] int SetGuidValue(ref PROPERTYKEY key, ref Guid Value);
        [PreserveSig] int GetGuidValue(ref PROPERTYKEY key, out Guid pValue);
    }

    private static T? CreateCom<T>(Guid clsid) where T : class
    {
        var type = Type.GetTypeFromCLSID(clsid, false);
        return type == null ? null : Activator.CreateInstance(type) as T;
    }

    private static IPortableDeviceValues? CreateClientInfo()
    {
        var values = CreateCom<IPortableDeviceValues>(ClsidPortableDeviceValues);
        if (values == null) return null;
        var kName = WpdClientName; values.SetStringValue(ref kName, "Open Media Player");
        var kMaj = WpdClientMajorVersion; values.SetUnsignedIntegerValue(ref kMaj, 1);
        var kMin = WpdClientMinorVersion; values.SetUnsignedIntegerValue(ref kMin, 0);
        var kRev = WpdClientRevision; values.SetUnsignedIntegerValue(ref kRev, 0);
        // GENERIC_READ = 0x80000000 (strictly read-only access to the device)
        var kAcc = WpdClientDesiredAccess; values.SetUnsignedIntegerValue(ref kAcc, 0x80000000u);
        return values;
    }

    public static List<MtpDeviceInfo> ListDevices()
    {
        var list = new List<MtpDeviceInfo>();
        if (!OperatingSystem.IsWindows()) return list;
        IPortableDeviceManager? mgr = null;
        try
        {
            mgr = CreateCom<IPortableDeviceManager>(ClsidPortableDeviceManager);
            if (mgr == null) return list;
            mgr.RefreshDeviceList();
            uint count = 0;
            mgr.GetDevices(null, ref count);
            if (count == 0) return list;
            var ids = new string[count];
            if (mgr.GetDevices(ids, ref count) != 0) return list;
            for (int i = 0; i < count; i++)
            {
                string id = ids[i];
                if (string.IsNullOrEmpty(id)) continue;
                string name = ReadManagerString(mgr, id, friendly: true);
                if (string.IsNullOrWhiteSpace(name)) name = ReadManagerString(mgr, id, friendly: false);
                if (string.IsNullOrWhiteSpace(name)) name = "Portable Device";
                string mfg = ReadManufacturer(mgr, id);
                list.Add(new MtpDeviceInfo(id, name, mfg));
            }
        }
        catch { }
        finally { if (mgr != null) try { Marshal.FinalReleaseComObject(mgr); } catch { } }
        return list;
    }

    private static string ReadManagerString(IPortableDeviceManager mgr, string id, bool friendly)
    {
        uint len = 0;
        int hr = friendly ? mgr.GetDeviceFriendlyName(id, null, ref len) : mgr.GetDeviceDescription(id, null, ref len);
        if (hr != 0 || len == 0) return "";
        var buf = new char[len];
        hr = friendly ? mgr.GetDeviceFriendlyName(id, buf, ref len) : mgr.GetDeviceDescription(id, buf, ref len);
        return hr == 0 ? new string(buf, 0, Math.Max(0, (int)len - 1)).TrimEnd('\0') : "";
    }

    private static string ReadManufacturer(IPortableDeviceManager mgr, string id)
    {
        uint len = 0;
        if (mgr.GetDeviceManufacturer(id, null, ref len) != 0 || len == 0) return "";
        var buf = new char[len];
        return mgr.GetDeviceManufacturer(id, buf, ref len) == 0 ? new string(buf, 0, Math.Max(0, (int)len - 1)).TrimEnd('\0') : "";
    }

    private static IPortableDevice? OpenDevice(string deviceId)
    {
        var dev = CreateCom<IPortableDevice>(ClsidPortableDevice);
        var info = CreateClientInfo();
        if (dev == null || info == null) return null;
        try
        {
            if (dev.Open(deviceId, info) != 0)
            {
                try { Marshal.FinalReleaseComObject(dev); } catch { }
                return null;
            }
            return dev;
        }
        finally { try { Marshal.FinalReleaseComObject(info); } catch { } }
    }

    public static List<MtpObjectInfo> ListChildren(string deviceId, string parentObjectId, bool foldersOnly = false, CancellationToken ct = default)
    {
        var results = new List<MtpObjectInfo>();
        if (!OperatingSystem.IsWindows()) return results;
        IPortableDevice? dev = null;
        try
        {
            dev = OpenDevice(deviceId);
            if (dev == null || dev.Content(out var content) != 0 || content == null) return results;
            try
            {
                if (content.Properties(out var props) != 0 || props == null) return results;
                try { EnumChildrenInternal(content, props, parentObjectId, foldersOnly, results, ct); }
                finally { try { Marshal.FinalReleaseComObject(props); } catch { } }
            }
            finally { try { Marshal.FinalReleaseComObject(content); } catch { } }
        }
        catch { }
        finally
        {
            if (dev != null) { try { dev.Close(); Marshal.FinalReleaseComObject(dev); } catch { } }
        }
        return results.OrderByDescending(x => x.IsFolder).ThenBy(x => x.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    private static void EnumChildrenInternal(IPortableDeviceContent content, IPortableDeviceProperties props, string parentId, bool foldersOnly, List<MtpObjectInfo> output, CancellationToken ct)
    {
        if (content.EnumObjects(0, parentId, null, out var enumerator) != 0 || enumerator == null) return;
        IPortableDeviceKeyCollection? keys = null;
        try
        {
            keys = CreateCom<IPortableDeviceKeyCollection>(ClsidPortableDeviceKeyCollection);
            if (keys == null) return;
            var kName = WpdObjectName; keys.Add(ref kName);
            var kOrig = WpdObjectOriginalFileName; keys.Add(ref kOrig);
            var kType = WpdObjectContentType; keys.Add(ref kType);
            var kSize = WpdObjectSize; keys.Add(ref kSize);

            var batch = new string[32];
            while (!ct.IsCancellationRequested)
            {
                int hr = enumerator.Next((uint)batch.Length, batch, out uint fetched);
                if (fetched == 0) break;
                for (int i = 0; i < fetched; i++)
                {
                    ct.ThrowIfCancellationRequested();
                    string oid = batch[i];
                    if (string.IsNullOrEmpty(oid)) continue;
                    if (props.GetValues(oid, keys, out var vals) != 0 || vals == null) continue;
                    try
                    {
                        var kt = WpdObjectContentType;
                        bool isFolder = vals.GetGuidValue(ref kt, out var typeGuid) == 0 &&
                            (typeGuid == WpdContentTypeFolder || typeGuid == WpdContentTypeFunctionalObject);
                        if (foldersOnly && !isFolder) continue;

                        string name = "";
                        var ko = WpdObjectOriginalFileName;
                        if (!isFolder && vals.GetStringValue(ref ko, out var origName) == 0 && !string.IsNullOrWhiteSpace(origName))
                            name = origName;
                        if (string.IsNullOrWhiteSpace(name))
                        {
                            var kn = WpdObjectName;
                            if (vals.GetStringValue(ref kn, out var displayName) == 0 && !string.IsNullOrWhiteSpace(displayName))
                                name = displayName;
                        }
                        if (string.IsNullOrWhiteSpace(name)) name = oid;
                        var ks = WpdObjectSize;
                        ulong size = vals.GetUnsignedLargeIntegerValue(ref ks, out var sz) == 0 ? sz : 0;
                        output.Add(new MtpObjectInfo(oid, name, isFolder, (long)Math.Min(size, long.MaxValue)));
                    }
                    finally { try { Marshal.FinalReleaseComObject(vals); } catch { } }
                }
                if (hr != 0) break;
            }
        }
        finally
        {
            if (keys != null) try { Marshal.FinalReleaseComObject(keys); } catch { }
            try { Marshal.FinalReleaseComObject(enumerator); } catch { }
        }
    }

    public static List<(Entry Entry, long Size)> ScanFolder(MtpFolderSource source, CancellationToken ct = default)
    {
        var entries = new List<(Entry, long)>();
        if (!OperatingSystem.IsWindows()) return entries;
        IPortableDevice? dev = null;
        try
        {
            dev = OpenDevice(source.DeviceId);
            if (dev == null || dev.Content(out var content) != 0 || content == null) return entries;
            try
            {
                if (content.Properties(out var props) != 0 || props == null) return entries;
                try
                {
                    var stack = new Stack<(string Id, int Depth)>();
                    stack.Push((source.ObjectId, 0));
                    while (stack.Count > 0 && !ct.IsCancellationRequested && entries.Count < 15000)
                    {
                        var (oid, depth) = stack.Pop();
                        if (depth > 16) continue;
                        var children = new List<MtpObjectInfo>();
                        EnumChildrenInternal(content, props, oid, foldersOnly: false, children, ct);
                        foreach (var child in children)
                        {
                            if (ct.IsCancellationRequested) break;
                            if (child.IsFolder)
                            {
                                stack.Push((child.ObjectId, depth + 1));
                                continue;
                            }
                            string ext = Path.GetExtension(child.Name);
                            if (string.IsNullOrEmpty(ext)) continue;
                            string kind = Entry.KindOf(new Uri("file:///C:/" + MtpUri.SafeFileName(child.Name)));
                            if (kind is not ("Music" or "Videos" or "Photos")) continue;
                            string loc = MtpUri.Build(source.DeviceId, child.ObjectId, child.Name);
                            entries.Add((new Entry(loc, child.Name, kind), child.SizeBytes));
                        }
                    }
                }
                finally { try { Marshal.FinalReleaseComObject(props); } catch { } }
            }
            finally { try { Marshal.FinalReleaseComObject(content); } catch { } }
        }
        catch { }
        finally
        {
            if (dev != null) { try { dev.Close(); Marshal.FinalReleaseComObject(dev); } catch { } }
        }
        return entries;
    }

    public static string? CopyObjectToCache(string mtpLocation, MtpMediaCache cache, CancellationToken ct = default)
    {
        if (!OperatingSystem.IsWindows()) return null;
        if (!MtpUri.TryParse(mtpLocation, out string deviceId, out string objectId, out string fileName)) return null;
        if (cache.TryGetCached(mtpLocation, fileName) is string existing) return existing;

        IPortableDevice? dev = null;
        try
        {
            dev = OpenDevice(deviceId);
            if (dev == null || dev.Content(out var content) != 0 || content == null) return null;
            try
            {
                if (content.Transfer(out var resources) != 0 || resources == null) return null;
                try
                {
                    var key = WpdResourceDefault;
                    uint bufSize = 65536;
                    // STGM_READ = 0
                    if (resources.GetStream(objectId, ref key, 0, ref bufSize, out var comStream) != 0 || comStream == null)
                        return null;
                    try
                    {
                        using var managed = new ComReadStream(comStream);
                        return cache.StoreStream(mtpLocation, fileName, managed, null, ct);
                    }
                    finally { try { Marshal.FinalReleaseComObject(comStream); } catch { } }
                }
                finally { try { Marshal.FinalReleaseComObject(resources); } catch { } }
            }
            finally { try { Marshal.FinalReleaseComObject(content); } catch { } }
        }
        catch { return null; }
        finally
        {
            if (dev != null) { try { dev.Close(); Marshal.FinalReleaseComObject(dev); } catch { } }
        }
    }

    private sealed class ComReadStream : Stream
    {
        private readonly IStream inner;
        private readonly IntPtr pcbReadPtr;

        public ComReadStream(IStream inner)
        {
            this.inner = inner;
            pcbReadPtr = Marshal.AllocCoTaskMem(sizeof(int));
        }

        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

        public override int Read(byte[] buffer, int offset, int count)
        {
            if (offset == 0)
            {
                inner.Read(buffer, count, pcbReadPtr);
                return Marshal.ReadInt32(pcbReadPtr);
            }
            var tmp = new byte[count];
            inner.Read(tmp, count, pcbReadPtr);
            int n = Marshal.ReadInt32(pcbReadPtr);
            if (n > 0) Buffer.BlockCopy(tmp, 0, buffer, offset, n);
            return n;
        }

        protected override void Dispose(bool disposing)
        {
            if (pcbReadPtr != IntPtr.Zero) Marshal.FreeCoTaskMem(pcbReadPtr);
            base.Dispose(disposing);
        }
    }
}

sealed partial class MainWindow
{
    private readonly MtpMediaCache mtpCache = new();
    private DispatcherTimer? deviceChangeTimer;

    internal void HandleWindowsDeviceChange()
    {
        if (closing || Environment.GetEnvironmentVariable("CI") == "true") return;
        if (deviceChangeTimer == null)
        {
            deviceChangeTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(1200) };
            deviceChangeTimer.Tick += (_, _) =>
            {
                deviceChangeTimer.Stop();
                if (!closing) _ = Scan();
            };
        }
        deviceChangeTimer.Stop();
        deviceChangeTimer.Start();
    }

    internal async Task PlayMtpEntryAsync(Entry e, double? sessionPosition, bool pauseOnOpen)
    {
        long gen = Interlocked.Increment(ref playbackGeneration);
        status.Text = L("Loading from MTP device: ", "Đang tải từ thiết bị MTP: ") + e.Name;
        var localPath = await Task.Run(() => WpdMtpService.CopyObjectToCache(e.Location, mtpCache));
        if (closing || gen != playbackGeneration) return;
        if (string.IsNullOrEmpty(localPath) || !File.Exists(localPath))
        {
            status.Text = L("MTP device disconnected or file unavailable: ", "Thiết bị MTP đã ngắt hoặc không đọc được tệp: ") + e.Name;
            return;
        }
        var materialized = new Entry(new Uri(localPath).AbsoluteUri, e.Name, e.Kind);
        PlayNow(materialized, sessionPosition, pauseOnOpen);
    }

    internal void ShowEnhancedManageFolders()
    {
        var dialog = new Window
        {
            Title = L("Manage folders, drives, LAN & MTP", "Quản lý thư mục, ổ đĩa, LAN & MTP"),
            Owner = this,
            Width = 740,
            Height = 520,
            MinWidth = 540,
            MinHeight = 380,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var dock = new DockPanel { Margin = new Thickness(14) };
        dialog.Content = dock;

        var buttons = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) };
        DockPanel.SetDock(buttons, Dock.Bottom);
        dock.Children.Add(buttons);

        var tree = new TreeView { Background = panel, Foreground = ink, BorderThickness = new Thickness(1), BorderBrush = outline };
        bool Inherited(string path) => prefs.HiddenFolders.Any(root => !root.Equals(path, StringComparison.OrdinalIgnoreCase) && path.StartsWith(Path.TrimEndingDirectorySeparator(root) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase));

        TreeViewItem Node(string path, bool root)
        {
            var node = new TreeViewItem { Foreground = ink, Tag = path };
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            node.Header = row;
            var toggle = new CheckBox { IsChecked = FolderVisible(path) && !Inherited(path), IsEnabled = !Inherited(path), Foreground = ink, Content = I18n.T("Show folder"), Margin = new Thickness(4) };
            row.Children.Add(toggle);
            string display = Path.GetFileName(Path.TrimEndingDirectorySeparator(path));
            if (string.IsNullOrEmpty(display)) display = path;
            string badge = LanShareHelper.IsUncPath(path) ? " [LAN]" : LanShareHelper.IsRemovableOrNetworkPath(path) ? " [USB/Drive]" : "";
            row.Children.Add(new TextBlock { Text = display + badge, ToolTip = path, Foreground = ink, VerticalAlignment = VerticalAlignment.Center });
            void Set(bool show)
            {
                if (show) prefs.HiddenFolders.RemoveAll(x => x.Equals(path, StringComparison.OrdinalIgnoreCase));
                else if (FolderVisible(path)) prefs.HiddenFolders.Add(path);
                if (!show && folderFilter.StartsWith(path, StringComparison.OrdinalIgnoreCase)) folderFilter = "";
                prefs.Save(); Render(); _ = Scan();
                foreach (var child in node.Items.OfType<TreeViewItem>())
                    if (child.Header is StackPanel p && p.Children[0] is CheckBox cb && child.Tag is string childPath)
                        cb.IsEnabled = show && !Inherited(childPath);
            }
            toggle.Checked += (_, _) => Set(true);
            toggle.Unchecked += (_, _) => Set(false);
            if (root)
            {
                var remove = B("−", () => { prefs.Folders?.Remove(path); prefs.Save(); tree.Items.Remove(node); _ = Scan(); });
                remove.ToolTip = I18n.T("Remove folder");
                row.Children.Add(remove);
            }
            node.Items.Add(new TreeViewItem { Header = "…" });
            bool loaded = false;
            node.Expanded += async (_, e) =>
            {
                if (e.OriginalSource != node || loaded) return;
                loaded = true;
                node.Items.Clear();
                if (!await LanShareHelper.IsDirectoryReachableAsync(path, 2500))
                {
                    node.Items.Add(new TreeViewItem { Header = L("(Offline / unreachable)", "(Ngoại tuyến / không truy cập được)"), Foreground = mutedInk });
                    return;
                }
                try
                {
                    var opts = new EnumerationOptions { IgnoreInaccessible = true, AttributesToSkip = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint };
                    foreach (var child in Directory.EnumerateDirectories(path, "*", opts).OrderBy(x => x, StringComparer.CurrentCultureIgnoreCase))
                        node.Items.Add(Node(child, false));
                }
                catch { }
            };
            return node;
        }

        TreeViewItem MtpNode(MtpFolderSource src)
        {
            var node = new TreeViewItem { Foreground = ink, Tag = src.Key };
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            node.Header = row;
            var toggle = new CheckBox { IsChecked = !prefs.DisabledMtpFolders.Contains(src.Key), Foreground = ink, Content = L("Show MTP", "Hiện MTP"), Margin = new Thickness(4) };
            toggle.Checked += (_, _) => { prefs.DisabledMtpFolders.Remove(src.Key); prefs.Save(); _ = Scan(); };
            toggle.Unchecked += (_, _) => { prefs.DisabledMtpFolders.Add(src.Key); prefs.Save(); _ = Scan(); };
            row.Children.Add(toggle);
            row.Children.Add(new TextBlock { Text = src.Label + " [MTP]", ToolTip = src.DeviceId, Foreground = ink, VerticalAlignment = VerticalAlignment.Center });
            var remove = B("−", () => { prefs.MtpFolders.RemoveAll(x => x.Key == src.Key); prefs.DisabledMtpFolders.Remove(src.Key); prefs.Save(); tree.Items.Remove(node); _ = Scan(); });
            remove.ToolTip = I18n.T("Remove folder");
            row.Children.Add(remove);
            return node;
        }

        void Fill()
        {
            tree.Items.Clear();
            foreach (var path in prefs.Folders ?? []) tree.Items.Add(Node(path, true));
            foreach (var mtp in prefs.MtpFolders) tree.Items.Add(MtpNode(mtp));
        }

        buttons.Children.Add(B(I18n.T("Add folder"), () => { ChooseFolders(); Fill(); }));
        buttons.Children.Add(B(L("Add drive / USB…", "Thêm ổ đĩa / USB…"), () => { ShowAddDriveDialog(dialog); Fill(); }));
        buttons.Children.Add(B(L("Add LAN / SMB…", "Thêm thư mục LAN…"), () => { ShowAddLanFolderDialog(dialog); Fill(); }));
        buttons.Children.Add(B(L("Add MTP device…", "Thêm thiết bị MTP…"), () => { ShowAddMtpFolderDialog(dialog); Fill(); }));
        buttons.Children.Add(B(I18n.T("Rescan"), () => _ = Scan()));
        buttons.Children.Add(B(I18n.T("Done"), () => dialog.Close()));

        dock.Children.Add(tree);
        Fill();
        PopupTheme.Apply(dialog);
        dialog.ShowDialog();
    }

    private void ShowAddDriveDialog(Window owner)
    {
        var win = new Window
        {
            Title = L("Storage drives & USB", "Ổ lưu trữ & USB"),
            Owner = owner,
            Width = 520,
            Height = 380,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var dock = new DockPanel { Margin = new Thickness(14) };
        win.Content = dock;
        var note = new TextBlock { Text = L("Select a storage drive, USB flash drive, or mapped network drive.", "Chọn ổ cứng, ổ USB gắn rời hoặc ổ mạng đã ánh xạ."), Foreground = mutedInk, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8) };
        DockPanel.SetDock(note, Dock.Top);
        dock.Children.Add(note);

        var list = new ListBox { Background = panel, Foreground = ink };
        var drives = LanShareHelper.ListStorageDrives();
        foreach (var d in drives)
        {
            string cap = d.Ready && d.TotalBytes > 0 ? $" · {SizeLabel(d.FreeBytes)} / {SizeLabel(d.TotalBytes)}" : (d.Ready ? "" : " · Not ready");
            list.Items.Add(new ListBoxItem { Content = d.Label + cap, Tag = d, IsEnabled = d.Ready, Padding = new Thickness(8) });
        }

        var bar = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 10, 0, 0) };
        DockPanel.SetDock(bar, Dock.Bottom);
        bar.Children.Add(B(L("Add whole drive", "Thêm cả ổ đĩa"), () =>
        {
            if (list.SelectedItem is not ListBoxItem { Tag: StorageDriveEntry d }) return;
            prefs.Folders = (prefs.Folders ?? []).Concat(new[] { d.RootPath }).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            prefs.Save(); _ = Scan(); win.Close();
        }));
        bar.Children.Add(B(L("Choose subfolder…", "Chọn thư mục con…"), () =>
        {
            if (list.SelectedItem is not ListBoxItem { Tag: StorageDriveEntry d }) return;
            var dlg = new OpenFolderDialog { InitialDirectory = d.RootPath, Multiselect = true, Title = d.Label };
            if (dlg.ShowDialog(win) == true)
            {
                prefs.Folders = (prefs.Folders ?? []).Concat(dlg.FolderNames).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                prefs.Save(); _ = Scan(); win.Close();
            }
        }));
        bar.Children.Add(B(L("Cancel", "Hủy"), () => win.Close()));
        dock.Children.Add(bar);
        dock.Children.Add(list);
        PopupTheme.Apply(win);
        win.ShowDialog();
    }

    private void ShowAddLanFolderDialog(Window owner)
    {
        var win = new Window
        {
            Title = L("Add LAN / SMB folder", "Thêm thư mục mạng LAN / SMB"),
            Owner = owner,
            Width = 500,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false
        };
        var body = new StackPanel { Margin = new Thickness(18) };
        body.Children.Add(new TextBlock { Text = L("Enter a Windows network share path (UNC), e.g. \\\\192.168.1.10\\Media or \\\\NAS\\Movies", "Nhập đường dẫn thư mục chia sẻ LAN (UNC), ví dụ \\\\192.168.1.10\\Media hoặc \\\\NAS\\Movies"), TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, Margin = new Thickness(0, 0, 0, 10) });

        var pathBox = new TextBox { Margin = new Thickness(0, 0, 0, 8), ToolTip = @"\\192.168.1.10\Media" };
        var userBox = new TextBox { Margin = new Thickness(0, 0, 0, 8) };
        var passBox = new PasswordBox { Margin = new Thickness(0, 0, 0, 8), Background = panel, Foreground = ink, BorderBrush = outline, Padding = new Thickness(6) };
        var feedback = new TextBlock { TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, Margin = new Thickness(0, 4, 0, 10) };

        body.Children.Add(new TextBlock { Text = L("Network path (UNC)", "Đường dẫn mạng (UNC)"), Foreground = ink });
        body.Children.Add(pathBox);
        body.Children.Add(new TextBlock { Text = L("Username (optional)", "Tên đăng nhập (tùy chọn)"), Foreground = ink });
        body.Children.Add(userBox);
        body.Children.Add(new TextBlock { Text = L("Password (optional, not saved to disk)", "Mật khẩu (tùy chọn, không lưu xuống đĩa)"), Foreground = ink });
        body.Children.Add(passBox);
        body.Children.Add(feedback);

        var bar = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        bool busy = false;
        var addBtn = B(L("Connect & add", "Kết nối & thêm"), async () =>
        {
            if (busy) return;
            if (!LanShareHelper.TryNormalizeUnc(pathBox.Text, out var norm))
            {
                feedback.Text = L("Invalid UNC path. Use \\\\server\\share.", "Đường dẫn UNC không hợp lệ. Dùng dạng \\\\may-chu\\thu-muc.");
                return;
            }
            busy = true;
            feedback.Text = L("Checking LAN share…", "Đang kiểm tra thư mục LAN…");
            try
            {
                if (!string.IsNullOrWhiteSpace(userBox.Text) || passBox.Password.Length > 0)
                {
                    var (ok, msg) = await Task.Run(() => LanShareHelper.ConnectShare(norm, userBox.Text, passBox.Password));
                    if (!ok) { feedback.Text = msg; return; }
                }
                bool reachable = await LanShareHelper.IsDirectoryReachableAsync(norm, 4000);
                if (!reachable)
                {
                    feedback.Text = L("Cannot reach that LAN folder (check IP, share name, or credentials).", "Không truy cập được thư mục LAN này (kiểm tra IP, tên thư mục hoặc tài khoản).");
                    return;
                }
                prefs.Folders = (prefs.Folders ?? []).Concat(new[] { norm }).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                prefs.Save();
                _ = Scan();
                win.Close();
            }
            finally { busy = false; }
        });
        addBtn.Background = accent; addBtn.Foreground = accentInk;
        bar.Children.Add(B(L("Cancel", "Hủy"), () => win.Close()));
        bar.Children.Add(addBtn);
        body.Children.Add(bar);

        win.Content = body;
        PopupTheme.Apply(win);
        win.ShowDialog();
    }

    private void ShowAddMtpFolderDialog(Window owner)
    {
        var win = new Window
        {
            Title = L("Add MTP / Phone folder", "Thêm thư mục từ thiết bị MTP / Điện thoại"),
            Owner = owner,
            Width = 600,
            Height = 460,
            MinWidth = 440,
            MinHeight = 340,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var dock = new DockPanel { Margin = new Thickness(14) };
        win.Content = dock;

        var info = new TextBlock { Text = L("Plug in your phone/camera in File Transfer (MTP) mode, expand a storage folder, and click Add selected.", "Cắm điện thoại ở chế độ Truyền tệp (MTP), mở rộng thư mục lưu trữ rồi bấm Thêm mục đã chọn."), Foreground = mutedInk, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8) };
        DockPanel.SetDock(info, Dock.Top);
        dock.Children.Add(info);

        var tree = new TreeView { Background = panel, Foreground = ink, BorderThickness = new Thickness(1), BorderBrush = outline };
        var bar = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 10, 0, 0) };
        DockPanel.SetDock(bar, Dock.Bottom);

        TreeViewItem MakeMtpNode(MtpDeviceInfo dev, string objId, string label, string displayPath)
        {
            var node = new TreeViewItem
            {
                Header = label,
                Foreground = ink,
                Tag = new MtpFolderSource(dev.DeviceId, dev.FriendlyName, objId, displayPath)
            };
            node.Items.Add(new TreeViewItem { Header = "…" });
            bool loaded = false;
            node.Expanded += async (_, e) =>
            {
                if (e.OriginalSource != node || loaded) return;
                loaded = true;
                node.Items.Clear();
                var children = await Task.Run(() => WpdMtpService.ListChildren(dev.DeviceId, objId, foldersOnly: true));
                if (children.Count == 0)
                {
                    node.Items.Add(new TreeViewItem { Header = L("(No subfolders)", "(Không có thư mục con)"), Foreground = mutedInk });
                    return;
                }
                foreach (var c in children)
                {
                    string childPath = string.IsNullOrEmpty(displayPath) ? c.Name : displayPath + "\\" + c.Name;
                    node.Items.Add(MakeMtpNode(dev, c.ObjectId, c.Name, childPath));
                }
            };
            return node;
        }

        async Task LoadDevices()
        {
            tree.Items.Clear();
            info.Text = L("Scanning connected MTP devices…", "Đang tìm thiết bị MTP đang kết nối…");
            var devices = await Task.Run(WpdMtpService.ListDevices);
            if (devices.Count == 0)
            {
                info.Text = L("No MTP devices found. Unlock your phone and choose 'File Transfer (MTP)' in USB settings.", "Không thấy thiết bị MTP. Hãy mở khóa điện thoại và chọn chế độ 'Truyền tệp (MTP)'.");
                return;
            }
            info.Text = L("Found {0} MTP device(s). Expand a device and pick a folder (read-only).", "Tìm thấy {0} thiết bị MTP. Mở rộng thiết bị và chọn thư mục (chỉ đọc).").Replace("{0}", devices.Count.ToString());
            foreach (var d in devices)
            {
                string title = string.IsNullOrWhiteSpace(d.Manufacturer) ? d.FriendlyName : $"{d.FriendlyName} ({d.Manufacturer})";
                tree.Items.Add(MakeMtpNode(d, WpdMtpService.DeviceRootObjectId, title, ""));
            }
        }

        bar.Children.Add(B(L("Refresh", "Làm mới"), async () => await LoadDevices()));
        var addBtn = B(L("Add selected", "Thêm mục đã chọn"), () =>
        {
            if (tree.SelectedItem is not TreeViewItem { Tag: MtpFolderSource picked }) return;
            if (!prefs.MtpFolders.Any(x => x.Key == picked.Key))
            {
                prefs.MtpFolders.Add(picked);
                prefs.DisabledMtpFolders.Remove(picked.Key);
                prefs.Save();
                _ = Scan();
            }
            win.Close();
        });
        addBtn.Background = accent; addBtn.Foreground = accentInk;
        bar.Children.Add(addBtn);
        bar.Children.Add(B(L("Cancel", "Hủy"), () => win.Close()));

        dock.Children.Add(bar);
        dock.Children.Add(tree);
        win.Loaded += async (_, _) => await LoadDevices();
        PopupTheme.Apply(win);
        win.ShowDialog();
    }
}
