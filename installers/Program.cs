using System.Diagnostics;
using System.IO.Compression;
using System.Reflection;

try
{
    if (!OperatingSystem.IsWindows() || System.Runtime.InteropServices.RuntimeInformation.OSArchitecture != System.Runtime.InteropServices.Architecture.X64)
        throw new InvalidOperationException("Open Media Player setup requires Windows x64.");

    var assembly = Assembly.GetExecutingAssembly();
    var expected = assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? throw new InvalidOperationException("Setup version is missing.");
    var channel = assembly.GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(x => x.Key == "BuildChannel")?.Value
        ?? throw new InvalidOperationException("Setup channel is missing.");
    var folder = channel switch { "Lab" => "Open Media Player Lab", "Self Optimize" => "Open Media Player Self Optimize", "Stable" => "Open Media Player", _ => throw new InvalidOperationException("Unknown setup channel.") };
    var verifyOnly = args.Contains("--verify-payload", StringComparer.Ordinal);
    var destination = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", folder);
    // Verification extracts to temp only and never touches the installed app.
    var stage = verifyOnly ? Path.Combine(Path.GetTempPath(),"omp-verify-"+Guid.NewGuid().ToString("N")) : destination + ".stage-" + Guid.NewGuid().ToString("N");
    var backup = destination + ".backup-" + Guid.NewGuid().ToString("N");
    Directory.CreateDirectory(stage);
    try
    {
        using (var payload = assembly.GetManifestResourceStream("OpenMediaPlayer.Setup.payload.zip") ?? throw new InvalidDataException("Missing embedded Windows payload."))
        using (var archive = new ZipArchive(payload, ZipArchiveMode.Read))
            archive.ExtractToDirectory(stage);
        var exe = Path.Combine(stage,"OpenMediaPlayer.exe");
        var managed = Path.Combine(stage,"OpenMediaPlayer.dll");
        if (!File.Exists(exe) || !File.Exists(managed))
            throw new InvalidDataException("Unexpected embedded payload layout.");
        var product = FileVersionInfo.GetVersionInfo(managed).ProductVersion;
        if (!string.Equals(expected, product, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Setup/payload source mismatch: expected {expected}; got {product}.");
        if (verifyOnly) { Console.WriteLine($"Verified {channel} payload {product}"); return 0; }

        CloseInstalledPlayer(destination);
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        if (Directory.Exists(destination)) Directory.Move(destination, backup);
        try
        {
            Directory.Move(stage, destination);
            Process.Start(new ProcessStartInfo(Path.Combine(destination, "OpenMediaPlayer.exe")) { WorkingDirectory = destination, UseShellExecute = true });
        }
        catch
        {
            if (Directory.Exists(destination)) Directory.Delete(destination, true);
            if (Directory.Exists(backup)) Directory.Move(backup, destination);
            throw;
        }
        if (Directory.Exists(backup)) try { Directory.Delete(backup,true); } catch (IOException) { /* keep rollback */ }
        Console.WriteLine($"Installed Open Media Player {channel} {expected} at {destination}");
        return 0;
    }
    finally { if (Directory.Exists(stage)) Directory.Delete(stage,true); }
}
catch (Exception ex)
{
    Console.Error.WriteLine("Open Media Player setup failed: " + ex.Message);
    return 1;
}

static void CloseInstalledPlayer(string destination)
{
    var expected = Path.Combine(destination,"OpenMediaPlayer.exe");
    foreach(var process in Process.GetProcessesByName("OpenMediaPlayer"))
    {
        using(process)
        {
            string? path;
            try { path=process.MainModule?.FileName; } catch { continue; }
            if (!string.Equals(path,expected,StringComparison.OrdinalIgnoreCase)) continue;
            if (!process.HasExited && (!process.CloseMainWindow() || !process.WaitForExit(10000)))
                throw new InvalidOperationException("Close the previous installed Open Media Player and run setup again.");
        }
    }
}
