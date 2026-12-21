using System.Diagnostics;
using System.IO.Compression;
using System.Reflection;

try
{
    if (!OperatingSystem.IsWindows() || !Environment.Is64BitOperatingSystem)
        throw new InvalidOperationException("Open Media Player Portable requires Windows x64.");

    var assembly = Assembly.GetExecutingAssembly();
    var resourceName = assembly.GetManifestResourceNames().SingleOrDefault(x => x.EndsWith("portable-payload.zip", StringComparison.OrdinalIgnoreCase));
    if (resourceName is null) throw new InvalidOperationException("Portable payload is missing from this executable.");

    var channel = assembly.GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(x => x.Key == "BuildChannel")?.Value ?? "Stable";
    var channelFolder = channel switch { "Lab" => "Lab", "Self Optimize" => "SelfOptimize", _ => "Stable" };
    var verifyOnly = args.Contains("--verify-payload", StringComparer.Ordinal);
    var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Open Media Player", "Portable", channelFolder);
    var destination = verifyOnly
        ? Path.Combine(Path.GetTempPath(), "omp-portable-verify-" + Guid.NewGuid().ToString("N"))
        : Path.Combine(root, assembly.GetName().Version?.ToString() ?? "current");
    if (!verifyOnly) Directory.CreateDirectory(root);
    if (verifyOnly || !File.Exists(Path.Combine(destination, "OpenMediaPlayer.exe")))
    {
        var stage = verifyOnly ? destination : destination + ".stage-" + Guid.NewGuid().ToString("N");
        Directory.CreateDirectory(stage);
        try
        {
            using var payload = assembly.GetManifestResourceStream(resourceName) ?? throw new InvalidOperationException("Portable payload cannot be opened.");
            using var archive = new ZipArchive(payload, ZipArchiveMode.Read, leaveOpen: false);
            archive.ExtractToDirectory(stage);
            if (!File.Exists(Path.Combine(stage, "OpenMediaPlayer.exe"))) throw new InvalidDataException("Portable payload has an unexpected layout.");
            if (verifyOnly)
            {
                Console.WriteLine($"Verified portable {channel} payload");
                return 0;
            }
            if (Directory.Exists(destination)) Directory.Delete(destination, true);
            Directory.Move(stage, destination);
        }
        finally
        {
            if (Directory.Exists(stage)) Directory.Delete(stage, true);
        }
    }

    var exe = Path.Combine(destination, "OpenMediaPlayer.exe");
    Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = destination, UseShellExecute = true });
    return 0;
}
catch (Exception ex)
{
    Console.Error.WriteLine("Open Media Player Portable failed: " + ex.Message);
    return 1;
}
