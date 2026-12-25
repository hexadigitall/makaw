namespace Makaw.Desktop.Domain;

internal static class FileExclusionFilter
{
    // Mirror the shared FileExclusionFilter's protected names in this native host.
    private static readonly HashSet<string> Metadata = new(StringComparer.OrdinalIgnoreCase)
    {
        "desktop.ini", "thumbs.db", ".ds_store", "autorun.inf", "bootmgr", "bootnxt",
        "pagefile.sys", "swapfile.sys", "hiberfil.sys", "ntuser.dat", "ntuser.ini", "$RECYCLE.BIN",
    };

    private static readonly HashSet<string> MetadataExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".ini", ".db", ".log",
    };

    private static readonly HashSet<string> SensitiveExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".pem", ".key", ".p12", ".pfx", ".jks", ".keystore", ".ovpn", ".pkcs12",
    };

    private static readonly string[] SensitiveTerms =
        ["password", "credential", "secret", "token", "accesskey", "access_key", "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa"];

    public static bool ShouldExclude(string path)
    {
        var name = Path.GetFileName(path);
        var extension = Path.GetExtension(name);
        return name.StartsWith('.') || name.StartsWith("~$", StringComparison.Ordinal)
            || name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)
            || name.EndsWith(".crdownload", StringComparison.OrdinalIgnoreCase)
            || name.StartsWith("ntuser.dat", StringComparison.OrdinalIgnoreCase)
            || Metadata.Contains(name)
            || MetadataExtensions.Contains(extension)
            || SensitiveExtensions.Contains(extension)
            || SensitiveTerms.Any(term => name.Contains(term, StringComparison.OrdinalIgnoreCase));
    }
}
