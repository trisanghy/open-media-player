using System.Text.Json;
using NuGet.Packaging;
var paths = JsonSerializer.Deserialize<string[]>(Console.In.ReadToEnd()) ?? throw new InvalidDataException("Missing package paths");
var hashes = new Dictionary<string,string>(StringComparer.Ordinal);
foreach (var path in paths)
{
    using var reader = new PackageArchiveReader(path);
    hashes[path] = reader.GetContentHash(CancellationToken.None);
}
Console.WriteLine(JsonSerializer.Serialize(hashes));
