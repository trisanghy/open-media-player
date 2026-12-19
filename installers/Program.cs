using System.Diagnostics;
using System.IO.Compression;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text.Json;

const string repository = "trisanghy/open-media-player";
const string api = "https://api.github.com/repos/" + repository + "/releases/latest";
const string userAgent = "OpenMediaPlayer-Setup";

try
{
    if (!OperatingSystem.IsWindows() || !Environment.Is64BitOperatingSystem)
        throw new InvalidOperationException("Open Media Player Stable requires Windows x64.");

    using var http = new HttpClient();
    http.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue(userAgent, "1.0"));
    http.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/vnd.github+json"));
    using var release = JsonDocument.Parse(await http.GetStringAsync(api));
    var root = release.RootElement;
    if (root.GetProperty("draft").GetBoolean() || root.GetProperty("prerelease").GetBoolean())
        throw new InvalidOperationException("GitHub did not return a published Stable release.");
    var tag = root.GetProperty("tag_name").GetString() ?? "";
    if (!System.Text.RegularExpressions.Regex.IsMatch(tag, "^v[0-9]+\\.[0-9]+\\.[0-9]+(\\.[0-9]+)?$"))
        throw new InvalidOperationException("The latest GitHub release is not a Stable version.");
    var version = tag[1..];
    var baseUrl = $"https://github.com/{repository}/releases/download/{tag}";
    var zipName = $"OpenMediaPlayer-{version}-windows-x64.zip";
    var checksumName = "SHA256SUMS.txt";
    var assets = root.GetProperty("assets").EnumerateArray().Select(a => a.GetProperty("name").GetString()).ToHashSet(StringComparer.Ordinal);
    if (!assets.Contains(zipName) || !assets.Contains(checksumName))
        throw new InvalidOperationException($"Stable {version} does not contain the Windows ZIP and checksum assets.");

    var work = Path.Combine(Path.GetTempPath(), "omp-setup-" + Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(work);
    try
    {
        var sumPath = Path.Combine(work, checksumName);
        var zipPath = Path.Combine(work, zipName);
        await DownloadAsync(http, $"{baseUrl}/{checksumName}", sumPath);
        await DownloadAsync(http, $"{baseUrl}/{zipName}", zipPath);
        VerifySha256(zipPath, zipName, sumPath);

        var destination = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Open Media Player");
        var stage = destination + ".stage-" + Guid.NewGuid().ToString("N");
        var backup = destination + ".backup-" + Guid.NewGuid().ToString("N");
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        ZipFile.ExtractToDirectory(zipPath, stage);
        var candidates = Directory.GetFiles(stage, "OpenMediaPlayer.exe", SearchOption.AllDirectories);
        if (candidates.Length != 1) throw new InvalidOperationException("The Stable package has an unexpected layout.");
        CloseRunningPlayers();
        if (Directory.Exists(destination)) Directory.Move(destination, backup);
        try
        {
            Directory.Move(stage, destination);
            var exe = Path.Combine(destination, "OpenMediaPlayer.exe");
            Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = destination, UseShellExecute = true });
            if (Directory.Exists(backup)) Directory.Delete(backup, true);
            Console.WriteLine($"Installed Stable Open Media Player {version} to {destination}");
        }
        catch
        {
            if (Directory.Exists(destination)) Directory.Delete(destination, true);
            if (Directory.Exists(backup)) Directory.Move(backup, destination);
            throw;
        }
        finally
        {
            if (Directory.Exists(stage)) Directory.Delete(stage, true);
        }
    }
    finally
    {
        if (Directory.Exists(work)) Directory.Delete(work, true);
    }
    return 0;
}
catch (Exception ex)
{
    Console.Error.WriteLine("Open Media Player setup failed: " + ex.Message);
    return 1;
}

static async Task DownloadAsync(HttpClient http, string url, string path)
{
    using var response = await http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead);
    response.EnsureSuccessStatusCode();
    await using var input = await response.Content.ReadAsStreamAsync();
    await using var output = File.Create(path);
    await input.CopyToAsync(output);
}

static void VerifySha256(string path, string name, string sumsPath)
{
    var line = File.ReadLines(sumsPath).SingleOrDefault(x =>
        x.TrimEnd().EndsWith("  " + name, StringComparison.Ordinal) ||
        x.TrimEnd().EndsWith(" *" + name, StringComparison.Ordinal));
    if (line is null) throw new InvalidDataException($"No SHA-256 entry for {name}.");
    var expected = line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)[0];
    using var stream = File.OpenRead(path);
    var actual = Convert.ToHexString(SHA256.HashData(stream));
    if (!actual.Equals(expected, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException($"SHA-256 mismatch for {name}.");
}

static void CloseRunningPlayers()
{
    foreach (var process in Process.GetProcessesByName("OpenMediaPlayer"))
    {
        try
        {
            process.CloseMainWindow();
            if (!process.WaitForExit(10_000)) throw new InvalidOperationException("Close Open Media Player and run setup again.");
        }
        finally { process.Dispose(); }
    }
}
